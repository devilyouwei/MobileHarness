import Foundation

/// Joins a session without letting source completion race away its terminal diagnostic.
public enum VisionPipelineWorkflow {
    public enum Failure: Error, Sendable { case inputEnded, outputEnded, unexpectedCancellation }
    private enum Branch: Sendable { case input, output, monitor }
    public static func run(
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

#if os(iOS)
    import FunctionContracts
    import AgentCore
    import Gateway
    import ModelKit
    import PlatformKit

    @MainActor
    @available(iOS 27, *)
    struct VisionAgentSession {
        let runtime: AgentRuntime
        let pose: any PoseCapability
        let camera: any CameraFrameObserving
        /// Start one capture generation using the resident role’s bound output port.
        func run(
            sessionID: String, mirrored: Bool,
            status: @escaping @MainActor @Sendable (String?, String) -> Void
        ) async throws {
            let session = runtime.visionSession
            let vision = try PoseInferenceWorkflow(
                pose: pose, sessionID: sessionID, cameraInput: camera, mirroredGaze: mirrored,
                context: runtime.visionContext())
            try await session.prepareForInteraction()
            try await runtime.business.personPose(.opened(session: sessionID))
            do {
                let binding = try await session.boundOutput()
                try await vision.start()
                try await VisionPipelineWorkflow.run(
                    input: { try await vision.waitForInput() },
                    inputFailed: { error in await vision.failInput(error) },
                    output: {
                        try await IndependentOutputWorkflow.consumeOutputs(
                            vision.outputs, publicationChannels: session.agent.descriptor.publicationChannels,
                            replacementKey: { PoseInferenceWorkflow.outputReplacementKey($0.output) },
                            onMediaExpired: { envelope in
                                await vision.presentationFinished(
                                    failure: "Pose media expired before presentation; sequence=\(envelope.sequence)")
                            },
                            dispatch: { envelope in
                                try Task.checkCancellation()
                                if case .control(let value) = envelope.output, value.hasPrefix("agent.error:") {
                                    // Present before dispatch: a transport rejection must not hide the failure.
                                    await status("Pose detection stopped. Try again.", sessionID)
                                }
                                let result =
                                    if case .toolCall = envelope.output {
                                        try await binding.execution.callTool(envelope)
                                    } else {
                                        try await binding.route(envelope)
                                    }
                                if envelope.media != nil, !result.isCancellationOnly {
                                    let details = [
                                        result.failure, result.tool?.isError == true ? result.tool?.value : nil,
                                    ]
                                    .compactMap { $0 }.joined(separator: "; ")
                                    await vision.presentationFinished(
                                        failure: result.isError
                                            ? (details.isEmpty ? "Media Tool execution failed" : details) : nil)
                                }
                            })
                        try Task.checkCancellation()
                        guard await vision.status().lifecycle == .failed else {
                            throw VisionPipelineWorkflow.Failure.outputEnded
                        }
                    },
                    stopInput: { await vision.stopInput() },
                    monitor: {
                        try await self.monitorVision(vision, status: status, runtime: runtime, sessionID: sessionID)
                    })
                try Task.checkCancellation()
            } catch {
                await vision.stop()
                await session.finishCapture(sessionID: sessionID)
                try await runtime.business.personPose(.closed(session: sessionID))
                throw error
            }
            await vision.stop()
            await session.finishCapture(sessionID: sessionID)
            try await runtime.business.personPose(.closed(session: sessionID))
        }

        private func monitorVision(
            _ vision: PoseInferenceWorkflow, status: @escaping @MainActor @Sendable (String?, String) -> Void,
            runtime: AgentRuntime, sessionID: String
        ) async throws {
            var reported: String?
            while true {
                try await Task.sleep(for: .seconds(1))
                try Task.checkCancellation()
                guard await vision.status().lifecycle == .running else { continue }
                let health = await vision.health()
                if let diagnostic = health.diagnostic {
                    guard reported != diagnostic.code else { continue }
                    reported = diagnostic.code
                    runtime.runtimeLogWorkflow.recordFailure(
                        title: "Vision pipeline stalled", source: "visionPerception", message: diagnostic.detail,
                        failureCode: diagnostic.code,
                        context: .init(workerID: "visionPerception", sessionID: sessionID, inputID: health.inputID),
                        diagnostic: diagnostic)
                    await status("Pose detection did not return results. Check the logs.", sessionID)
                } else if reported != nil {
                    reported = nil
                    await status(nil, sessionID)
                }
            }
        }

    }
#endif
