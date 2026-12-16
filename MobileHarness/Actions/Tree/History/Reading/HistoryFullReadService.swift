import Foundation
import FunctionContracts
import StorageChat
import UI

public struct HistoryFullReadService: HistoryFullReadCapability {
    private let store: AssistantHistoryStore
    public init(store: AssistantHistoryStore) { self.store = store }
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
        page.tasks = try await store.taskBoundaries(for: source).map { task in
            guard let status = HistoryTaskStatus(rawValue: task.status) else { throw HistoryDetailError.unavailable }
            return HistoryTask(
                id: task.id, session: task.session, startRequestID: task.startRequestID,
                endRequestID: task.endRequestID,
                requirements: task.requirements, status: status, result: task.result, finishedAt: task.finishedAt)
        }
        return page
    }
}
