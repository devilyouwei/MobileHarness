import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

extension AssistantChatWorker {
    @discardableResult
    func emitAction(
        _ call: ActionCall, for input: AgentInput, modelGenerated: Bool = false, source: Range<Int>? = nil
    ) throws -> Bool {
        guard roundID != nil, activeInput?.id == input.id else { return emit(.actionCall(call), for: input) }
        guard roundCalls.count < ActionCallLimits.callsPerScope else { throw GenerationError.limitExceeded }
        let id = UUID().uuidString

        try roundCoordinator?.register(id: id)
        roundCalls.append(
            .init(id: id, path: call.actionPath.description, tool: false, native: nil, modelGenerated: modelGenerated))
        let accepted = emit(.actionCall(call), for: input, callID: id)
        if accepted, let source,
            decisionTurn?.inputID == input.id, decisionTurn?.replyActions?.requestID == roundID
        {
            decisionTurn?.replyActions?.append(
                id: id, path: call.actionPath, source: source, opensScope: call.scope == .start)
        }
        return accepted
    }

    func modelEvidence(_ event: ChatEvent, input: AgentInput) async throws {
        switch event {
        case .text: break
        case .usage(let usage):
            try await recordGenerationEvidence {
                try await conversations.recordTokenUsage(
                    .init(
                        input: usage.input, generated: usage.generated, total: usage.total,
                        cachedInput: usage.cachedInput, cacheWriteInput: usage.cacheWriteInput), for: input.id)
            }
        case .finished(let reason):
            switch reason {
            case .stop: generationFinishReason = "stop"
            case .lengthLimit: generationFinishReason = "lengthLimit"
            case .toolCalls: generationFinishReason = "toolCalls"
            }
        case .toolCall: break
        }
    }
    func recordGenerationEvidence(_ operation: () async throws -> Void) async throws {
        do { try await operation() } catch {
            feedbackFailure = "Generation history update failed: \(error)"
            throw error
        }
    }
    private func emitReplyWaiting(_ enabled: Bool, requestID: String, for input: AgentInput) async throws {
        let call = try Self.replyWaiting.call(["enabled": enabled ? "true" : "false", "requestID": requestID])
        if let deliverWaitingTool {
            outputSequence += 1
            let envelope = OutputEnvelope(
                source: descriptor.id,
                context: .init(sessionID: uiSessionID ?? input.sessionID, source: descriptor.id.rawValue),
                output: .toolCall(call), sequence: outputSequence)
            if enabled {
                await deliverWaitingTool(envelope)
            } else {
                // Retire the indicator even when the generation task has been cancelled.
                await Task { await deliverWaitingTool(envelope) }.value
            }
        } else {
            guard emit(.toolCall(call), for: input, independentOfRound: true) else { throw HarnessError.queueFull }
        }
    }

    func finishReplyWaiting(_ waitingID: String, input: AgentInput) async throws {
        guard activeReplyWaitingID == waitingID else { return }
        activeReplyWaitingID = nil
        await replyPresentation?(false)
        guard presentsReply else { return }
        try await emitReplyWaiting(false, requestID: waitingID, for: input)
    }
    func dispatchRequest(_ input: AgentInput, requestID: String, model: InferenceModelIdentity? = nil) async throws {
        try await conversations.markModelRequestDispatched(
            input.id, requestID: requestID, modelID: model?.modelID, displayName: model?.displayName)
        try Task.checkCancellation()
        guard roundID == requestID else { throw CancellationError() }
        try beginReplyTurn(input)
        if decisionTurn?.inputID == input.id, decisionTurn?.replyActions?.requestID != requestID {
            decisionTurn?.replyActions = ReplyActions(requestID: requestID)
        }
    }

