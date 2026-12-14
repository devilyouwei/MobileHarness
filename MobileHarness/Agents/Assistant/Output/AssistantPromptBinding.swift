import Actions
import AgentCore
import Foundation
import FunctionContracts
import UI

extension AssistantChatWorker: ChannelDependenciesProviding {
    private func promptTree(session: String) throws -> PromptTree? {
        try promptRegistry?.tree(
            session: session, role: descriptor.id.rawValue,
            configuration: AgentConfigurations.promptConfiguration(named: State.configurationName))
    }

    func currentActionRegistry(session: String) throws -> CapabilityRegistry {
        guard let tree = try promptTree(session: session) else { throw CommunicationError.invalidPayload }
        return try actionRegistry(for: tree.node())
    }

    func prepareActionPublication(session: String) throws -> PromptTree.Publication? {
        try promptTree(session: session)?.prepare()
    }

    func actionDependencies(session: String) throws -> AssistantDependencies {
        AssistantDependencies(
            prompt: try promptTree(session: session), ports: descriptor.id == .assistant ? invocationPorts : nil)
    }

    func channelBindings(session: String) throws -> ChannelBindings {
        let dependencies = try actionDependencies(session: session)
        return ActionShell.Dependencies(agent: dependencies, gateway: dependencies).bind { [weak self] view in
            guard let self else { throw CommunicationError.scopeClosed }
            _ = try self.actionRegistry(for: view)
        }
    }

    func recordCommand(
        _ call: ActionCall, envelope: OutputEnvelope, started: Date,
        result: Result<ActionCompletion, any Error>
    ) async {
        guard let controlLog, let callID = envelope.callID else { return }
        await controlLog.record(
            .agentControl(
                .init(
                    controlAlias: call.actionPath.description, callID: callID, source: descriptor.id.rawValue,
                    inputID: envelope.inputID, arguments: call.parameters, startedAt: started, endedAt: .now,
                    outcome: result, language: AppLanguage(preferredLanguage: language()))))
    }

    nonisolated func actionRegistry(for view: ActionCapabilityView) throws -> CapabilityRegistry {
        let fixed = descriptor.capabilities
        return try CapabilityRegistry(
            actions: view.declarations.map { .init(alias: $0.path.description, declaration: $0) },
            internalActions: fixed.internalActions, internalTools: fixed.internalTools)
    }
}
