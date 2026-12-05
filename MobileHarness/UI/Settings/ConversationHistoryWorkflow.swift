import Foundation

public enum HistoryImageLoadingError: Error { case invalidReference, busy }

/// One root-owned history operation slot. Cancel keeps admission closed until cleanup finishes.
@MainActor
public final class ConversationHistoryWorkflow: ConversationHistoryControlling {
    public let state: any HistoryPresenting
    private let pageSize: Int
    private let dialogNumber: (String) -> Int64?
    private let isBusyError: (any Error) -> Bool
    private let clearLogs: @MainActor (String?) async throws -> Void
    private let deleteArchive: @MainActor (String) async throws -> Void
    private let readSnapshot: @MainActor () async throws -> HistorySnapshotReply
    private let observeChanges: @MainActor () -> AsyncStream<HistoryArchiveChange>
    public func archiveChanges() -> AsyncStream<HistoryArchiveChange> { observeChanges() }
    private let prepare: @MainActor () async throws -> Void
    private let startNewArchive: @MainActor () async throws -> Void
    private let summarizeArchive: @MainActor (String) async throws -> Void
    private let readConversation: @MainActor (String) async throws -> HistoryConversation
    private let readMessage: @MainActor (String) async throws -> HistoryConversation
    private let readPage: @MainActor (String, UInt64, String?) async throws -> HistoryConversation
    private let readArchives: @MainActor (Int64) async throws -> [HistoryConversation]
    private var detailTurns: [String: HistoryTurn] = [:]
    private var loaded = false
    private var stopped = false
    private var task: Task<Void, Never>?
    private var archivePageTask: Task<Void, Never>?
    public init(
        state: any HistoryPresenting,
        pageSize: Int,
        dialogNumber: @escaping (String) -> Int64?,
        isBusyError: @escaping (any Error) -> Bool,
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
        self.pageSize = pageSize
        self.dialogNumber = dialogNumber
        self.isBusyError = isBusyError
        self.clearLogs = clearLogs
        self.deleteArchive = deleteArchive
        self.readSnapshot = readSnapshot
        self.observeChanges = archiveChanges
        self.state = state
        self.prepare = prepare
        self.startNewArchive = startNew
        self.summarizeArchive = summarize
        self.readConversation = readConversation
        self.readMessage = readMessage
        self.readPage = readPage
        self.readArchives = readArchives
    }
    private func refresh() async throws {
        let reply = try await readSnapshot()
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        try state.requirePresentation()
        state.present(
            reply.snapshot, status: reply.checkpointError.map { "The current conversation is unsaved: " + $0 })
        state.present(.hasMoreArchives(reply.snapshot.past.count == pageSize))
        state.present(.archivePaging(.init()))
    }