    func collect(_ request: ChatRequest, input: AgentInput, roundID: String, using chat: any ChatCapability)
        async throws
        -> String
    {
        try Task.checkCancellation()
        let replyWaitingID = roundID
        if presentsReply {
            try await emitReplyWaiting(true, requestID: replyWaitingID, for: input)
            activeReplyWaitingID = replyWaitingID
        }
        if let replyPresentation {
            activeReplyWaitingID = replyWaitingID
            await replyPresentation(true)
        }
        var request = request.measuringInference()
        let recordedRequest = request
        request.onDispatch = { [self] in
            try await self.requireChatAdmission()
            if recordedRequest.metadata?.model == nil { try await self.dispatchRequest(input, requestID: roundID) }
        }
        request.onModelDispatch = { [self] model in
            try await self.requireChatAdmission()
            try await self.dispatchRequest(input, requestID: roundID, model: model)
        }
        let result: Result<String, any Error>
        do {
            try await requireChatAdmission()
            try Task.checkCancellation()
            result = .success(
                try await AgentChatDriver.collect(
                    request, using: chat,
                    consumers: .init(
                        text: { try await self.consumeActionText($0, input: input) },
                        native: { _ = try await self.consumeNativeTools($0, input: input) },
                        evidence: { event in
                            if case .finished = event {
                                try await self.finishReplyWaiting(replyWaitingID, input: input)
                            }
                            try await self.dispatchRequest(input, requestID: roundID)
                            try await self.modelEvidence(event, input: input)
                        },
                        recording: { evidence in
                            if let update = evidence.transport {
                                try await self.conversations.recordModelTransport(update, for: input.id)
                                return
                            }
                            try await self.conversations.recordModelExchange(
                                requestJSON: evidence.requestJSON, response: evidence.responseJSON, for: input.id,
                                initial: evidence.initial)
                        },
                        timing: { timing in
                            try await self.recordGenerationEvidence {
                                try await self.conversations.recordModelTiming(
                                    startedAt: timing.startedAt, firstTokenAt: timing.firstTokenAt,
                                    latency: timing.firstTokenLatency, for: input.id)
                            }
                        },
                        metadata: { metadata in
                            guard metadata.startedAt != nil else { return }
                            try await self.recordGenerationEvidence {
                                try await self.conversations.recordModelMetadata(
                                    providerModelID: metadata.providerModelID, startedAt: metadata.startedAt,
                                    firstOutputAt: metadata.firstOutputAt,
                                    firstOutputLatency: metadata.firstOutputLatency,
                                    completedAt: metadata.completedAt,
                                    usage: metadata.tokenUsage.map {
                                        .init(
                                            input: $0.input, generated: $0.generated, total: $0.total,
                                            cachedInput: $0.cachedInput, cacheWriteInput: $0.cacheWriteInput)
                                    }, finishReason: metadata.finishReason.map(\.rawValue), for: input.id,
                                    requestID: roundID)
                            }
                        })))
        } catch {
            result = .failure(error)
        }
        // Runs for errors before a stream exists as well as cancellation of a live stream.
        try await finishReplyWaiting(replyWaitingID, input: input)
        let answer = try result.get()
        // A tagged turn reserves one Action for caption ownership before consuming model output.
        let captionBeginCalls = begunRoundID == roundID ? 1 : 0
        guard generationCalls > captionBeginCalls else {
            throw CapabilityError.unavailable("LLM returned no speakable answer")
        }
        return answer
    }

    func consumeActionText(
        _ fragments: AsyncThrowingStream<String, any Error>, input: AgentInput
    )
        async throws -> String
    {
        let catalog = requestCatalog ?? modelCapabilities
        var generator = AgentGenerator(
            capabilities: catalog, textMapping: Self.mapText,
            segmentation: try Self.textSegmentation)
        var text = ""
        var emittedCalls = 0
        for try await delta in fragments {
            try Task.checkCancellation()
            try await recordGenerationEvidence { try await conversations.append(delta, to: input.id) }
            text += delta
            try await emitLocatedFunctions(generator.appendLocated(Data(delta.utf8)), for: input, count: &emittedCalls)
        }
        try Task.checkCancellation()
        try await emitLocatedFunctions(generator.finishLocated(), for: input, count: &emittedCalls)
        return text
    }

