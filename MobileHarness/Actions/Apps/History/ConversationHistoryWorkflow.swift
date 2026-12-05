import StorageChat
import StorageCore
import UI

extension ConversationHistoryWorkflow {
    public convenience init(
        state: any HistoryPresenting,
        clearLogs: @escaping @MainActor (String?) async throws -> Void = { _ in throw HistoryDetailError.unavailable },
        prepare: @escaping @MainActor () async throws -> Void,
        readSnapshot: @escaping @MainActor () async throws -> HistorySnapshotReply,
        archiveChanges: @escaping @MainActor () -> AsyncStream<HistoryArchiveChange> = { AsyncStream { $0.finish() } },
        deleteArchive: @escaping @MainActor (String) async throws -> Void,
        startNew: @escaping @MainActor () async throws -> Void,
        summarize: @escaping @MainActor (String) async throws -> Void,
        readConversation: @escaping @MainActor (String) async throws -> HistoryConversation,
        readMessage: @escaping @MainActor (String) async throws -> HistoryConversation = { _ in
            throw HistoryDetailError.unavailable
        },
        readPage: @escaping @MainActor (String, UInt64, String?) async throws -> HistoryConversation = { _, _, _ in
            throw HistoryDetailError.unavailable
        },
        readArchives: @escaping @MainActor (Int64) async throws -> [HistoryConversation] = { _ in
            throw HistoryDetailError.unavailable
        }
    ) {
        self.init(
            state: state, pageSize: HistoryPaging.pageSize,
            dialogNumber: { try? BusinessRecordID.number($0, kind: .dialog) },
            isBusyError: { if case AssistantHistoryError.busy = $0 { true } else { false } },
            clearLogs: clearLogs, prepare: prepare, readSnapshot: readSnapshot, archiveChanges: archiveChanges,
            deleteArchive: deleteArchive,
            startNew: startNew, summarize: summarize, readConversation: readConversation,
            readMessage: readMessage, readPage: readPage, readArchives: readArchives)
    }

    /// Reuses the same paged history presentation for a separately scoped Agent repository.
    @MainActor public static func records(
        store: AssistantHistoryStore, state: ConversationHistoryState,
        mutate: @escaping @MainActor (String, String?) async throws -> Void
    )
        -> ConversationHistoryWorkflow
    {
        let readSnapshot: @MainActor () async throws -> HistorySnapshotReply = {
            let snapshot = try await HistoryPresentationAdapter.listPresentation(store)
            return HistorySnapshotReply(snapshot, checkpointError: await store.lastCheckpointError)
        }
        return ConversationHistoryWorkflow(
            state: state, clearLogs: { try await mutate("clearLogs", $0) }, prepare: {}, readSnapshot: readSnapshot,
            deleteArchive: { id in
                try await mutate("delete", id)
            },
            startNew: {
                try await mutate("startNew", nil)
            },
            summarize: { id in
                try await mutate("title", id)
            },
            readConversation: { try await HistoryPresentationAdapter.conversation(store.page($0)) },
            readMessage: { try await HistoryPresentationAdapter.conversation(store.message($0)) },
            readPage: { try await HistoryPresentationAdapter.conversation(store.page($0, after: $1, taskID: $2)) },
            readArchives: { cursor in
                try await store.archivePage(before: cursor).map { try HistoryPresentationAdapter.conversation($0) }
            })
    }
}
