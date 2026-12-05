import Foundation
import StorageChat
import UI

/// Data adaptation only; permission and user intent belong to the gateways/Agent.
public enum HistoryPresentationAdapter {
    public static func presentationSnapshot(_ snapshot: AssistantArchive) throws -> HistorySnapshot {
        try snapshot.validate()
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= AssistantHistoryStore.maximumBytes else {
            throw HistoryQueryError.resultTooLarge
        }
        return try JSONDecoder().decode(HistorySnapshot.self, from: data)
    }
    public static func listPresentation(_ store: AssistantHistoryStore) async throws -> HistorySnapshot {
        try metadata(await store.listConversations())
    }
    private static func metadata(_ conversations: [AssistantConversation]) throws -> HistorySnapshot {
        let records = conversations.map { conversation -> AssistantConversation in
            var metadata = conversation
            metadata.turnCount = conversation.turnCount ?? conversation.turns.count
            metadata.latestUser = conversation.latestUser ?? conversation.turns.last.map { String($0.user.prefix(80)) }
            metadata.turns = []
            metadata.taskCompressions = []
            return metadata
        }
        guard let current = records.first else { throw HistoryDetailError.unavailable }
        var archive = AssistantArchive()
        archive.current = current
        archive.past = Array(records.dropFirst())
        return try presentationSnapshot(archive)
    }
    public static func conversation(_ value: AssistantConversation) throws -> HistoryConversation {
        try JSONDecoder().decode(HistoryConversation.self, from: JSONEncoder().encode(value))
    }

}
