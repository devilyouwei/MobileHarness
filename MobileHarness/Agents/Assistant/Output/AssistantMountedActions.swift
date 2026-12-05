import Actions
import AgentCore
import Foundation
import UI

extension AssistantChatWorker {
    func projectedActions(session: String) throws -> CapabilityRegistry {
        guard let stateContext else { throw CommunicationError.invalidPayload }
        let access = try AgentConfigurations.appAccess(named: State.configurationName)
        guard let view = try stateContext.mountedApps(session: session, role: descriptor.id.rawValue, access: access)
        else { throw CommunicationError.invalidPayload }
        return try projectActions(in: view)
    }

    /// Dispatch a mounted Action in emission order and return its result to the initiating call.
    func dispatchMountedAction(_ call: ActionCall, input: AgentInput, callID: String) async throws -> ToolResult {
        let path = ActionIdentifier(
            domain: call.actionPath.domain, module: call.actionPath.module, function: call.actionPath.function)
        let startedAt = Date()
        let result: Result<ActionCompletion, any Error>
        do {
            _ = try liveActionInput(sessionID: input.sessionID, inputID: input.id, decisionID: roundID)
            guard call.scope == nil, let stateContext else { throw CommunicationError.invalidPayload }
            try stateContext.open(session: input.sessionID)
            let access = try AgentConfigurations.appAccess(named: State.configurationName)
            guard
                try stateContext.mountedApps(
                    session: input.sessionID, role: descriptor.id.rawValue, access: access,
                    operation: path, arguments: call.parameters,
                    validate: { view in
                        // Reject an unusable catalog before the Actions mount transaction is published.
                        _ = try projectActions(in: view)
                    }) != nil
            else { throw CommunicationError.invalidPayload }
            var receipt = ["operation": path.description]
            receipt["path"] = call.parameters["path"]
            receipt["key"] = call.parameters["key"]
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            result = .success(.value(String(decoding: try encoder.encode(receipt), as: UTF8.self)))
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            result = .failure(error)
        }
        if let controlLog {
            await controlLog.record(
                .agentControl(
                    .init(
                        controlAlias: path.description, callID: callID, source: descriptor.id.rawValue,
                        inputID: input.id, arguments: call.parameters, startedAt: startedAt, endedAt: .now,
                        outcome: result, language: AppLanguage(preferredLanguage: language()))))
        }
        switch result {
        case .success(let completion):
            return ToolResult(
                callID: callID, value: try Self.completionText(completion.agentValue),
                completion: completion.agentValue)
        case .failure(let error):
            return ToolResult(
                callID: callID, value: String(describing: error), isError: true, failureCode: "mountActionFailed")
        }
    }

    private func projectActions(in view: ActionCapabilityMount.View) throws -> CapabilityRegistry {
        let fixed = descriptor.capabilities
        return try CapabilityRegistry(
            actions: view.loadedDeclarations.map { .init(alias: $0.path.description, declaration: $0) },
            internalActions: fixed.internalActions, internalTools: fixed.internalTools)
    }
}
