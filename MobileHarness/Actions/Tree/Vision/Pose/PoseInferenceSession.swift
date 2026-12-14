import Foundation
import ModelKit
import OSLog
import PlatformKit

public enum VisionInputError: Error, Equatable, Sendable {
    case invalidFrame, outOfOrder, scopeClosed, expired, invalidTransition, notRunning, busy, unavailable
}

/// Only Camera can unwrap this in-process handle. It never enters a public event.
package struct PosePresentationFrame: Sendable {
    let frame: CameraFrame
}

package struct VisionSample: Sendable {
    package let id: String
    package let observation: PoseObservation
    package let capturedAt: ContinuousClock.Instant
    package let presentation: PosePresentationFrame
    package let overlay: String
    package let tracked: Bool
    package let gaze: FaceGazeTracker.Target
}

package struct VisionDiagnostic: Sendable {
    package let code: String
    package let detail: String
}

package struct VisionHealth: Sendable {
    package let diagnostic: VisionDiagnostic?
    package let inputID: String?
    package let sequence: UInt64?
}

package enum VisionInput: Sendable {
    case result(VisionSample)
    case failed(VisionDiagnostic, String?)
}

/// A single camera generation. Admission never waits for model or evidence storage.
package actor PoseInferenceSession {
    package enum Phase: Sendable { case registered, running, paused, failed, stopped }
    private struct Pending: Sendable {
        let id: String
        let frame: CameraFrame
        var expired: Bool { frame.capturedAt.duration(to: .now) >= .milliseconds(750) }
    }
    package nonisolated let sessionID: String
    private var lifecycle: Phase = .registered
    private var enabled = true
    private var pending: Pending?
    private var worker: Task<Void, Never>?
    private var receiveEvent: (@Sendable (VisionInput) async throws -> Void)?
    private static let timings =
        ProcessInfo.processInfo.arguments.contains("-direct-input-measurements")
        ? OSSignposter(subsystem: "dev.mobileharness", category: "ContainerInputs") : nil
    private let binding: (app: VisionActionApp, generation: UInt64)?
    private var nodes: VisionActionApp? { binding?.app }
    private var cadence: FrameCadence
    private var gaze: FaceGazeTracker
    package private(set) var replacements = 0
    package private(set) var expiredInputs = 0
    package private(set) var modelFailures = 0
    package private(set) var consecutiveModelFailures = 0
    package private(set) var lastModelError: String?
    private let cameraInput: (any CameraFrameObserving)?
    private var nativeInput: Task<Void, any Error>?
    private let pose: any PoseCapability
    private var lastSequence: UInt64?
    private var lastTimestamp: TimeInterval?
    private var startedAt: ContinuousClock.Instant?
    private var lastInputAt: ContinuousClock.Instant?
    private var lastFreshResultAt: ContinuousClock.Instant?
    private var modelStartedAt: ContinuousClock.Instant?
    private var modelInFlight = false
    private var lastInputID: String?
    private var presentationError: String?
    private var processed = 0
    private var fpsWindow: ContinuousClock.Instant?
    private var fpsCompletions = 0
    private var framesPerSecond: Double?

    package init(
        pose: any PoseCapability, sessionID: String, cameraInput: (any CameraFrameObserving)? = nil,
        sampling: FrameSamplingConfiguration? = nil, mirroredGaze: Bool = false,
        binding: (VisionActionApp, UInt64)? = nil
    ) throws {
        self.binding = binding
        self.cadence = FrameCadence(configuration: try sampling ?? FrameSamplingConfiguration())
        self.gaze = FaceGazeTracker(mirrored: mirroredGaze)
        self.cameraInput = cameraInput
        self.pose = pose
        self.sessionID = sessionID
    }
    package func status() -> (lifecycle: Phase, queuedInputs: Int, processedInputs: Int) {
        (lifecycle, pending == nil ? 0 : 1, processed)
    }
    package func start(_ receive: @escaping @Sendable (VisionInput) async throws -> Void) async throws {
        guard lifecycle == .registered else { throw VisionInputError.invalidTransition }
        receiveEvent = receive
        startedAt = .now
        lifecycle = .running
        do { try await startCameraInput() } catch {
            lifecycle = .failed
            throw error
        }
    }
    package func pause() async throws {
        guard lifecycle == .running else { throw VisionInputError.invalidTransition }
        lifecycle = .paused
        await stopInput()
        if cameraInput != nil {
            pending = nil
            let inference = worker
            inference?.cancel()
            await inference?.value
        }
    }
    package func resume() async throws {
        guard lifecycle == .paused else { throw VisionInputError.invalidTransition }
        lifecycle = .running
        try await startCameraInput()
        drain()
    }
    private func startCameraInput() async throws {
        guard let cameraInput else { return }
        let frames = try await cameraInput.listenFrames()
        guard !Task.isCancelled, lifecycle == .running else {
            await frames.cancel()
            await frames.join()
            throw CancellationError()
        }
        if let binding, nativeInput == nil, binding.app.pose.status.phase == "idle" {
            binding.app.pose.open(
                sourceID: "vision_source_\(binding.generation)", sessionID: "pose_\(binding.generation)")
        }
        let generation = sessionID
        nativeInput = Task {
            do { try await self.consumeCamera(frames, generation: generation) } catch {
                await frames.cancel()
                await frames.join()
                throw error
            }
            await frames.cancel()
            await frames.join()
        }
    }
    package func waitForInput() async throws {
        guard let input = nativeInput else { return }
        try await withTaskCancellationHandler {
            try await input.value
        } onCancel: {
            input.cancel()
        }
    }
    package func stopInput() async {
        let task = nativeInput
        nativeInput = nil
        task?.cancel()
        _ = await task?.result
    }
    package func stop() async {
        lifecycle = .stopped
        await stopInput()
        pending = nil
        let inference = worker
        inference?.cancel()
        await inference?.value
        receiveEvent = nil
    }

    private func consumeCamera(_ frames: MediaSignalListener<CameraFrame>, generation: String) async throws {
        for try await frame in frames {
            try Task.checkCancellation()
            do { try receive(frame, generation: generation) } catch VisionInputError.expired { continue }
        }
        try Task.checkCancellation()
    }
    package func receive(_ frame: CameraFrame, generation: String, id: String = UUID().uuidString) throws {
        guard lifecycle == .running || lifecycle == .paused else { throw VisionInputError.notRunning }
        guard generation == sessionID else { throw VisionInputError.scopeClosed }
        guard (1...4096).contains(frame.width), (1...4096).contains(frame.height),
            frame.width * frame.height <= 4_194_304, frame.timestamp.isFinite, frame.timestamp >= 0,
            (0...3).contains(frame.rotation), frame.gray64.count == 4096
        else { throw VisionInputError.invalidFrame }
        guard enabled else { return }
        lastInputAt = .now
        lastInputID = id
        let input = Pending(id: id, frame: frame)
        guard !input.expired else {
            expiredInputs += 1
            throw VisionInputError.expired
        }
        guard lastSequence.map({ frame.sequence > $0 }) ?? true,
            lastTimestamp.map({ frame.timestamp >= $0 }) ?? true
        else { throw VisionInputError.outOfOrder }
        if let timings = Self.timings {
            let age = Self.milliseconds(frame.capturedAt.duration(to: .now))
            timings.emitEvent("Camera.Admit", "age_ms=\(age, privacy: .public)")
        }
        lastSequence = frame.sequence
        lastTimestamp = frame.timestamp
        if pending != nil { replacements += 1 }
        pending = input
        drain()
    }

    func pausePose() async throws {
        guard lifecycle == .running, enabled else { throw VisionInputError.notRunning }
        enabled = false
        pending = nil
        let active = worker
        active?.cancel()
        await active?.value
    }

    func resumePose(sourceID: String, sessionID: String) throws {
        guard lifecycle == .running, !enabled, let nodes else { throw VisionInputError.notRunning }
        try Task.checkCancellation()
        cadence = FrameCadence(configuration: cadence.configuration)
        gaze = FaceGazeTracker(mirrored: gaze.mirrored)
        startedAt = .now
        lastFreshResultAt = nil
        lastInputAt = nil
        lastInputID = nil
        presentationError = nil
        fpsWindow = nil
        framesPerSecond = nil
        fpsCompletions = 0
        consecutiveModelFailures = 0
        replacements = 0
        expiredInputs = 0
        processed = 0
        modelFailures = 0
        lastModelError = nil
        nodes.pose.open(sourceID: sourceID, sessionID: sessionID)
        enabled = true
    }

    private func drain() {
        guard lifecycle == .running, worker == nil, pending != nil else { return }
        worker = Task { await inferLatest() }
    }
    private func inferLatest() async {
        guard lifecycle == .running, let input = pending else {
            worker = nil
            return
        }
        pending = nil
        await infer(input)
    }
    private func infer(_ input: Pending) async {
        defer {
            worker = nil
            drain()
        }
        do {
            let image = input.frame
            guard !input.expired else {
                expiredInputs += 1
                return
            }
            let staleBefore = cadence.staleInputs
            guard try cadence.accepts(image, at: .now) else {
                expiredInputs += cadence.staleInputs - staleBefore
                return
            }
            let context = InferenceContext(requestID: input.id, scopeID: sessionID)
            let pixels = try image.withPixelBuffer { try ImageFrame(pixelBuffer: $0, rotation: image.rotation) }
            guard pixels.width == image.width, pixels.height == image.height else {
                throw VisionInputError.invalidFrame
            }
            let inference = PoseRequest(image: pixels, context: context)
            let startedAt = ContinuousClock.now
            if fpsWindow == nil { fpsWindow = startedAt }
            modelStartedAt = startedAt
            modelInFlight = true
            let result: PoseResult
            do {
                defer { modelInFlight = false }
                result = try await pose.estimatePose(inference)
                consecutiveModelFailures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                modelFailures += 1
                consecutiveModelFailures += 1
                lastModelError = String(String(describing: error).prefix(512))
                if let capability = error as? CapabilityError {
                    switch capability {
                    case .invalidRequest, .sessionClosed, .multipleConsumers, .inputFinished: throw error
                    default: break
                    }
                }
                guard consecutiveModelFailures < 3 else { throw error }
                // Keep the single worker slot while incoming frames replace only the pending slot.
                try await Task.sleep(for: .milliseconds(250))
                return
            }
            let finishedAt = ContinuousClock.now
            try Task.checkCancellation()
            guard lifecycle == .running || lifecycle == .paused else { return }
            guard result.context == context else {
                throw CapabilityError.invalidRequest("Pose result context mismatch")
            }
            let inferenceDuration = Self.milliseconds(startedAt.duration(to: finishedAt)) / 1000
            let totalLatency = Self.milliseconds(image.capturedAt.duration(to: finishedAt)) / 1000
            guard !input.expired, totalLatency < cadence.maximumObservationLatency else {
                try cadence.observeTiming(inferenceDuration: inferenceDuration, totalLatency: totalLatency)
                expiredInputs += 1
                return
            }
            let people = try result.people.map { person in
                guard person.keypoints.count == 17 else { throw VisionInputError.invalidFrame }
                return try person.keypoints.enumerated().map { index, point in
                    guard point.joint.rawValue == index else { throw VisionInputError.invalidFrame }
                    return PoseObservation.Joint(x: point.x, y: point.y, confidence: point.confidence)
                }
            }
            let observation = try PoseObservation(
                width: image.width, height: image.height, sequence: image.sequence,
                timestamp: image.timestamp, rotation: image.rotation, people: people)
            try Task.checkCancellation()
            try cadence.observe(observation, inferenceDuration: inferenceDuration, totalLatency: totalLatency)
            fpsCompletions += 1
            if let fpsWindow {
                let elapsed = Self.milliseconds(fpsWindow.duration(to: finishedAt)) / 1000
                if elapsed >= 1 {
                    framesPerSecond = Double(fpsCompletions) / elapsed
                    self.fpsWindow = finishedAt
                    fpsCompletions = 0
                }
            }
            let statistics = PoseOverlayPayload.Statistics(
                queueMilliseconds: Self.milliseconds(image.capturedAt.duration(to: startedAt)),
                inferenceMilliseconds: Self.milliseconds(startedAt.duration(to: finishedAt)),
                totalMilliseconds: totalLatency * 1000,
                framesPerSecond: framesPerSecond, replacements: replacements,
                detectionIntervalMilliseconds: cadence.interval * 1000, imageMotion: cadence.imageActivity)
            let target = gaze.update(observation)
            let sample = VisionSample(
                id: input.id, observation: observation, capturedAt: image.capturedAt,
                presentation: PosePresentationFrame(frame: image),
                overlay: try PoseOverlayPayload.encode(observation, statistics: statistics), tracked: gaze.tracking,
                gaze: target)
            guard let receiveEvent else { throw VisionInputError.notRunning }
            try await receiveEvent(.result(sample))
            try Task.checkCancellation()
            nodes?.publish(sample, statistics: statistics)
            lastFreshResultAt = .now
            processed += 1
        } catch is CancellationError {
            if !Task.isCancelled { await fail(CancellationError(), code: "vision.pose.failed", id: input.id) }
        } catch { await fail(error, code: "vision.pose.failed", id: input.id) }
    }

    private func fail(_ error: any Error, code: String, id: String?) async {
        guard lifecycle == .running || lifecycle == .paused else { return }
        lifecycle = .failed
        pending = nil
        let issue = VisionDiagnostic(code: code, detail: String(String(describing: error).prefix(2048)))
        nodes?.pose.failure(issue)
        do { try await receiveEvent?(.failed(issue, id)) } catch {
            presentationError = String(String(describing: error).prefix(512))
        }
        worker?.cancel()
    }
    package func failInput(_ error: any Error) async {
        await fail(error, code: "vision.input.failed", id: lastInputID)
    }
    package func presentationFinished(failure: String?) {
        presentationError = failure.map { String($0.prefix(512)) }
    }
    package func health(at now: ContinuousClock.Instant = .now) -> VisionHealth {
        var code: String?
        var reason = ""
        if enabled, lifecycle == .running, let startedAt {
            if modelInFlight, let modelStartedAt, modelStartedAt.duration(to: now) >= .seconds(3) {
                code = "vision.pose.stalled"
                reason = "Native pose inference has not returned for at least 3 seconds"
            } else if let presentationError {
                code = "vision.presentation.failed"
                reason = "Pose presentation failed: \(presentationError)"
            } else if (lastInputAt ?? startedAt).duration(to: now) >= .seconds(3) {
                code = "vision.input.stalled"
                reason = "No camera input received for at least 3 seconds"
            } else if (lastFreshResultAt ?? startedAt).duration(to: now) >= .seconds(3) {
                code = "vision.pose.stale"
                reason = "No fresh pose output for at least 3 seconds"
            }
        }
        let detail =
            "\(reason); sequence=\(lastSequence.map(String.init) ?? "none"), processed=\(processed), expired=\(expiredInputs), modelFailures=\(modelFailures), lastModelError=\(lastModelError ?? "none")"
        return VisionHealth(
            diagnostic: code.map { VisionDiagnostic(code: $0, detail: detail) },
            inputID: lastInputID, sequence: lastSequence)
    }
    private static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return max(0, Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15)
    }
}

extension PoseInferenceSession {
    package func run(
        receive: @escaping @Sendable (VisionInput) async throws -> Void,
        output: @escaping @Sendable () async throws -> Void, monitor: @escaping @Sendable () async throws -> Void
    ) async throws {
        do {
            try await start(receive)
            try await VisionPipelineWorkflow.run(
                input: { try await self.waitForInput() },
                inputFailed: { await self.failInput($0) }, output: output,
                stopInput: { await self.stopInput() }, monitor: monitor)
            try Task.checkCancellation()
        } catch {
            await stop()
            throw error
        }
        await stop()
    }
}
