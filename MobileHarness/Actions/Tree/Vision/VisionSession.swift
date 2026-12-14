import Foundation
import ModelKit
import PlatformKit

/// Stable owner for one replaceable capture generation and its joined output work.
@MainActor
package final class VisionSession {
    private var work: Task<Void, any Error>?
    private var closed = false

    package var working: Bool { work != nil }

    package func run(_ session: @escaping @MainActor @Sendable () async throws -> Void) async throws {
        guard !closed else { throw VisionInputError.scopeClosed }
        guard work == nil else { throw VisionInputError.busy }
        try Task.checkCancellation()
        // Capture outlives the request that enabled it. Its presentation calls start an independent request chain.
        let task = Task.detached(priority: Task.currentPriority) {
            try Task.checkCancellation()
            try await session()
        }
        work = task
        defer { work = nil }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    package func invalidate() { work?.cancel() }

    package func suspend() async throws {
        let pending = work
        pending?.cancel()
        do { try await pending?.value } catch is CancellationError {} catch { throw error }
    }

    package func stop() async throws {
        closed = true
        subscriber = nil
        try await suspend()
    }

    package init() {}
    package typealias Subscriber =
        @MainActor @Sendable (PoseInferenceSession, @escaping @MainActor @Sendable (String?, String) -> Void)
        async throws -> Void
    private var subscriber: Subscriber?
    private var active: PoseInferenceSession?
    private var generation: UInt64 = 0
    private var transitioning = false
    lazy var app = VisionActionApp(session: self)

    package func listen(_ subscriber: @escaping Subscriber) throws {
        guard !closed, self.subscriber == nil else { throw VisionInputError.invalidTransition }
        self.subscriber = subscriber
    }

    func capture(
        id: String, mirrored: Bool, camera: any CameraFrameObserving, model: any PoseCapability,
        status: @escaping @MainActor @Sendable (String?, String) -> Void
    ) async throws {
        guard let subscriber else { throw VisionInputError.unavailable }
        try await run {
            self.generation += 1
            let session = try PoseInferenceSession(
                pose: model, sessionID: id, cameraInput: camera,
                mirroredGaze: mirrored, binding: (self.app, self.generation))
            self.active = session
            defer {
                self.active = nil
                self.app.gaze.reset()
                self.app.pose.close()
            }
            do {
                try await subscriber(session, status)
            } catch {
                if !(error is CancellationError) {
                    self.app.pose.failure(
                        .init(code: "vision.session.failed", detail: String(String(describing: error).prefix(512))))
                }
                await session.stop()
                throw error
            }
            await session.stop()
        }
    }

    func start(sourceID: String) async throws -> String {
        guard let active, !closed, !transitioning, app.pose.status.sourceID == sourceID,
            !sourceID.isEmpty, app.pose.status.phase != "failed"
        else { throw VisionInputError.scopeClosed }
        if !app.pose.status.sessionID.isEmpty { return app.pose.status.sessionID }
        transitioning = true
        defer { transitioning = false }
        generation += 1
        let id = "pose_\(generation)"
        try await active.resumePose(sourceID: sourceID, sessionID: id)
        guard self.active === active, !closed else { throw VisionInputError.scopeClosed }
        return id
    }

    func stop(sessionID: String) async throws {
        guard let active, !closed, !transitioning, !sessionID.isEmpty, app.pose.status.sessionID == sessionID
        else { throw VisionInputError.scopeClosed }
        transitioning = true
        defer { transitioning = false }
        try await active.pausePose()
        guard self.active === active else { throw VisionInputError.scopeClosed }
        app.gaze.reset()
        app.pose.close(keepSource: true)
    }
}

/// Joins a session without letting source completion race away its terminal diagnostic.
package enum VisionPipelineWorkflow {
    package enum Failure: Error, Sendable { case inputEnded, outputEnded, unexpectedCancellation }
    private enum Branch: Sendable { case input, output, monitor }
    package static func run(
        input: @escaping @Sendable () async throws -> Void,
        inputFailed: @escaping @Sendable (any Error) async -> Void,
        output: @escaping @Sendable () async throws -> Void,
        stopInput: @escaping @Sendable () async -> Void,
        monitor: (@Sendable () async throws -> Void)? = nil
    ) async throws {
        do {
            try await withThrowingTaskGroup(of: Branch.self) { group in
                group.addTask {
                    do {
                        try await input()
                        try Task.checkCancellation()
                        await inputFailed(Failure.inputEnded)
                    } catch is CancellationError {
                        if !Task.isCancelled { await inputFailed(Failure.unexpectedCancellation) }
                    } catch {
                        await inputFailed(error)
                    }
                    return .input
                }
                group.addTask {
                    try await output()
                    return .output
                }
                if let monitor {
                    group.addTask {
                        try await monitor()
                        return .monitor
                    }
                }
                defer { group.cancelAll() }
                while let branch = try await group.next() {
                    if case .output = branch {
                        await stopInput()
                        group.cancelAll()
                        break
                    }
                }
                try Task.checkCancellation()
            }
        } catch {
            await stopInput()
            throw error
        }
        await stopInput()
    }
}
