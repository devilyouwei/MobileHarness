import Foundation
import FunctionContracts
import ModelKit
import OSLog
import PlatformKit
import UI

/// Bounded, low-frequency measurement. Raw PCM stays inside Speech.
public struct MicrophoneObservation: Sendable {
    public let layout: MicrophoneChannelLayout
    public let sampleRate: Int
    public let rms: Float
    public let capturedAt: ContinuousClock.Instant
}

extension SpeechInputSession {
    /// Attach to already admitted hardware; this read-only operation cannot open the microphone.
    package func startInput(sessionID: String) async throws {
        guard nativeInput == nil, nativeInputEpoch == nil else { throw CapabilityError.inputBusy }
        guard let microphoneInput else { throw CapabilityError.unavailable("Microphone input was not injected") }
        _ = try admitsMicrophone(sessionID: sessionID)
        let epoch = UUID()
        nativeInputEpoch = epoch
        var opened: MicrophoneCaptureInput?
        do {
            let capture = try await microphoneInput.listenCapture()
            opened = capture
            await setCaptureDuplex(capture.supportsFullDuplex)
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            _ = try admitsMicrophone(sessionID: sessionID)
            try await configureEnhancement()
            let keywordDetection = await readKeywordDetection()
            unavailableWakeRevision = nil
            let savedName = try await wakeNames?.enrollment.profile()
            wakeProfile = savedName?.matchesName == true ? savedName : nil
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            bindMicrophoneGeneration(capture.generation, keywordDetection: keywordDetection)
            features = .init(
                voiceActivity: mode == .speechAndSoundSource, keyword: keywordDetection.enabled,
                soundDirection: mode != .keywordTest, spectrum: microphoneSpectrum != nil,
                enhancement: enhancementActive)
            nodes.detection.open(capture.generation, features: features)
            await beginVADCapture()
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            nativeInput = Task {
                defer { nodes.detection.close(capture.generation) }
                do { try await self.consumeMicrophone(capture, sessionID: sessionID, epoch: epoch) } catch {
                    await capture.frames.cancel()
                    await capture.frames.join()
                    nodes.detection.fail(capture.generation, error: error)
                    await self.endVADCapture()
                    throw error
                }
                await capture.frames.cancel()
                await capture.frames.join()
                await self.endVADCapture()
            }
        } catch {
            if let id = nativeCaptureGeneration { nodes.detection.close(id) }
            await endVADCapture()
            await opened?.frames.cancel()
            await opened?.frames.join()
            if nativeInputEpoch == epoch { nativeInputEpoch = nil }
            throw error
        }
    }
    package func waitForInput() async throws { try await nativeInput?.value }
    package func stopInput() async {
        nativeInputEpoch = nil
        resumeReader()
        let task = nativeInput
        // Half-duplex retirement joins accepted processing, including final transcription publication.
        if !nativeProcessing { task?.cancel() }
        _ = await task?.result

        if nativeInputEpoch == nil {
            nativeInput = nil
            bindMicrophoneGeneration(nil)
        }
    }
    private func consumeMicrophone(_ capture: MicrophoneCaptureInput, sessionID: String, epoch: UUID) async throws {
        guard let microphoneSpectrum else {
            try await consumeOrderedFrames(capture, sessionID: sessionID, epoch: epoch)
            return
        }
        let display = try await microphoneSpectrum.begin(sessionID: sessionID, captureGeneration: capture.generation)
        // Injected capture sources may only expose the ordered stream.
        let stream: AsyncStream<MicrophoneFrame>
        let relay: AsyncStream<MicrophoneFrame>.Continuation?
        if let native = capture.meterFrames {
            stream = native
            relay = nil
        } else {
            (stream, relay) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        }
        do {
            try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask {
                    try await self.consumeMeter(
                        stream, presenter: microphoneSpectrum, display: display,
                        sessionID: sessionID, epoch: epoch)
                    return false
                }
                group.addTask {
                    defer { relay?.finish() }
                    try await self.consumeOrderedFrames(capture, sessionID: sessionID, epoch: epoch, meter: relay)
                    return true
                }
                while let orderedFinished = try await group.next() {
                    if orderedFinished {
                        group.cancelAll()
                        return
                    }
                }
            }
        } catch {
            await microphoneSpectrum.finish(display)
            throw error
        }
        await microphoneSpectrum.finish(display)
    }

    private func consumeOrderedFrames(
        _ capture: MicrophoneCaptureInput, sessionID: String, epoch: UUID,
        meter: AsyncStream<MicrophoneFrame>.Continuation? = nil
    ) async throws {
        var lastObservation: ContinuousClock.Instant?
        for try await frame in capture.frames {
            await awaitConfiguration()
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            // Listening policy and playback admission are actor-owned; no per-packet MainActor callback.
            guard try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt) else {
                suppressedMicrophonePackets += 1
                continue
            }
            meter?.yield(frame)
            nodes.detection.measure(frame.rms, generation: capture.generation, at: frame.capturedAt)
            // Process inline in this lifetime task; the native FIFO supplies the only pending PCM queue.
            try await processMicrophone(frame, sessionID: sessionID, captureGeneration: capture.generation)
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            if let microphoneObservation,
                lastObservation.map({ $0.duration(to: .now) >= .milliseconds(100) }) ?? true
            {
                let observation = MicrophoneObservation(
                    layout: frame.layout, sampleRate: frame.sampleRate, rms: frame.rms, capturedAt: frame.capturedAt)
                await microphoneObservation(observation)
                lastObservation = .now
            }
        }
        try Task.checkCancellation()
    }

    private func consumeMeter(
        _ frames: AsyncStream<MicrophoneFrame>, presenter: any SpectrumPresenting, display: UUID,
        sessionID: String, epoch: UUID
    ) async throws {
        var samples: [Float] = []
        var sampleRate = 0
        var lastSequence: UInt64?
        var nextUpdate = ContinuousClock.now
        for await frame in frames {
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { return }
            guard try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt) else {
                samples.removeAll(keepingCapacity: true)
                continue
            }
            guard features.spectrum else { continue }
            if sampleRate != frame.sampleRate || lastSequence.map({ $0 &+ 1 != frame.sequence }) == true {
                samples.removeAll(keepingCapacity: true)
            }
            sampleRate = frame.sampleRate
            lastSequence = frame.sequence
            samples.append(contentsOf: frame.omnidirectionalSamples.suffix(AudioSpectrum.sampleCount))
            if samples.count > AudioSpectrum.sampleCount {
                samples.removeFirst(samples.count - AudioSpectrum.sampleCount)
            }
            let now = ContinuousClock.now
            guard now >= nextUpdate else { continue }
            nextUpdate = now + .milliseconds(33)
            let bands = try await AudioSpectrum.measureOffMain(samples, sampleRate: sampleRate)
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch, try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt)
            else { continue }
            try await presenter.present(bands, using: display)
        }
    }
    package func processMicrophone(_ frame: MicrophoneFrame, sessionID: String, captureGeneration: String) async throws
    {
        guard !nativeProcessing else { throw CapabilityError.inputBusy }
        guard try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt) else {
            throw CapabilityError.inputBusy
        }
        guard nativeCaptureGeneration == nil || nativeCaptureGeneration == captureGeneration else {
            throw SpeechAdmissionError.scopeClosed
        }
        guard (8000...192000).contains(frame.sampleRate), !frame.samples.isEmpty, frame.samples.count <= 16000,
            frame.samples.count.isMultiple(of: frame.layout.channelCount), frame.samples.allSatisfy(\.isFinite),
            frame.timestamp.isFinite, frame.timestamp >= 0
        else { throw CapabilityError.invalidRequest("Invalid native PCM") }
        guard lastSequence.map({ frame.sequence > $0 }) ?? true,
            lastTimestamp.map({ frame.timestamp >= $0 }) ?? true
        else { throw SpeechAdmissionError.outOfOrder }
        try Task.checkCancellation()
        let input = SpeechInputContext(
            sessionID: sessionID, generation: captureGeneration,
            sequence: frame.sequence, turn: nil, timestamp: frame.timestamp, capturedAt: frame.capturedAt)
        lastSequence = frame.sequence
        lastTimestamp = frame.timestamp
        nativeProcessing = true
        defer {
            nativeProcessing = false
            let pending = nativePacketWaiters.values
            nativePacketWaiters.removeAll()
            for waiter in pending { waiter.resume() }
        }
        do { try await processAudio(frame, input: input) } catch is CancellationError {
            if !Task.isCancelled, !acceptsRecognition(vadGeneration) { return }
            throw CancellationError()
        } catch {
            if mode == .keywordTest { throw error }
            guard lifecycle != .stopped else { throw CancellationError() }
            await recoverRecognition(error)
        }
    }
    func joinNativePacket() async throws {
        guard nativeProcessing else { return }
        guard nativePacketWaiters.count < 32 else { throw SpeechAdmissionError.capacityExceeded }
        let id = UUID().uuidString
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    waiter.resume(throwing: CancellationError())
                } else {
                    nativePacketWaiters[id] = waiter
                }
            }
        } onCancel: {
            Task { await self.cancelNativePacketWaiter(id) }
        }
        try Task.checkCancellation()
    }
    private func cancelNativePacketWaiter(_ id: String) {
        nativePacketWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
    package func admitsMicrophone(sessionID: String, capturedAt: ContinuousClock.Instant? = nil) throws -> Bool {
        guard lifecycle == .running else { throw SpeechAdmissionError.notRunning }
        guard sessionID == self.sessionID else { throw SpeechAdmissionError.scopeClosed }
        if let capturedAt, let microphoneAdmissionOpenedAt, capturedAt < microphoneAdmissionOpenedAt { return false }
        return !recognitionSuspended
            && (!residentListening
                || (captureOpen && listeningPolicy.enabled))
    }

}
