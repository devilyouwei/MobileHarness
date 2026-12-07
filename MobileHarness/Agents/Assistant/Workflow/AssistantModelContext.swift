import AgentCore
import Foundation
import ModelKit
import StorageChat
import StorageCore
import StorageTasks

import struct Actions.ActionShellPrompt
import struct Actions.ForegroundTaskJournal
import enum FunctionContracts.ActionCallLimits

extension AssistantContextState {
    public static func buildChatMessages(system: String, user: String, conversation: AssistantConversation)
        throws -> [ChatMessage]
    {
        try AssistantHistoryProjection.request(
            system: system, user: user, conversation: conversation, nativeHistory: true,
            templates: AgentPrompts.load(named: configurationName))
    }

    public static func systemPrompt(_ capabilities: CapabilityRegistry) throws -> String {
        try systemPrompt(capabilities, tasks: nil)
    }
    public static func systemPrompt(_ capabilities: CapabilityRegistry, tasks: ForegroundTaskJournal?) throws -> String
    {
        try systemPrompt(
            capabilities, tasks: tasks,
            communication: AgentConfigurations.load(named: configurationName).communication, displayName: nil,
            tree: "")
    }
    /// Order: role, input, output, Actions Shell guide, Actions tree, peer Agents. The display name is the
    /// user-given name as raw text; it is quoted as data in the role section. State media and peer facts follow.
    public static func systemPrompt(
        _ capabilities: CapabilityRegistry, tasks: ForegroundTaskJournal?, communication: CommunicationDeclaration,
        displayName: String?, tree: String
    ) throws -> String {
        var name = ""
        if let displayName {
            let quoted = String(decoding: try JSONEncoder().encode(displayName), as: UTF8.self)
            name = try AgentPrompts.load(named: configurationName).render(
                "assistantDisplayName", variables: ["name": quoted])
        }
        var sections = [
            try AgentConfigurations.identityInstructions(
                named: configurationName,
                variables: ["default": AgentPrompts.defaultOutputLanguage, "displayName": name]),
            try AgentPrompts.assistantInput(),
            try AgentPrompts.load(role: "Assistant", asset: "OutputProtocol.md").render(
                "body", variables: ["callLimit": String(ActionCallLimits.callsPerScope)]),
            try ActionShellPrompt(language: AgentPrompts.language).markdown,
        ]
        // The Shell guide introduces the tree that follows it.
        if !tree.isEmpty { sections += ["", tree] }
        if capabilities.actions.contains(where: { $0.path.description == "send" }) {
            let templates = try AgentPrompts.load(role: configurationName, asset: "Delegation.json")
            let peers = try delegationEntries(communication: communication, templates: templates)
            if !peers.isEmpty { sections += ["", try templates.render("heading"), peers] }
        }
        let result = sections.joined(separator: "\n")
        guard result.utf8.count <= 65_536 else { throw PromptTemplateError.outputTooLarge }
        return result
    }

    private static func delegationEntries(communication: CommunicationDeclaration, templates: PromptTemplates) throws
        -> String
    {
        var entries: [String] = []
        for name in try AgentConfigurations.installedRoleNames() {
            let target = try AgentConfigurations.load(named: name)
            guard AgentTaskMessaging.permits(target: target.agentID, requester: agentID, communication: communication)
            else { continue }
            guard target.communication.requests.contains(AgentTaskRequest.contract) else {
                throw CommunicationError.unsupportedContract
            }
            entries.append(
                try templates.render(
                    "entry",
                    variables: [
                        "id": target.agentID.rawValue,
                        "description": AgentConfigurations.publicDescription(named: name),
                    ]))
        }
        let result = entries.joined(separator: "\n")
        guard result.utf8.count <= 8192 else { throw AgentConfigurationError.invalidField("Agent discovery capacity") }
        return result
    }
}
