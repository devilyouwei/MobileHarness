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
}
