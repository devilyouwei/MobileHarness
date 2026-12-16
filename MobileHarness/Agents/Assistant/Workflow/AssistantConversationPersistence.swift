import AgentCore
import Foundation
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

/// Live Agent state stays in memory; normalized SQLite rows are the durable business facts.
public enum AssistantConversationStorage {
    public static func store(
        repository: AgentContextRepository<AssistantContextState>, messages: any AssistantMessageRepository,
        tasks: any AgentTaskRepository,
        conversations: any AssistantConversationRepository, logs: any ModelRequestLogRepository
    ) throws
        -> AssistantHistoryStore
    {
        let records = try AssistantRecordStore(
            repository: messages, tasks: tasks, conversations: conversations, logs: logs)
        return AssistantHistoryStore(
            contextIdentity: repository.scopeID, records: records,
            restore: { history in
                try await repository.update { $0.state.history = history }
            },
            contextLoad: { try await repository.snapshot().state.history },
            contextCommit: { history in try await AssistantHistoryContext.commit(history, to: repository) })
    }
}

extension AssistantChatWorker {
    func captureDecisionText(_ text: String, input: AgentInput) {
        guard decisionTurn?.inputID == input.id else { return }
        decisionTurn?.assistant += text
    }
}

extension AssistantChatWorker {
    func beginHistoryRequest(input: AgentInput, text: String, messages: [ChatMessage]) async throws
        -> AssistantRecord
    {
        let name = try await modelName()
        try await inputAdmission.acquire()
        defer { inputAdmission.release() }
        let history = try await conversations.readCurrent()
        if fullDuplex, history.current.turns.contains(where: { $0.id == input.id }) {
            return try await conversations.prepareAdmittedInput(
                id: input.id, dialogID: history.current.id, user: Self.inputText(input) ?? text,
                request: AgentChatContextBuilder.project(messages), model: name)
        }
        return try await conversations.begin(
            id: input.id, user: Self.inputText(input) ?? text, request: AgentChatContextBuilder.project(messages),
            expecting: history.token, model: name)
    }

    func decisionMetadata(states: [String]? = nil)
        throws
        -> AssistantDecisionMetadata?
    {
        guard promptRegistry != nil else { return nil }
        guard let registry = requestCatalog else { throw HarnessError.invalidTransition }
        let catalog: [String: Any] = [
            "actions": registry.actions.map {
                [
                    "path": $0.path.description, "alias": $0.alias,
                    "route": $0.route.rawValue,
                    "required": $0.requiredParameters.sorted(), "optional": $0.optionalParameters.sorted(),
                ] as [String: Any]
            },
            "tools": try registry.tools.map {
                [
                    "path": $0.path, "alias": $0.alias,
                    "required": $0.requiredParameters.sorted(), "optional": $0.optionalParameters.sorted(),
                    "definitionJSON": try $0.definition.map {
                        String(decoding: try JSONEncoder().encode($0), as: UTF8.self)
                    } ?? "",
                ] as [String: Any]
            },
        ]
        var metadata = AssistantDecisionMetadata(
            mode: "default",
            catalogJSON: String(
                decoding: try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys]), as: UTF8.self))
        metadata.states = states
        return metadata
    }
}
