#if os(iOS)
    import StorageChat
    import StorageTasks
    import Foundation
    import UI

    @MainActor struct HistoryAssembly {
        let mutations: HistoryMutationService
        let binding: ActionAppBinding

        init(
            store: AssistantHistoryStore, tasks: any AgentTaskBoundaryReading, changes: HistoryArchiveChanges,
            ui: UIContainer,
            summarizeTitle: @escaping @Sendable (AssistantConversation) async throws -> String,
            titlePositions: @escaping @Sendable (Int) -> [Int]
        ) {
            mutations = HistoryMutationService(
                store: store, summarizeTitle: summarizeTitle,
                archiveChanged: { await changes.publish($0) }, titlePositions: titlePositions)
            binding = HistoryActionApp.bind(
                history: HistoryQueryService(store: store), historyMutations: mutations,
                ui: ui, fullHistory: HistoryFullReadService(store: store, tasks: tasks))
        }
    }

    /// The current history list subscribes while visible. A newer invalidation covers older ones.
    @MainActor
    final class HistoryArchiveChanges {
        private var closed = false
        private var latest: HistoryArchiveChange?
        private var subscriber: AsyncStream<HistoryArchiveChange>.Continuation?

        func subscribe() -> AsyncStream<HistoryArchiveChange> {
            guard !closed else { return AsyncStream { $0.finish() } }
            subscriber?.finish()
            let stream = AsyncStream<HistoryArchiveChange>.makeStream(bufferingPolicy: .bufferingNewest(1))
            if let latest { stream.continuation.yield(latest) }
            subscriber = stream.continuation
            return stream.stream
        }

        func publish(_ message: String?) {
            guard !closed else { return }
            let change = HistoryArchiveChange(failure: message)
            latest = change
            subscriber?.yield(change)
        }
        func finish() {
            closed = true
            subscriber?.finish()
            subscriber = nil
            latest = nil
        }
    }

    extension HistoryArchiveChanges {
        func controls(for historyUI: UIHistoryContainer) -> ConversationHistoryWorkflow {
            ConversationHistoryWorkflow(
                state: historyUI.presentation, clearLogs: { _ = try await historyUI.requests.submit(.clearLogs($0)) },
                prepare: {},
                readSnapshot: { try await historyUI.readSnapshot() }, archiveChanges: subscribe,
                deleteArchive: { _ = try await historyUI.requests.submit(.delete($0)) },
                startNew: { _ = try await historyUI.requests.submit(.startNew) },
                summarize: { _ = try await historyUI.requests.submit(.summarize($0)) },
                readConversation: { id in
                    guard case .conversation(let value) = try await historyUI.requests.submit(.conversation(id)) else {
                        throw UIRequestError.stale
                    }
                    return value
                },
                readMessage: { id in
                    guard case .conversation(let value) = try await historyUI.requests.submit(.message(id)) else {
                        throw UIRequestError.stale
                    }
                    return value
                },
                readPage: { id, after in
                    guard case .conversation(let value) = try await historyUI.requests.submit(.page(id, after))
                    else { throw UIRequestError.stale }
                    return value
                },
                readArchives: { cursor in
                    guard case .archives(let value) = try await historyUI.requests.submit(.archives(cursor)) else {
                        throw UIRequestError.stale
                    }
                    return value
                })
        }
    }
#endif
