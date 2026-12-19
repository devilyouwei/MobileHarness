import Foundation
import FunctionContracts
import StorageChat
import StorageTasks
import UI

public struct HistoryFullReadService: HistoryFullReadCapability {
    private let store: AssistantHistoryStore
    private let tasks: (any AgentTaskBoundaryReading)?
    public init(store: AssistantHistoryStore, tasks: (any AgentTaskBoundaryReading)? = nil) {
        self.store = store
        self.tasks = tasks
    }
    public func read(_ query: HistoryReadQuery) async throws -> HistoryReadResult {
        try query.validate()
        try Task.checkCancellation()
        switch query {
        case .snapshot:
            let snapshot = try await HistoryPresentationAdapter.listPresentation(store)
            return .snapshot(.init(snapshot, checkpointError: await store.lastCheckpointError))
        case .conversation(let id): return .conversation(try await page(id))
        case .message(let id):
            return .conversation(try HistoryPresentationAdapter.conversation(await store.message(id)))
        case .page(let id, let after):
            return .conversation(try await page(id, after: after))
        case .archives(let before): return .archives(try await store.archivePage(before: before))
        }
    }

    private func page(_ id: String, after: UInt64 = 0) async throws -> HistoryConversation {
        let source = try await store.page(id, after: after)
        var page = try HistoryPresentationAdapter.conversation(source)
        guard let tasks else { return page }
        guard store.storageScope == nil || store.storageScope == tasks.storageScope else {
            throw HistoryDetailError.unavailable
        }
        let ids = source.turns.flatMap { $0.modelRequests?.map(\.id) ?? [] }
        var seen: Set<String> = []
        for offset in stride(from: 0, to: ids.count, by: 50) {
            try Task.checkCancellation()
            let records = try await tasks.boundaries(agent: "assistant", requestIDs: Set(ids[offset...].prefix(50)))
            for task in records {
                guard let start = task.startRequestID, seen.insert(task.id).inserted else { continue }
                guard let status = HistoryTaskStatus(rawValue: task.status.rawValue) else {
                    throw HistoryDetailError.unavailable
                }
                page.tasks.append(
                    HistoryTask(
                        id: task.id, startRequestID: start, endRequestID: task.endRequestID,
                        requirements: task.requirements, status: status, result: task.summary ?? task.reason,
                        finishedAt: task.finishedAt))
            }
        }
        return page
    }
}