    public func load() async {
        guard !stopped, !state.isRefreshing, !state.isBusy || archivePageTask != nil else { return }
        state.present(.isRefreshing(true))
        defer { state.present(.isRefreshing(false)) }
        if let archivePageTask {
            archivePageTask.cancel()
            await archivePageTask.value
        }
        guard !Task.isCancelled else { return }
        state.present(.isBusy(true))
        defer { state.present(.isBusy(false)) }
        do {
            try await prepare()
            try Task.checkCancellation()
            try await refresh()
            loaded = true
        } catch {
            guard !Task.isCancelled, !stopped else { return }
            state.present(.status("Could not load conversation history."))
        }
    }
    public func loadConversation(_ id: String) async throws -> HistoryConversation {
        guard dialogNumber(id) != nil else {
            throw HistoryDetailError.unavailable
        }
        let selected = try await readConversation(id)
        guard selected.id == id else { throw HistoryDetailError.unavailable }
        state.present(.selectedConversation(selected))
        detailTurns.removeAll()
        return selected
    }
    public func loadConversation(_ id: String, after: UInt64, taskID: String?) async throws -> HistoryConversation {
        try await readPage(id, after, taskID)
    }
    public func loadMessage(_ turn: HistoryTurn) async throws -> HistoryTurn {
        guard let id = turn.messageID else { return turn }
        let conversation = try await readMessage(id)
        guard let result = ConversationHistoryPresentation.turns(conversation).first else {
            throw HistoryDetailError.unavailable
        }
        if detailTurns.count >= 4, let first = detailTurns.keys.sorted().first { detailTurns[first] = nil }
        detailTurns[result.id] = result
        return result
    }
    public func loadMoreArchives(retry: Bool) async {
        guard !stopped, !Task.isCancelled, !state.isRefreshing, !state.isBusy, state.hasMoreArchives,
            let id = state.archive?.past.last?.id,
            let cursor = dialogNumber(id),
            let ticket = state.beginArchivePage(after: id, retry: retry)
        else { return }
        state.present(.isBusy(true))
        let worker = Task {
            defer {
                state.present(.isBusy(false))
                archivePageTask = nil
            }
            await loadArchivePage(after: cursor, id: id, ticket: ticket)
        }
        archivePageTask = worker
        await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
    private func loadArchivePage(after cursor: Int64, id: String, ticket: UUID) async {
        do {
            try Task.checkCancellation()
            let page = try await readArchives(cursor)
            try Task.checkCancellation()
            guard state.archivePaging.accepts(ticket) else { return }
            guard state.archive?.past.last?.id == id else {
                state.cancelArchivePage(ticket)
                return
            }
            guard page.count <= pageSize,
                page.allSatisfy({
                    guard let number = dialogNumber($0.id) else { return false }
                    return number < cursor
                })
            else { throw HistoryDetailError.unavailable }
            state.appendArchives(page)
            state.present(.hasMoreArchives(page.count == pageSize))
            state.finishArchivePage(ticket)
        } catch is CancellationError {
            state.cancelArchivePage(ticket)
        } catch {
            if Task.isCancelled {
                state.cancelArchivePage(ticket)
            } else {
                state.finishArchivePage(ticket, error: "Could not load history: \(error)")
            }
        }
    }
    public func startNew() {
        perform { try await self.startNewArchive() }
    }
    public func summarize(_ id: String) {
        perform {
            guard self.dialogNumber(id) != nil else {
                throw HistoryDetailError.unavailable
            }
            try await self.summarizeArchive(id)
        }
    }
    public func delete(_ id: String) {
        perform {
            guard self.dialogNumber(id) != nil else {
                throw HistoryDetailError.unavailable
            }
            try await self.deleteArchive(id)
        }
    }
    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !stopped, !state.isRefreshing, !state.isBusy, loaded else { return }
        state.present(.isBusy(true))
        task = Task {
            defer {
                state.present(.isBusy(false))
                task = nil
            }
            do {
                try await operation()
            } catch is CancellationError {
                return
            } catch  where isBusyError(error) {
                state.present(
                    .status("Wait for the current reply or input to finish before starting a new conversation."))
                return
            } catch {
                // Failed title attempts can commit retry evidence.
                do {
                    try await refresh()
                } catch is CancellationError { return } catch {
                    state.present(.status("Could not load conversation history."))
                    return
                }
                state.present(.status("History operation failed. Try again."))
                return
            }
            do {
                try await refresh()
            } catch is CancellationError {
                return
            } catch {
                state.present(.status("Could not load conversation history."))
            }
        }
    }
    public func shutdown() async {
        stopped = true
        task?.cancel()
        archivePageTask?.cancel()
        await task?.value
        await archivePageTask?.value
    }
    public func cancel() { task?.cancel() }
    public func waitUntilIdle() async { await task?.value }
    public func clearRequestLogs(requestID: String?) async throws {
        guard !stopped, !state.isBusy else { throw HistoryImageLoadingError.busy }
        try await clearLogs(requestID)
        detailTurns.removeAll()
        try await refresh()
    }
    public func imageData(_ id: String, for turnID: String) async throws -> Data? {
        try Task.checkCancellation()
        guard let archive = state.archive else { throw HistoryImageLoadingError.invalidReference }
        let selected = state.selectedConversation.flatMap { conversation in
            ([archive.current] + archive.past).contains(where: { $0.id == conversation.id }) ? conversation : nil
        }
        let turn =
            detailTurns[turnID]
            ?? ([archive.current] + archive.past + [selected].compactMap { $0 }).lazy
            .flatMap { ConversationHistoryPresentation.turns($0) }.first { $0.id == turnID }
        guard let turn, turn.attachedImages.contains(where: { $0.id == id }) else {
            throw HistoryImageLoadingError.invalidReference
        }
        if let data = HistoryRecordedImages.data(id, json: turn.requestParametersJSON) { return data }
        throw HistoryImageAvailabilityError.expired
    }
}
