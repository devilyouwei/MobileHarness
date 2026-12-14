#if os(iOS)
    import Actions
    import Foundation
    import FunctionContracts
    import AgentCore
    import Gateway

    @MainActor
    @available(iOS 27, *)
    struct VisionAgentSession {
        let runtime: AgentRuntime
        /// Start one capture generation using the resident role’s bound output port.
        func run(
            source: PoseInferenceSession,
            status: @escaping @MainActor @Sendable (String?, String) -> Void
        ) async throws {
            let session = runtime.visionSession
            let sessionID = source.sessionID
            let vision = VisionEventInput(sessionID: sessionID, context: try runtime.visionContext())
            try await session.prepareForInteraction()
            try await runtime.business.personPose(.opened(session: sessionID))
            do {
                let binding = try await session.boundOutput()
                try await source.run(
                    receive: { try await vision.receive($0) },
                    output: {
                        try await IndependentOutputWorkflow.consumeOutputs(
                            vision.outputs, publicationChannels: session.agent.descriptor.publicationChannels,
                            replacementKey: { VisionEventInput.outputReplacementKey($0.output) },
                            onMediaExpired: { envelope in
                                await source.presentationFinished(
                                    failure: "Pose media expired before presentation; sequence=\(envelope.sequence)")
                            },
                            dispatch: { envelope in
                                try Task.checkCancellation()
                                if case .control(let value) = envelope.output, value.hasPrefix("agent.error:") {
                                    // Present before dispatch: a transport rejection must not hide the failure.
                                    await status("Pose detection stopped. Try again.", sessionID)
                                }
                                let result =
                                    if case .nodeRequest = envelope.output {
                                        try await binding.execution.call(envelope)
                                    } else {
                                        try await binding.route(envelope)
                                    }
                                if envelope.media != nil, !result.isCancellationOnly {
                                    let details = [
                                        result.failure, result.tool?.isError == true ? result.tool?.value : nil,
                                    ]
                                    .compactMap { $0 }.joined(separator: "; ")
                                    await source.presentationFinished(
                                        failure: result.isError
                                            ? (details.isEmpty ? "Media Tool execution failed" : details) : nil)
                                }
                            })
                        try Task.checkCancellation()
                        guard await source.status().lifecycle == .failed else {
                            throw VisionPipelineWorkflow.Failure.outputEnded
                        }
                    },
                    monitor: {
                        try await self.monitorVision(source, status: status, runtime: runtime, sessionID: sessionID)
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
            _ vision: PoseInferenceSession, status: @escaping @MainActor @Sendable (String?, String) -> Void,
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
                        diagnostic: AgentFailureDiagnostic(
                            category: .runtime, code: diagnostic.code, detail: diagnostic.detail))
                    status("Pose detection did not return results. Check the logs.", sessionID)
                } else if reported != nil {
                    reported = nil
                    status(nil, sessionID)
                }
            }
        }

    }
#endif
