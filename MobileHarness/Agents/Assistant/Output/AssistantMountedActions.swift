import Actions
import AgentCore
import Foundation
import FunctionContracts
import UI

extension AssistantChatWorker {
    func projectedActions(session: String) throws -> CapabilityRegistry {
        guard let actionSessions,
            let view = try actionSessions.mountedApps(
                session: session, role: descriptor.id.rawValue,
                access: AgentConfigurations.appAccess(named: State.configurationName))
        else { throw CommunicationError.invalidPayload }
        return try projectActions(in: view)
    }

    func prepareActionMount(session: String) throws -> AgentActionSessions.MountedSnapshot {
        guard let actionSessions else { throw CommunicationError.invalidPayload }
        let access = try AgentConfigurations.appAccess(named: State.configurationName)
        guard
            let snapshot = try actionSessions.prepareMount(
                session: session, role: descriptor.id.rawValue, access: access)
        else { throw CommunicationError.invalidPayload }
        return snapshot
    }

    /// Dispatch a mounted Action in emission order and return its result to the initiating call.
    func dispatchMountedAction(_ call: ActionCall, input: AgentInput, callID: String) async throws -> ToolResult {
        let path = ActionIdentifier(
            domain: call.actionPath.domain, module: call.actionPath.module, function: call.actionPath.function)
        let startedAt = Date()
        let result: Result<ActionCompletion, any Error>
        do {
            _ = try liveActionInput(sessionID: input.sessionID, inputID: input.id, decisionID: roundID)
            guard call.scope == nil, let actionSessions else { throw CommunicationError.invalidPayload }
            try actionSessions.open(session: input.sessionID)
            let access = try AgentConfigurations.appAccess(named: State.configurationName)
            result = .success(
                try actionSessions.perform(
                    path, arguments: call.parameters, session: input.sessionID, role: descriptor.id.rawValue,
                    access: access, validate: { view in _ = try projectActions(in: view) }))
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
            if let argumentError = error as? ActionArguments.ValidationError {
                let report = ActionReport.failureReport(for: argumentError)
                return ToolResult(
                    callID: callID, value: ActionReport.description(for: argumentError),
                    isError: true, failureCode: argumentError.executionFailureCode.rawValue,
                    completion: .report(report.agentValue))
            }
            return ToolResult(
                callID: callID, value: String(describing: error), isError: true, failureCode: "mountActionFailed")
        }
    }

    func projectActions(in view: ActionCapabilityMount.View) throws -> CapabilityRegistry {
        let fixed = descriptor.capabilities
        return try CapabilityRegistry(
            actions: view.loadedDeclarations.map { .init(alias: $0.path.description, declaration: $0) },
            internalActions: fixed.internalActions, internalTools: fixed.internalTools)
    }
}