    func consumeNativeTools(_ calls: AsyncThrowingStream<ChatToolCall, any Error>, input: AgentInput)
        async throws -> String
    {
        let catalog = requestCatalog ?? modelCapabilities
        var emittedCalls = 0
        for try await native in calls {
            try Task.checkCancellation()
            let callID = UUID().uuidString
            try await recordGenerationEvidence {
                try await conversations.recordToolCall(
                    ModelToolCall(
                        id: callID, providerID: native.id, name: native.name,
                        argumentsJSON: native.argumentsJSON), for: input.id)
            }
            let call: ToolCall
            var arguments: [String: ActionArgumentValue]?
            do {
                let decoded = try ToolCallParser.decodeArguments(Data(native.argumentsJSON.utf8))
                arguments = decoded
                call = try catalog.resolveTool(native.name, scalarArguments: decoded, id: callID)
                guard !roundCalls.contains(where: { $0.native?.id == native.id })
                else {
                    throw GenerationError.limitExceeded
                }
                try budget?.reserveNativeCall()

                try roundCoordinator?.register(id: call.id)
                roundCalls.append(
                    .init(id: callID, path: call.toolPath, tool: true, native: native))
                try await emitFunctions([.tool(call)], for: input, count: &emittedCalls)
            } catch {
                do {
                    try await recordGenerationEvidence {
                        try await conversations.recordToolOutcome(
                            callID, for: input.id, state: .failed, error: String(describing: error))
                    }
                } catch {
                    try Task.checkCancellation()
                    emit(.control("agent.historyError: \(error)"), for: input)
                    throw error
                }
                guard let reason = error as? GenerationError,
                    reason == .unknownCapability || reason == .invalidParameters
                else { throw error }
                guard !roundCalls.contains(where: { $0.native?.id == native.id })
                else {
                    throw GenerationError.limitExceeded
                }
                try budget?.reserveNativeCall()
                let registration = catalog.tools.first { $0.alias == native.name }
                let path = registration?.path ?? native.name
                let missing = arguments.flatMap { registration?.requiredParameters.subtracting($0.keys).min() }
                let rejection = CallRejection(
                    kind: .tool, alias: native.name, callID: callID, reason: reason, missingParameter: missing,
                    invalidParameter: arguments.flatMap { registration?.invalidParameter(in: $0) })
                try roundCoordinator?.register(id: callID)
                roundCalls.append(.init(id: callID, path: path, tool: true, native: native, rejection: rejection))
                try acceptResult(
                    .init(
                        callID: callID, value: invocationRejectionValue(rejection), isError: true,
                        failureCode: reason == .invalidParameters ? "invalidArguments" : "invalidInvocation"),
                    at: roundCalls.count - 1)
                try await emitFunctions([.rejected(rejection)], for: input, count: &emittedCalls)
            }
        }
        try Task.checkCancellation()
        return ""
    }
    func emitImmediate(_ text: String, for input: AgentInput) async {
        defer {
            worker = nil
            activeInput = nil
            finishHostCancellation(input)
            drain()
        }
        do {
            let selection = AgentDecisionContext(snapshot: try await contextRepository.snapshot(), input: input)
            let batch = try selection.batch()
            try await contextRepository.update {
                try $0.consume(batch, retainingLast: 4096)
                if $0.work[input.id] == nil { try $0.beginWork(input.id, sessionID: input.sessionID) }
                try $0.transitionWork(input.id, to: .running)
            }
            try beginReplyTurn(input)
            guard text.utf8.count <= 16_384 else { throw CapabilityError.eventTooLarge }
            var generator = AgentGenerator(
                capabilities: modelCapabilities, textMapping: Self.mapText,
                segmentation: try Self.textSegmentation)
            var count = 0
            try await emitFunctions(
                generator.append(AgentGenerator.escapeText(text)) + generator.finish(), for: input, count: &count)
            try await contextRepository.update { try $0.transitionWork(input.id, to: .completed) }
            emit(.control("agent.finished"), for: input)
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError
            do {
                try await contextRepository.update {
                    if $0.work[input.id]?.state.terminal == false {
                        try $0.transitionWork(input.id, to: cancelled ? .cancelled : .failed)
                    }
                }
            } catch { emit(.control("agent.historyError: \(error)"), for: input) }
            if !Task.isCancelled {
                if cancelled {
                    emit(.control("agent.cancelled"), for: input)
                } else {
                    emitFailure(error, for: input)
                }
            }
        }
    }
    func reserveGeneratedCall(count: inout Int) throws {
        guard count < ActionCallLimits.callsPerScope else { throw GenerationError.limitExceeded }
        if roundID != nil {
            guard generationCalls < ActionCallLimits.callsPerScope else { throw GenerationError.limitExceeded }
            generationCalls += 1
        }
        count += 1
    }

