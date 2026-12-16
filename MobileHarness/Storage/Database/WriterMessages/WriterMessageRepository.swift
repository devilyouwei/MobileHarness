import Foundation
import StorageCore
import StorageTasks

/// Timeline owner for model messages a request produced before it was bound to a workspace.
public enum WriterPreflightOwner {
    public static let prefix = "writer/preflight_"
    public static func id(_ requestMessageID: UInt64) -> String { prefix + String(requestMessageID) }
}

/// Incoming communication and the optional execution that handled it.
public struct WriterInboxRecord: Sendable {
    public let id: String
    public let sender: String
    public let text: String
    public let created: Double
    public let execution: UInt64?
    package init(id: String, sender: String, text: String, created: Double, execution: UInt64?) {
        self.id = id
        self.sender = sender
        self.text = text
        self.created = created
        self.execution = execution
    }
}

public struct WriterEditRecord: Sendable {
    public let scope: Int64
    public let input: String
    public let task: AgentTaskRecord
    public let messageCount: Int
    public var sortTime: Double { task.finishedAt?.timeIntervalSince1970 ?? .greatestFiniteMagnitude }
    package init(scope: Int64, input: String, task: AgentTaskRecord, messageCount: Int) {
        self.scope = scope
        self.input = input
        self.task = task
        self.messageCount = messageCount
    }
}

public protocol WriterMessageRepository: Sendable {
    func inbox(before: (Double, String)?, limit: Int) async throws -> [WriterInboxRecord]
    func callingRequest(execution: String, callID: String) async throws -> String
    func edits(workspace: String, query: String, before: (Double, Int64)?, limit: Int) async throws
        -> [WriterEditRecord]
    func editPreviews(workspace: String, scope: Int64, after: UInt64, limit: Int) async throws -> [WriterMessagePreview]
    var storageScope: UUID { get }
    func current() async throws -> WriterHistoryMetadata
    func ownerMetadata(_ id: String) async throws -> WriterHistoryMetadata
    func beginMessage(ownerID id: String, identity: WriterMessageIdentity) async throws -> String
    @discardableResult func save(
        ownerID id: String, revision: UInt64, messages: [WriterMessageRecord]
    ) async throws -> [WriterMessageReference]
    func messagePage(ownerID id: String, after: Int64?, limit: Int) async throws -> WriterMessagePage
    func messages(ownerID id: String, after: Int64?, limit: Int) async throws
        -> [WriterMessageRecord]
    func previews(ownerID id: String, after: UInt64, limit: Int, offset: Int)
        async throws -> [WriterMessagePreview]
    func previews(ownerID id: String, before: UInt64?, limit: Int) async throws -> [WriterMessagePreview]
    func messageEvidence(_ id: String) async throws -> [WriterMessageRecord]
    func detailContext(_ id: String, toolCallIDs: [String]) async throws -> WriterMessageDetailContext
    func latestPreviews(ownerID id: String, limit: Int) async throws -> [WriterMessagePreview]
    func unfinishedUserMessages(ownerID id: String) async throws -> [WriterMessageRecord]
    func timelineCount(ownerID id: String) async throws -> Int
    func historyOwnerForInput(_ input: String) async throws -> String?
    func inputRows(_ input: String, ownerID id: String) async throws -> [WriterMessageRecord]
    func historyOwnerForMessage(_ id: String) async throws -> String
}

extension WriterMessageRepository {
    public func messages(ownerID id: String, after: Int64?) async throws -> [WriterMessageRecord] {
        try await messages(ownerID: id, after: after, limit: 50)
    }
    public func latestPreviews(ownerID id: String) async throws -> [WriterMessagePreview] {
        try await latestPreviews(ownerID: id, limit: 10)
    }
}
