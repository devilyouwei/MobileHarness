import AgentCore
import Foundation

extension ApplicationControlAgent {
    private func recordTransactionStep(_ input: AgentInput) async throws {
        let callIDs = Array(pending.keys)
        let categories = environment.keys.map(\.rawValue).sorted()
        try await recordRequestSignal(input, callIDs: callIDs, categories: categories)
    }

    func advanceTransaction(_ input: AgentInput) async throws {
        if case .observation(let message) = input.payload,
            diagnosticContracts.contains(message.contract)
        {
            try await receiveDiagnostic(input, message: message)
            return
        }
        var input = input
        if case .observation(let message) = input.payload, let signal = message.content(as: AgentTaskSignal.self) {
            if signal.kind == .cancel,
                let original = fixedTaskInputs.values.first(where: { $0.taskScope?.id == signal.scope.id })
            {
                try await taskCoordinator.admitFixedTask(signal, input: input)
                let calls = Set(pending.filter { $0.value.taskScope?.id == signal.scope.id }.keys)
                try await contextRepository.update { $0.state.pendingCallIDs.removeAll { calls.contains($0) } }
                for call in calls {
                    pending[call] = nil
                    preferenceCalls.remove(call)
                    if configurationCall == call { configurationCall = nil }
                }
                inputs.remove(original.id)
                if providerSettingsRequest == original.id { providerSettingsRequest = nil }
                if preferenceRequest == original.id { preferenceRequest = nil }
                fixedTaskInputs[original.id] = nil
                guard
                    relay(
                        OutputEnvelope(
                            source: descriptor.id, context: original.context,
                            output: .control("agent.error: task cancelled"), taskScope: original.taskScope))
                else { throw CommunicationError.capacityExceeded }
                try await taskCoordinator.reportFixedTask(
                    signal.scope, input: original,
                    result: ToolResult(callID: original.id, value: "Task cancelled", isError: true), status: .cancelled)
                return
            }
            if signal.kind == .cancel
                || signal.businessContract == AgentTaskContent.contract
            {
                try await taskCoordinator.receive(input)
                return
            }
            let fixed = try AgentFixedTaskInput.unwrap(
                signal, input: input, executor: descriptor.id, decode: ApplicationControlTaskInput.message)
            guard fixedTaskInputs.count < 32 else { throw CommunicationError.capacityExceeded }
            try await taskCoordinator.admitFixedTask(signal, input: input)
            fixedTaskInputs[fixed.id] = fixed
            input = fixed
        }

        try await admission.acquire()
        defer { admission.release() }
        try Task.checkCancellation()
        try await settleDecision(
            passive: acceptsPassive(input), decide: { try receiveDecision(input) },
            record: {
                try await recordTransactionStep(input)
            })
    }

    /// Settles a settings or device Tool result against its original request and starts the follow-up call.
    func settleSettingsOrDeviceCall(_ result: ToolResult, receipt: ExecutionReceipt) throws {
        guard let original = pending[result.callID], original.id == receipt.causality.inputID,
            original.sessionID == receipt.sessionID
        else { throw CommunicationError.invalidPayload }
        pending[result.callID] = nil
        let preferenceFunction = preferenceCalls.remove(result.callID) != nil
        if preferenceFunction, !result.isError {
            let value = try ApplicationControlResourcePolicy.preferenceValue(result.value)
            var arguments = [
                "recognition": value.useCustomRecognition ? "true" : "false",
                "synthesis": value.useCustomSynthesis ? "true" : "false",
            ]
            if let models = value.speechModels { arguments["speechModels"] = try Self.encodeSpeechModels(models) }
            arguments["synthesisVoice"] = value.synthesisVoice
            let call = try ApplicationControlFunctions.speechBinding.call(arguments)
            configurationCall = call.id
            pending[call.id] = original
            try emit(.toolCall(call), for: original)
            processed += 1
            return
        }
        if providerSettingsRequest == original.id { providerSettingsRequest = nil }
        if preferenceRequest == original.id { preferenceRequest = nil }
        if configurationCall == result.callID { configurationCall = nil }
        inputs.remove(original.id)
        try emit(
            .control(result.isError ? "application.control.failed" : "application.control.finished"), for: original)
        processed += 1
    }
    static func encodeSpeechModels(_ models: [String: String]) throws -> String {
        String(decoding: try JSONEncoder().encode(models), as: UTF8.self)
    }

    func settleToolReceipt(_ receipt: ExecutionReceipt) async throws {
        try await admission.acquire()
        defer { admission.release() }
        try Task.checkCancellation()
        guard lifecycle == .running || lifecycle == .paused, case .toolResult(let result) = receipt.payload else {
            throw HarnessError.notRunning
        }
        try await settleDecision(
            passive: true, decide: { try settleSettingsOrDeviceCall(result, receipt: receipt) },
            record: {
                let callIDs = Array(pending.keys)
                let categories = environment.keys.map(\.rawValue).sorted()
                try await contextRepository.recordExecution(receipt, retainingLast: 4096) {
                    $0.state.pendingCallIDs = callIDs
                    $0.state.environmentContracts = categories
                }
            })
    }

    private func settleDecision(passive: Bool, decide: () throws -> Void, record: () async throws -> Void) async throws
    {
        stagedOutputs = []
        do { try decide() } catch {
            stagedOutputs = nil
            throw error
        }
        let outputs = stagedOutputs ?? []
        stagedOutputs = nil
        do { try await record() } catch {
            await stop()
            lifecycle = .failed
            throw error
        }
        guard lifecycle == .running || (lifecycle == .paused && passive) else {
            throw HarnessError.notRunning
        }
        for envelope in outputs {
            if try uiExecution.capture(envelope) { continue }
            guard case .enqueued = continuation.yield(envelope) else {
                await stop()
                lifecycle = .failed
                throw CommunicationError.capacityExceeded
            }
        }
    }
    private func acceptsPassive(_ input: AgentInput) -> Bool {
        switch input.payload {
        case .observation(let message):
            if case .retire? = message.resourceIntent {
                return input.metadata.origin == .local && input.metadata.source == "runtime"
            }
            return message.contract == AppEnvironmentFact.contract
        default: return false
        }
    }
    private func receiveDecision(_ input: AgentInput) throws {
        guard lifecycle == .running || (lifecycle == .paused && acceptsPassive(input)) else {
            throw HarnessError.notRunning
        }
        guard input.sessionID == sessionID || input.taskScope?.executor == .applicationControl else {
            throw CommunicationError.unauthorized
        }
        guard !input.metadata.expired else { throw CommunicationError.invalidPayload }
        switch input.payload {
        case .observation(let message):
            if let fact = message.appEnvironment {
                try receiveEnvironment(fact, message: message, input: input)
            } else if let interaction = message.appInteraction {
                try receiveDeviceRequest(interaction, message: message, input: input)
            } else {
                try receiveSettingsSignal(message, input: input)
            }
        default:
            throw CommunicationError.invalidPayload
        }
    }
}