    func invocationRejectionValue(_ rejection: CallRejection) throws -> String {
        let correction =
            rejection.reason == .unknownCapability
            ? try AgentPrompts.text("Assistant/ExecutionFeedback", "unknownAlias")
            : try AgentPrompts.text(
                "Assistant/ExecutionFeedback",
                rejection.reason == .mountedActionInsideGroup ? "mountedActionInsideGroup" : "invalidArguments")
        let detail =
            try rejection.missingParameter.map { key in
                try AgentPrompts.text("Assistant/ExecutionFeedback", "missingRequiredArgument", ["key": key])
            } ?? rejection.invalidParameter.map { key in
                try AgentPrompts.text("Assistant/ExecutionFeedback", "invalidArgumentValue", ["key": key])
            } ?? ""
        let loading =
            usesActionTree
            ? try AgentPrompts.text("Assistant/ExecutionFeedback", "loadNode")
            : ""
        return try AgentPrompts.text(
            "Assistant/ExecutionFeedback", "rejection",
            [
                "reason": String(describing: rejection.reason), "kind": String(describing: rejection.kind),
                "alias": rejection.alias,
            ])
            + (try AgentPrompts.text("Assistant/ExecutionFeedback", "notExecuted")) + detail + correction + loading
    }

    func emitFunctions(_ calls: [GenerationEvent], for input: AgentInput, count: inout Int) async throws {
        try await emitLocatedFunctions(calls.map { .init($0) }, for: input, count: &count)
    }

    private func emitLocatedFunctions(
        _ calls: [AgentGenerator.LocatedEvent], for input: AgentInput, count: inout Int
    ) async throws {
        let catalog = requestCatalog ?? modelCapabilities
        for located in calls {
            let event = located.event
            if case .rejected(let rejection) = event {
                try Task.checkCancellation()
                try reserveGeneratedCall(count: &count)
                if rejection.kind != .tool, roundID != nil {
                    let path =
                        catalog.actions.first(where: { $0.alias == rejection.alias })?.path.description
                        ?? rejection.alias

                    let id = UUID().uuidString
                    try roundCoordinator?.register(id: id)
                    roundCalls.append(
                        .init(
                            id: id, path: path, tool: false,
                            native: nil, rejection: rejection))
                    try acceptResult(
                        .init(
                            callID: id, value: try invocationRejectionValue(rejection), isError: true,
                            failureCode: rejection.reason == .invalidParameters
                                ? "invalidArguments" : "invalidInvocation"), at: roundCalls.count - 1)
                }
                guard emit(.rejectedCall(rejection), for: input) else { throw HarnessError.queueFull }
                continue
            }
            if case .tool(let call) = event {
                try Task.checkCancellation()
                try reserveGeneratedCall(count: &count)
                guard emit(.toolCall(call), for: input, callID: roundID == nil ? nil : call.id) else {
                    throw HarnessError.queueFull
                }
                continue
            }
            guard let call = event.actionCall else { continue }
            let modelGenerated: Bool
            if case .action = event { modelGenerated = true } else { modelGenerated = false }
            // Usage counts what the model generated and the request presented, including cancelled or rejected work.
            if modelGenerated, let context = requestActionContext {
                actionSessions?.recordUse(of: call, manifest: context.manifest, publication: context.publication)
            }
            try Task.checkCancellation()
            guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
            if modelGenerated, catalog.actions.contains(where: { $0.path == call.actionPath && $0.runsInSession }) {
                try reserveGeneratedCall(count: &count)
                let id = UUID().uuidString
                let originatingRound = roundID
                try roundCoordinator?.register(id: id)
                if originatingRound != nil {
                    roundCalls.append(
                        .init(id: id, path: call.actionPath.description, tool: false, native: nil, modelGenerated: true)
                    )
                }
                let result = try await performSessionCommand(call, input: input, callID: id)
                if let originatingRound, roundID == originatingRound,
                    let index = roundCalls.firstIndex(where: { $0.id == result.callID })
                {
                    try acceptResult(result, at: index)
                }
                continue
            }
            if call.scope == .end {
                guard emit(.actionCall(call), for: input) else { throw HarnessError.queueFull }
                if let source = located.source, decisionTurn?.inputID == input.id,
                    decisionTurn?.replyActions?.requestID == roundID
                {
                    decisionTurn?.replyActions?.close(source)
                }
                continue
            }
            if let source = located.source, decisionTurn?.inputID == input.id,
                decisionTurn?.replyActions?.requestID == roundID
            {
                decisionTurn?.replyActions?.expect(
                    source, actionCount: located.actionCount, paired: call.scope == .start)
            }
            try reserveGeneratedCall(count: &count)
            if call.actionPath == ActionPath(domain: "Speech", module: "Playback", function: "speak"),
                let text = call.parameters["text"]
            {
                try await emitPlayback(text, for: input, modelGenerated: modelGenerated, source: located.source)
                continue
            }
            if call.actionPath == Self.caption.path, listening?.isSpeaking == false { continue }
            guard try emitAction(call, for: input, modelGenerated: modelGenerated, source: located.source) else {
                throw HarnessError.queueFull
            }
        }
    }

