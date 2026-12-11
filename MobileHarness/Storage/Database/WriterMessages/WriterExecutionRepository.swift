import Foundation
import StorageCore

public protocol WriterExecutionRepository: Sendable {
    var storageScope: UUID { get }
    func createWorkspace(requestID: String, title: String) async throws -> WriterWorkspaceRecord
    func releaseWorkspace(requestID: String) async throws
    func workspaceIDs(requestID: String) async throws -> [String]
    func delegations(before: UInt64?, limit: Int) async throws -> [WriterRequestRecord]
    func delegationCount() async throws -> Int
    func selectWorkspace(requestID: String, workspaceID: String) async throws -> WriterWorkspaceRecord
    func beginRequest(
        delegateID: String, workspaceID: String?, goal: String, input: String, sourceDialog: String?, agent: String
    )
        async throws -> WriterRequestRecord
    func workspaces(agent: String, before: Int64?, limit: Int) async throws -> [WriterWorkspaceRecord]
    func workspace(_ id: String, agent: String) async throws -> WriterWorkspaceRecord
    func requests(_ id: String, agent: String) async throws -> [WriterRequestRecord]
    /// Finished delegations that recorded messages in a workspace, oldest first, excluding one delegation.
    func workspaceHistory(workspaceID: String, excluding delegateID: String, limit: Int, editTools: [String])
        async throws -> [WriterWorkspaceHistoryRecord]
    func requestStatus(_ delegateID: String, agent: String) async throws -> String?
    func request(_ delegateID: String, agent: String) async throws -> WriterRequestRecord
    func completeRequest(
        _ delegateID: String, eventID: String, result: Data, status: String, failure: String?,
        cancellationReason: String?
    ) async throws
    func retireRequest(_ delegateID: String, failure: String?) async throws
    func prepareWorkspace(workspaceID: String, delegateID: String, agent: String, ready: Bool)
        async throws
    func saveInteraction(delegateID: String, interactionID: String?, data: Data?) async throws
    func acceptWriterInput(_ id: String, requestID: String, questionID: String?) async throws -> Bool
    func acceptWriterCancellation(_ id: String, requestID: String, reason: String) async throws -> Bool
}

/// A finished delegation as one workspace saw it. `editCalls` counts that delegation's completed edit-tool calls
/// attributed to the workspace, which can be nonzero even when the delegation as a whole failed.
public struct WriterWorkspaceHistoryRecord: Sendable {
    public let request: WriterRequestRecord
    public let editCalls: Int
    public let repairEvidence: String?
    public init(request: WriterRequestRecord, editCalls: Int, repairEvidence: String? = nil) {
        self.repairEvidence = repairEvidence
        self.request = request
        self.editCalls = editCalls
    }
}

extension WriterExecutionRepository {
    public func workspaceHistory(workspaceID: String, excluding delegateID: String, limit: Int, editTools: [String])
        async throws -> [WriterWorkspaceHistoryRecord]
    { [] }
    public func delegations(before: UInt64?, limit: Int) async throws -> [WriterRequestRecord] {
        throw RecordStorageError.invalidRecord
    }
    public func delegationCount() async throws -> Int { throw RecordStorageError.invalidRecord }
    public func createWorkspace(requestID: String, title: String) async throws -> WriterWorkspaceRecord {
        throw RecordStorageError.invalidRecord
    }
    public func releaseWorkspace(requestID: String) async throws { throw RecordStorageError.invalidRecord }
    public func workspaceIDs(requestID: String) async throws -> [String] { [] }
    public func selectWorkspace(requestID: String, workspaceID: String) async throws -> WriterWorkspaceRecord {
        throw RecordStorageError.invalidRecord
    }
    public func saveInteraction(delegateID: String, interactionID: String?, data: Data?) async throws {
        throw RecordStorageError.invalidRecord
    }
    public func requestStatus(_ delegateID: String, agent: String) async throws -> String? {
        throw RecordStorageError.invalidRecord
    }
    public func request(_ delegateID: String, agent: String) async throws -> WriterRequestRecord {
        throw RecordStorageError.missingRecord
    }
    public func completeRequest(
        _ delegateID: String, eventID: String, result: Data, status: String, failure: String?,
        cancellationReason: String?
    ) async throws {
        throw RecordStorageError.invalidRecord
    }
    public func retireRequest(_ delegateID: String, failure: String?) async throws {
        throw RecordStorageError.invalidRecord
    }
    public func prepareWorkspace(workspaceID: String, delegateID: String, agent: String) async throws {
        try await prepareWorkspace(workspaceID: workspaceID, delegateID: delegateID, agent: agent, ready: true)
    }
    public func beginRequest(
        delegateID: String, workspaceID: String?, goal: String, input: String, sourceDialog: String?, agent: String
    )
        async throws -> WriterRequestRecord
    { throw RecordStorageError.invalidRecord }
    public func workspaces(agent: String, before: Int64?, limit: Int) async throws -> [WriterWorkspaceRecord] {
        throw RecordStorageError.invalidRecord
    }
    public func workspace(_ id: String, agent: String) async throws -> WriterWorkspaceRecord {
        throw RecordStorageError.missingRecord
    }
    public func requests(_ id: String, agent: String) async throws -> [WriterRequestRecord] {
        throw RecordStorageError.missingRecord
    }
    public func prepareWorkspace(workspaceID: String, delegateID: String, agent: String, ready: Bool)
        async throws
    {
        throw RecordStorageError.invalidRecord
    }
    public func acceptWriterInput(_ id: String, requestID: String, questionID: String?) async throws
        -> Bool
    {
        throw RecordStorageError.invalidRecord
    }
    public func acceptWriterCancellation(_ id: String, requestID: String, reason: String) async throws -> Bool {
        throw RecordStorageError.invalidRecord
    }
}