    func emitPlayback(
        _ text: String, for input: AgentInput, modelGenerated: Bool = false, source: Range<Int>? = nil
    ) async throws {
        guard listening?.isSpeaking != false else { return }
        guard let speechOutput else { throw CapabilityError.unavailable("Speech output not configured") }
        let audioID = try await speechOutput.prepare(text: text, input: input)
        do {
            try Task.checkCancellation()
            let call = try Self.playback.call(["audioID": audioID])
            guard try emitAction(call, for: input, modelGenerated: modelGenerated, source: source) else {
                throw HarnessError.queueFull
            }
            captureDecisionText(text, input: input)
        } catch {
            do { try await speechOutput.cancel(audioID: audioID, input: input) } catch let cleanup {
                throw AgentFailure(
                    component: "assistant", operation: "speech.submit", underlying: error, cleanupErrors: [cleanup])
            }
            throw error
        }
    }

    func finishHostCancellation(_ input: AgentInput, force: Bool = false) {
        guard !hostCancellationInProgress || force else { return }
        guard let cancellation = hostCancelledInput, cancellation.id == input.id else { return }
        hostCancelledInput = nil
        replyInputs.remove(input.id)
        if !emit(.control("agent.cancelled"), for: input, terminalRound: cancellation.round) {
            // Explicit bounded rejection: no cancellation success is fabricated for the transport.
            reportHostCancellationFailure = true
        }
    }

    static func failureDescription(_ error: any Error) -> String {
        (error as? any ChatFailureProviding)?.chatFailure.description ?? String(describing: error)
    }

    func emitFailure(_ error: any Error, for input: AgentInput, detail: String? = nil) {
        let cause = (error as? AssistantChatRoundFailure)?.cause ?? error
        let diagnostic: AgentFailureDiagnostic
        if let model = cause as? any ChatFailureProviding {
            let cause = model.chatFailure
            diagnostic = .init(
                category: [.httpStatus, .transport].contains(cause.reason) ? .modelTransport : .modelResponse,
                code: "agent.model." + cause.reason.rawValue, detail: detail ?? Self.failureDescription(error))
        } else if let generation = cause as? GenerationError {
            diagnostic = .init(
                category: .generation, code: "agent.generation." + String(describing: generation),
                detail: detail ?? String(describing: generation))
        } else if cause is ContainerContextError {
            diagnostic = .init(
                category: .context, code: "agent.context.snapshot", detail: detail ?? String(describing: error))
        } else {
            diagnostic = .init(
                category: .runtime, code: "agent.runtime.failed", detail: detail ?? String(describing: error))
        }
        emit(.control("agent.error: \(diagnostic.detail)"), for: input, failure: diagnostic)
    }

    @discardableResult
    func emit(
        _ output: AgentOutput, for input: AgentInput, callID: String? = nil, terminalRound: String? = nil,
        failure: AgentFailureDiagnostic? = nil, independentOfRound: Bool = false
    ) -> Bool {
        if case .control(let value) = output,
            value == "agent.finished" || value == "agent.cancelled" || value.hasPrefix("agent.error:")
        {
            replyInputs.remove(input.id)
        }
        outputSequence += 1
        let outputRoundID: String?
        if independentOfRound {
            outputRoundID = nil
        } else if case .communication = output {
            outputRoundID = nil
        } else if case .actionControl = output {
            outputRoundID = nil
        } else {
            outputRoundID = terminalRound ?? (input.id == activeInput?.id ? roundID : nil)
        }
        switch continuation.yield(
            OutputEnvelope(
                source: descriptor.id, context: input.context, output: output, sequence: outputSequence,
                roundID: outputRoundID,
                callID: callID, taskScope: input.taskScope, failure: failure))
        {
        case .enqueued:
            return true
        case .dropped, .terminated:
            lifecycle = .failed
            queue.removeAll()
            worker?.cancel()
            continuation.finish()
            return false
        @unknown default:
            lifecycle = .failed
            queue.removeAll()
            worker?.cancel()
            continuation.finish()
            return false
        }
    }
}
