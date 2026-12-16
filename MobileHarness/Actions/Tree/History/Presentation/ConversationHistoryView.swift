import Foundation

#if os(iOS)
    import SwiftUI
    import UIKit
    import UI

    /// Each Agent supplies its own record view and schema; no history workflow lives in the hub.
    @MainActor
    public struct AgentRecordDestination: Identifiable {
        public let id: String
        public let name: String
        public let summary: String
        private let content: () -> AnyView
        public init<Content: View>(
            id: String, name: String, summary: String, @ViewBuilder content: @escaping () -> Content
        ) {
            self.id = id
            self.name = name
            self.summary = summary
            self.content = { AnyView(content()) }
        }
        public func makeView() -> AnyView { content() }
    }

    @MainActor
    public struct ConversationHistoryView: View {
        @Bindable private var state: ConversationHistoryState
        private let controls: any ConversationHistoryControlling
        public init(state: ConversationHistoryState, controls: any ConversationHistoryControlling) {
            self.state = state
            self.controls = controls
        }
        public var body: some View { AgentConversationHistoryList(state: state, controls: controls) }
    }

    @MainActor
    private struct AgentConversationHistoryList: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Environment(\.recordContextID) private var recordContextID
        @Bindable var state: ConversationHistoryState
        let controls: any ConversationHistoryControlling
        @Environment(\.scenePhase) private var scenePhase
        @FeatureViewState private var deleting: HistoryConversation?
        @FeatureViewState private var clearingLogs = false
        @FeatureViewState private var initialLoad = HistoryInitialLoad()
        @FeatureViewState private var lastArchiveChange: UUID?
        var body: some View {
            List {
                if let status = state.status {
                    Section { Text(appCopy.text(status)).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                Section {
                    if let current = state.archive?.current {
                        if (current.turnCount ?? current.turns.count) == 0 {
                            Text(appCopy.text("No conversations yet.")).foregroundStyle(.secondary)
                        } else {
                            NavigationLink {
                                ConversationHistoryDetail(conversation: current, controls: controls).id(current.id)
                            } label: {
                                row(current)
                            }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        }

                        Button(appCopy.text("New Conversation"), systemImage: "square.and.pencil") {
                            controls.startNew()
                        }
                        .disabled(state.isBusy || (current.turnCount ?? current.turns.count) == 0)
                        .accessibilityIdentifier("history.new")
                    } else if state.status == nil {
                        ProgressView(appCopy.text("Loading conversations…"))
                    } else {
                        Button(appCopy.text("Retry")) { Task { await reload() } }
                    }
                } header: {
                    Text(appCopy.text("Current Conversation"))
                } footer: {
                    Text(appCopy.text("Starting a new conversation archives the current one."))
                }
                Section {
                    if state.archive?.past.isEmpty == true {
                        Text(appCopy.text("No past conversations.")).foregroundStyle(.secondary)
                    }
                    ForEach(state.archive?.past ?? []) { conversation in
                        NavigationLink {
                            ConversationHistoryDetail(conversation: conversation, controls: controls).id(
                                conversation.id)
                        } label: {
                            row(conversation)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .swipeActions {
                            Button(appCopy.text("Delete"), role: .destructive) { deleting = conversation }
                        }
                        if conversation.summaryTitle == nil {
                            Button(appCopy.text("Regenerate Title")) { controls.summarize(conversation.id) }.disabled(
                                state.isBusy)
                            if let error = conversation.titleError {
                                Text(appCopy.format("Title generation failed: %@", error)).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if state.hasMoreArchives, let cursor = state.archive?.past.last?.id {
                        HistoryPagingFooter(
                            cursor: cursor, state: state.archivePaging,
                            enabled: !state.isRefreshing && (!state.isBusy || state.archivePaging.isLoading)
                        ) { retry in await controls.loadMoreArchives(retry: retry) }
                    }
                } header: {
                    Text(appCopy.text("Past Conversations"))
                } footer: {
                    Text(appCopy.text("History is stored only on this device."))
                }
            }
            .navigationContext(
                .agentRecords, itemID: recordContextID,
                content: state.archive == nil ? state.status == nil ? .loading : .failed : .ready,
                overlay: deleting != nil ? .deleteConfirmation : nil
            )
            .navigationTitle(appCopy.text(state.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(appCopy.text("Clear request logs"), systemImage: "trash") { clearingLogs = true }
                }
            }
            .confirmationDialog(
                appCopy.text("Clear all request logs?"), isPresented: $clearingLogs, titleVisibility: .visible
            ) {
                Button(appCopy.text("Clear all logs"), role: .destructive) {
                    Task {
                        do { try await controls.clearRequestLogs(requestID: nil) } catch {
                            state.present(
                                .status(appCopy.format("Could not clear logs: %@", String(describing: error))))
                        }
                    }
                }
            } message: {
                Text(
                    appCopy.text(
                        "Deletes all Assistant and Writer request logs. Conversations, messages, and other details are kept."
                    ))
            }
            .task {
                let changes = controls.archiveChanges()
                if initialLoad.begin() { await reload() }
                for await change in changes {
                    guard lastArchiveChange != change.id else { continue }
                    await controls.waitUntilIdle()
                    guard !Task.isCancelled else { return }
                    await reload()
                    guard !Task.isCancelled else { return }
                    lastArchiveChange = change.id
                    if let failure = change.failure {
                        state.present(.status(appCopy.format("Title generation failed: %@", failure)))
                    }
                }
            }
            .refreshable { await reload() }
            .onDisappear { controls.cancel() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { controls.cancel() } }
            .alert(
                "Delete this conversation?",
                isPresented: Binding(
                    get: { deleting != nil }, set: { if !$0 { deleting = nil } })
            ) {
                Button(appCopy.text("Cancel"), role: .cancel) { deleting = nil }
                Button(appCopy.text("Delete"), role: .destructive) {
                    if let selected = deleting { controls.delete(selected.id) }
                    deleting = nil
                }
            } message: {
                Text(appCopy.text("This cannot be undone."))
            }
        }

        private func reload() async {
            await controls.load()
            initialLoad.finish(succeeded: !Task.isCancelled && state.archive != nil && state.status == nil)
        }

        private func row(_ conversation: HistoryConversation) -> some View {
            HistoryRecordRow(
                title: ConversationHistoryPresentation.title(conversation), icon: "text.bubble", tint: .blue
            ) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(appCopy.format("%ld turns", conversation.turnCount ?? conversation.turns.count))
                            .fixedSize()
                        Spacer(minLength: 8)
                        conversationDate(conversation)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(appCopy.format("%ld turns", conversation.turnCount ?? conversation.turns.count))
                        conversationDate(conversation).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
        private func conversationDate(_ conversation: HistoryConversation) -> some View {
            Text(HistoryListPresentation.date(conversation.createdAt))
                .fixedSize()
                .accessibilityLabel(
                    "Started " + conversation.createdAt.formatted(date: .complete, time: .shortened))
        }

    }

    struct HistoryRecordRow<Metadata: View>: View {
        let title: String
        let icon: String
        let tint: Color
        let metadata: Metadata
        init(title: String, icon: String, tint: Color, @ViewBuilder metadata: () -> Metadata) {
            self.title = title
            self.icon = icon
            self.tint = tint
            self.metadata = metadata()
        }
        var body: some View {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    metadata.font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 12)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 36 }
        }
    }

    private struct HistoryPagingTrigger<Cursor: Hashable & Sendable>: Hashable, Sendable {
        let cursor: Cursor
        let retryID: UUID
        let completionID: UUID?
        let enabled: Bool
    }

    @MainActor
    struct HistoryPagingFooter<Cursor: Hashable & Sendable>: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let cursor: Cursor
        let state: HistoryPageLoading<Cursor>
        var enabled = true
        let load: @MainActor (Bool) async -> Void
        @FeatureViewState private var retryID = UUID()
        @FeatureViewState private var retryRequested = false
        var body: some View {
            VStack(spacing: 8) {
                if let error = state.error {
                    Text(error).font(.footnote).textSelection(.enabled)
                    Button(appCopy.text("Retry")) {
                        retryRequested = true
                        retryID = UUID()
                    }
                    .disabled(!enabled || state.isLoading)
                } else {
                    ProgressView().accessibilityLabel(appCopy.text("Loading more records"))
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .foregroundStyle(.secondary)
            .listRowSeparator(.hidden)
            .task(
                id: HistoryPagingTrigger(
                    cursor: cursor, retryID: retryID, completionID: state.completionID, enabled: enabled)
            ) {
                guard enabled, !Task.isCancelled else { return }
                let retry = retryRequested
                retryRequested = false
                await load(retry)
            }
        }
    }

    @MainActor
    private struct ConversationHistoryDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        private let seed: HistoryConversation
        @FeatureViewState private var loaded: HistoryConversation?
        @FeatureViewState private var initialLoad = HistoryInitialLoad()
        @FeatureViewState private var loadError: String?
        @FeatureViewState private var isRefreshing = false
        @FeatureViewState private var expandedTasks: Set<String> = []
        @FeatureViewState private var taskPages: [String: HistoryConversation] = [:]
        @Environment(\.scenePhase) private var scenePhase
        @FeatureViewState private var messageLoader = HistoryMessageLoader()
        @FeatureViewState private var items: [HistoryTimelineItem] = []
        @FeatureViewState private var pageLoading = HistoryPageLoading<UInt64>()
        @FeatureViewState private var taskLoading: [String: HistoryPageLoading<UInt64>] = [:]
        @FeatureViewState private var pageWorker: Task<Void, Never>?
        @FeatureViewState private var taskWorkers: [String: Task<Void, Never>] = [:]
        @FeatureViewState private var requestNavigation = HistoryRequestNavigation()
        let title: String
        let controls: any ConversationHistoryControlling
        init(conversation: HistoryConversation, controls: any ConversationHistoryControlling) {
            seed = conversation
            title = ConversationHistoryPresentation.title(conversation)
            self.controls = controls
        }
        var body: some View {
            List {
                if let error = loadError ?? messageLoader.error {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        Button(appCopy.text("Retry")) { Task { await reload() } }.disabled(isRefreshing)
                    }
                }
                Section {
                    ForEach(items) { item in
                        switch item {
                        case .request(let turn):
                            requestRow(turn)
                        case .task(let compression, let sources):
                            Group {
                                taskSummary(compression, sourceCount: compression.sources.count)
                                if expandedTasks.contains(compression.taskID) {
                                    let visible =
                                        taskPages[compression.taskID].map(ConversationHistoryPresentation.turns)
                                        ?? sources
                                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, turn in
                                        requestRow(turn, showsIcon: false, endsTask: index == visible.count - 1)
                                    }
                                    if taskPages[compression.taskID] == nil
                                        || taskPages[compression.taskID]?.nextPosition != nil
                                    {
                                        let cursor = taskPages[compression.taskID]?.nextPosition ?? 0
                                        HistoryPagingFooter(
                                            cursor: cursor, state: taskLoading[compression.taskID] ?? .init(),
                                            enabled: !isRefreshing
                                        ) { retry in await loadTask(compression.taskID, after: cursor, retry: retry) }
                                        .listRowInsets(EdgeInsets(top: 8, leading: 52, bottom: 8, trailing: 20))
                                    }
                                }
                            }
                        }
                    }
                    if let next = loaded?.nextPosition {
                        HistoryPagingFooter(cursor: next, state: pageLoading, enabled: !isRefreshing) { retry in
                            await loadPage(after: next, retry: retry)
                        }
                    }
                }
                .listSectionSeparator(.hidden)
            }
            .task(id: seed.id) {
                guard loaded == nil, initialLoad.begin() else { return }
                do { items = try await ConversationHistoryPresentation.timelineOffMain(seed) } catch {
                    initialLoad.finish(succeeded: false)
                    return
                }
                await reload()
                initialLoad.finish(succeeded: !Task.isCancelled && loaded != nil)
            }
            .refreshable { await reload() }
            .overlay {
                if loaded == nil && loadError == nil { ProgressView(appCopy.text("Loading conversation…")) }
            }
            .onDisappear { messageLoader.cancel() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { messageLoader.cancel() } }
            .navigationContext(
                .conversation, itemID: seed.id,
                content: loadError != nil ? .failed : loaded == nil || isRefreshing ? .loading : .ready
            )
            .navigationTitle(String(title.prefix(40)))
            .navigationDestination(isPresented: $requestNavigation.isPresented) {
                if let turn = requestNavigation.turn { ConversationTurnDetail(turn: turn, controls: controls) }
            }
            .toolbar {
                if let loaded {
                    HistoryJSONShareButton(value: loaded, filename: "\(loaded.id).json")
                }
            }
        }
        private func taskSummary(_ compression: HistoryTaskCompression, sourceCount: Int) -> some View {
            let expanded = expandedTasks.contains(compression.taskID)
            return Button {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    if !expandedTasks.insert(compression.taskID).inserted {
                        expandedTasks.remove(compression.taskID)
                    }
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checklist").foregroundStyle(.blue).frame(width: 24)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: compression.goal).font(.headline).foregroundStyle(.blue)
                        HStack(spacing: 6) {
                            Text(
                                appCopy.format(
                                    "%@ · %@ exchanges", String(describing: compression.status.rawValue),
                                    String(describing: sourceCount))
                            )
                            .font(.caption).foregroundStyle(.secondary)
                            typeBadge(appCopy.text("Task"), color: .blue)
                        }
                        if !compression.text.isEmpty {
                            Text(verbatim: compression.text).font(.subheadline).textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tertiary).padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityIdentifier("history.compression.\(compression.taskID)")
            .accessibilityValue(expanded ? appCopy.text("Expanded") : appCopy.text("Collapsed"))
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 20))
            .modifier(HistoryTimelineRowSeparator(leading: expanded && sourceCount > 0 ? 36 : -16))
        }
        private func requestRow(_ turn: HistoryTurn, showsIcon: Bool = true, endsTask: Bool = false) -> some View {
            Button {
                guard !requestNavigation.isPresented else { return }
                messageLoader.open(read: { try await controls.loadMessage(turn) }) { requestNavigation.open($0) }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    if showsIcon {
                        Image(systemName: turn.isReACT == true ? "arrow.clockwise" : "text.bubble")
                            .foregroundStyle(turn.isReACT == true ? Color.orange : Color.secondary).frame(width: 24)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: turn.displayInput).lineLimit(2).truncationMode(.tail)
                            .foregroundStyle(turn.isReACT == true ? Color.orange : Color.primary)
                        Text(verbatim: turn.outputSummary(appCopy)).font(.subheadline).lineLimit(2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            let date = Text(verbatim: turn.dateReport + " · ").foregroundStyle(.secondary)
                            let status = Text(verbatim: turn.stateReport(appCopy)).foregroundStyle(turn.state.color)
                            Text("\(date)\(status)").font(.caption)
                            if turn.coordination?.effectiveInterrupt == true || turn.replyTruncation?.cause != nil {
                                typeBadge(appCopy.text("Interrupt decision"), color: .red)
                            }
                            if turn.isReACT == true {
                                typeBadge("ReACT", color: .orange)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("history.request.\(turn.id)")
            .listRowInsets(EdgeInsets(top: 12, leading: showsIcon ? 16 : 52, bottom: 12, trailing: 20))
            .modifier(HistoryTimelineRowSeparator(leading: showsIcon ? -16 : (endsTask ? -52 : 0)))
            .foregroundStyle(.primary)
        }

        private func reload() async {
            guard !isRefreshing, !Task.isCancelled else { return }
            isRefreshing = true
            messageLoader.cancel()
            defer { isRefreshing = false }
            let readers = Array(taskWorkers.values) + [pageWorker].compactMap { $0 }
            for reader in readers { reader.cancel() }
            for reader in readers { await reader.value }
            // Joined readers cannot append into the refreshed generation or exceed its read bound.
            pageLoading = .init()
            taskLoading.removeAll()
            do {
                try Task.checkCancellation()
                let conversation = try await controls.loadConversation(seed.id)
                let timeline = try await ConversationHistoryPresentation.timelineOffMain(conversation)
                try Task.checkCancellation()
                loaded = conversation
                items = timeline
                taskPages.removeAll()
                loadError = nil
                initialLoad.finish(succeeded: true)
            } catch {
                if !Task.isCancelled { loadError = appCopy.format("Could not load: %@", String(describing: error)) }
            }
        }
        private func loadPage(after: UInt64, retry: Bool) async {
            guard !isRefreshing, !Task.isCancelled, loaded?.nextPosition == after,
                let ticket = pageLoading.begin(after: after, retry: retry)
            else {
                return
            }
            let worker = Task {
                defer { pageWorker = nil }
                await readPage(after: after, ticket: ticket)
            }
            pageWorker = worker
            await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
        }
        private func readPage(after: UInt64, ticket: UUID) async {
            do {
                try Task.checkCancellation()
                let page = try await controls.loadConversation(seed.id, after: after, taskID: nil)
                try Task.checkCancellation()
                guard pageLoading.accepts(ticket) else { return }
                guard page.nextPosition.map({ $0 > after }) ?? true else { throw HistoryDetailError.unavailable }
                guard var conversation = loaded else { throw HistoryDetailError.unavailable }
                try conversation.appendPage(page)
                let timeline = try await ConversationHistoryPresentation.timelineOffMain(conversation)
                try Task.checkCancellation()
                guard pageLoading.accepts(ticket) else { return }
                loaded = conversation
                items = timeline
                pageLoading.finish(ticket)
            } catch is CancellationError {
                pageLoading.cancel(ticket)
            } catch {
                if Task.isCancelled {
                    pageLoading.cancel(ticket)
                } else {
                    pageLoading.finish(ticket, error: appCopy.format("Could not load: %@", String(describing: error)))
                }
            }
        }
        private func loadTask(_ id: String, after: UInt64, retry: Bool) async {
            guard !isRefreshing, !Task.isCancelled, expandedTasks.contains(id) else { return }
            if let page = taskPages[id] {
                guard page.nextPosition == after else { return }
            } else if after != 0 {
                return
            }
            let active = taskLoading.values.filter(\.isLoading).count
            guard let ticket = taskLoading[id, default: .init()].begin(after: after, retry: retry) else { return }
            guard active < 16 else {
                taskLoading[id]?.finish(ticket, error: appCopy.text("Too many tasks are loading. Try again."))
                return
            }
            let worker = Task {
                defer { taskWorkers[id] = nil }
                await readTask(id, after: after, ticket: ticket)
            }
            taskWorkers[id] = worker
            await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
        }
        private func readTask(_ id: String, after: UInt64, ticket: UUID) async {
            do {
                try Task.checkCancellation()
                let page = try await controls.loadConversation(seed.id, after: after, taskID: id)
                try Task.checkCancellation()
                guard taskLoading[id]?.accepts(ticket) == true else { return }
                guard page.nextPosition.map({ $0 > after }) ?? true else { throw HistoryDetailError.unavailable }
                if var existing = taskPages[id] {
                    try existing.appendPage(page)
                    taskPages[id] = existing
                } else {
                    guard page.id == seed.id else { throw HistoryDetailError.unavailable }
                    taskPages[id] = page
                }
                taskLoading[id]?.finish(ticket)
            } catch is CancellationError {
                taskLoading[id]?.cancel(ticket)
            } catch {
                if Task.isCancelled {
                    taskLoading[id]?.cancel(ticket)
                } else {
                    taskLoading[id]?.finish(
                        ticket, error: appCopy.format("Could not load: %@", String(describing: error)))
                }
            }
        }
        private func typeBadge(_ title: String, color: Color) -> some View {
            Text(verbatim: title).font(.caption2.bold())
                .foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(color.opacity(0.15), in: Capsule())
        }

    }

    private struct HistoryJSONDocument<Value: Encodable & Sendable>: Transferable {
        let value: Value
        let filename: String
        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .json) { document in
                try Task.checkCancellation()
                let data = try ConversationHistoryPresentation.jsonData(document.value)
                try Task.checkCancellation()
                return data
            }
            .suggestedFileName { $0.filename }
        }
    }

    private struct HistoryJSONShareButton<Value: Encodable & Sendable>: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let value: Value
        let filename: String
        var body: some View {
            ShareLink(
                appCopy.text("Export"), item: HistoryJSONDocument(value: value, filename: filename),
                preview: SharePreview(filename))
        }
    }

    private struct HistoryTimelineRowSeparator: ViewModifier {
        let leading: CGFloat
        func body(content: Content) -> some View {
            content
                .alignmentGuide(.listRowSeparatorLeading) { _ in leading }
                .alignmentGuide(.listRowSeparatorTrailing) { dimensions in dimensions.width + 20 }
                .listRowSeparator(.hidden, edges: .top)
                .listRowSeparator(.visible, edges: .bottom)
        }
    }

    @MainActor
    private struct ConversationTurnDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @FeatureViewState private var turn: HistoryTurn
        let controls: any ConversationHistoryControlling
        @FeatureViewState private var clearingLog = false
        @FeatureViewState private var clearFailure: String?
        @FeatureViewState private var catalog: HistoryFunctionCatalog?
        @FeatureViewState private var catalogError: String?
        @FeatureViewState private var catalogSource: String?
        @FeatureViewState private var isClearingLog = false
        @FeatureViewState private var statesExpanded = false
        @FeatureViewState private var catalogExpanded = false
        @FeatureViewState private var catalogRawExpanded = false

        init(turn: HistoryTurn, controls: any ConversationHistoryControlling) {
            self._turn = FeatureViewState(initialValue: turn)
            self.controls = controls
        }

        var body: some View {
            Form {
                if let observations = turn.actionObservationResults {
                    Section(appCopy.text("ReACT · Execution observations")) { selectable(observations) }
                }
                let images = turn.detailInputImages
                if turn.detailUserRequest != nil || !images.isEmpty {
                    Section(appCopy.text("User Request")) {
                        if let request = turn.detailUserRequest { selectable(request) }
                        if !images.isEmpty, let json = turn.requestParametersJSON {
                            HistoryImageStrip(images: images, requestJSON: json)
                        }
                    }
                }
                Section(appCopy.text("Assistant Response")) {
                    if !turn.response.isEmpty {
                        selectable(turn.response)
                    } else if (turn.toolCalls ?? []).isEmpty {
                        Text(turn.responseStatus(appCopy)).foregroundStyle(.secondary)
                    }
                    ForEach(turn.toolCalls ?? []) { call in selectable(call.responseReport(appCopy)) }
                }
                if let cause = turn.replyTruncation?.cause {
                    Section(appCopy.text("Interrupt decision")) {
                        Text(appCopy.format("Interrupt: %@", interruptReport(true)))
                        Text(appCopy.text("This reply was interrupted.")).font(.caption).foregroundStyle(.secondary)
                        selectable(appCopy.text("Source: ") + cause.source)
                        selectable(appCopy.text("Capture timestamp: ") + cause.capturedAt)
                        selectable(appCopy.text("Decision route: ") + appCopy.text(cause.route))
                    }
                }
                if let evidence = turn.coordination {
                    let member = evidence.interruptingMember
                    Section(appCopy.text(evidence.effectiveInterrupt == nil ? "Input source" : "Interrupt decision")) {
                        if let interrupt = evidence.effectiveInterrupt {
                            Text(appCopy.format("Interrupt: %@", interruptReport(interrupt)))
                            if interrupt {
                                Text(appCopy.text("This input interrupted the reply in progress."))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        selectable(appCopy.text("Source: ") + (member?.source ?? evidence.source))
                        selectable(appCopy.text("Capture timestamp: ") + (member?.capturedAt ?? evidence.capturedAt))
                        if let route = member?.route ?? evidence.route {
                            selectable(appCopy.text("Decision route: ") + appCopy.text(route))
                        }
                        if let batch = evidence.batchID { selectable(appCopy.text("Primary input: ") + batch) }
                        if let members = evidence.memberIDs, !members.isEmpty {
                            DisclosureGroup(appCopy.format("Batch members · %@", String(describing: members.count))) {
                                ForEach(members, id: \.self) { selectable($0) }
                            }
                        }
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(appCopy.text("Tasks"), systemImage: "checklist").foregroundStyle(.blue)
                            .font(.subheadline.weight(.semibold))
                        taskInformation
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        statesInformation
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        functionCatalog
                    }
                }.accessibilityIdentifier("history.business.context")
                if turn.logsCleared == true {
                    Section {
                        Text(appCopy.text("Logs cleared")).foregroundStyle(.secondary)
                            .accessibilityIdentifier("history.prompts.cleared")
                    }
                } else {
                    Section(appCopy.text("Prompts")) {
                        HistoryPromptLog(requestJSON: turn.requestParametersJSON, attempts: turn.requestPromptAttempts)
                    }
                    Section(appCopy.text("Generation Meta")) {
                        if let error = turn.error { selectable(appCopy.text("Generation Error: ") + error) }
                        Text(appCopy.format("Request ID: %@", turn.id)).font(.caption).textSelection(.enabled)
                        Text(appCopy.format("Input ID: %@", turn.ownerInputID ?? "")).font(.caption).textSelection(
                            .enabled)
                        Text(appCopy.format("Model: %@", turn.model))
                        if let modelID = turn.modelID, modelID != turn.model {
                            Text(appCopy.format("Model ID: %@", modelID)).font(.caption).textSelection(.enabled)
                        }
                        if let providerModelID = turn.providerModelID, providerModelID != turn.modelID {
                            Text(appCopy.format("Provider model: %@", providerModelID)).font(.caption).textSelection(
                                .enabled)
                        }
                        Text(turn.firstTokenReport(appCopy))
                        Text(
                            appCopy.format(
                                "State: %@; Finish Reason: %@", turn.stateReport(appCopy), turn.finishReason ?? ""))
                        Text(appCopy.format("Temperature: %@", String(describing: turn.temperature)))
                        Text(turn.tokenReport(appCopy))
                    }
                    Section {
                        if let clearFailure { Text(clearFailure).foregroundStyle(.red) }
                        Button(appCopy.text("Clear this request log"), role: .destructive) { clearingLog = true }
                            .disabled(isClearingLog || turn.messageID?.hasPrefix("request_") != true)
                        if isClearingLog { ProgressView() }
                    }
                }
            }
            .navigationContext(.turn, itemID: turn.id)
            .navigationTitle(appCopy.text("Conversation details"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HistoryJSONShareButton(value: turn, filename: "\(turn.id).json")
                }
            }
            .confirmationDialog(
                appCopy.text("Clear this request log?"), isPresented: $clearingLog, titleVisibility: .visible
            ) {
                Button(appCopy.text("Clear log"), role: .destructive) {
                    Task {
                        guard !isClearingLog else { return }
                        isClearingLog = true
                        clearFailure = nil
                        defer { isClearingLog = false }
                        do {
                            guard let id = turn.messageID else { throw HistoryDetailError.unavailable }
                            try await controls.clearRequestLogs(requestID: id)
                            turn = ConversationHistoryPresentation.clearingLogs(turn)
                        } catch { clearFailure = appCopy.format("Could not clear logs: %@", String(describing: error)) }
                    }
                }
            } message: {
                Text(appCopy.text("Deletes the full request and any images in the log. Other details are kept."))
            }
            .task(id: turn.decisionMetadata?.catalogJSON) {
                guard let source = turn.decisionMetadata?.catalogJSON, source != catalogSource else { return }
                catalog = nil
                catalogError = nil
                do {
                    let result = try await ConversationHistoryPresentation.functionCatalogOffMain(source)
                    try Task.checkCancellation()
                    catalog = result
                    catalogSource = source
                } catch {
                    guard !Task.isCancelled else { return }
                    catalogError = error.localizedDescription
                    catalogSource = source
                }
            }
        }

        private var taskInformation: some View {
            VStack(alignment: .leading, spacing: 10) {
                if turn.decisionMetadata == nil && turn.historyTaskID == nil {
                    Text(appCopy.text("Not recorded")).foregroundStyle(.secondary)
                }
                if let metadata = turn.decisionMetadata {
                    Text(
                        metadata.execution.map {
                            $0 == "foreground" ? appCopy.text("Foreground task") : appCopy.text("Background task")
                        } ?? appCopy.text("Default conversation at request")
                    ).font(.caption).foregroundStyle(.secondary)
                    if let goal = metadata.taskGoal, !goal.isEmpty {
                        Text(verbatim: goal).font(.subheadline).textSelection(.enabled)
                    }
                }
                ForEach(ConversationHistoryPresentation.taskReferences(for: turn)) { reference in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            reference.isHistoryOwner
                                ? (reference.wasActiveAtRequest
                                    ? appCopy.text("Task ID · Active at request") : appCopy.text("Task ID"))
                                : appCopy.text("Active task ID at request")
                        ).font(.caption).foregroundStyle(.secondary)
                        selectable(reference.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func contextLabel(_ title: String, icon: String, color: Color) -> some View {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 24).accessibilityHidden(true)
                Text(title)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(color)
            .frame(minHeight: 28)
        }

        @ViewBuilder private var functionCatalog: some View {
            let label = contextLabel(appCopy.text("Function Catalog"), icon: "function", color: .green)
            if turn.decisionMetadata != nil {
                let summary = catalog.map {
                    appCopy.format("%ld Actions · %ld Tools", $0.actions.count, $0.tools.count)
                }
                HistoryCatalogToggle(isExpanded: $catalogExpanded, summary: summary) { label }
            } else {
                label
                Text(appCopy.text("Not recorded")).foregroundStyle(.secondary)
            }
            if catalogExpanded, turn.decisionMetadata != nil {
                if let catalog {
                    catalogGroup(appCopy.text("Actions"), entries: catalog.actions, color: .blue)
                    catalogGroup(appCopy.text("Tools"), entries: catalog.tools, color: .purple)
                } else if let catalogError {
                    Text(appCopy.text("Unable to read Function Catalog")).foregroundStyle(.orange)
                    selectable(catalogError)
                    HistoryCatalogToggle(isExpanded: $catalogRawExpanded) { Text(appCopy.text("Raw JSON")) }
                    if catalogRawExpanded {
                        selectable(turn.decisionMetadata?.catalogJSON ?? "")
                    }
                }
            }
        }

        @ViewBuilder private func catalogGroup(
            _ title: String, entries: [HistoryFunctionRegistration], color: Color
        ) -> some View {
            Text(verbatim: "\(title) · \(entries.count)").font(.subheadline.weight(.semibold)).foregroundStyle(color)
            ForEach(Array(entries.sorted { ($0.alias, $0.path) < ($1.alias, $1.path) }.enumerated()), id: \.offset) {
                _, entry in
                HistoryCatalogEntryRow(entry: entry)
            }
        }

        @ViewBuilder private var statesInformation: some View {
            let label = contextLabel(appCopy.text("States"), icon: "square.stack.3d.down.right", color: .orange)
            if let states = turn.decisionMetadata?.states, !states.isEmpty {
                HistoryCatalogToggle(isExpanded: $statesExpanded, summary: states.count.formatted()) { label }
                if statesExpanded {
                    HistoryStateFlowLayout(spacing: 8) {
                        ForEach(states, id: \.self) { path in
                            Text(verbatim: path)
                                .font(.caption).textSelection(.enabled)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.orange.opacity(0.12), in: Capsule())
                        }
                    }
                }
            } else {
                label
                Text(appCopy.text(turn.decisionMetadata?.states == nil ? "Not recorded" : "None"))
                    .foregroundStyle(.secondary)
            }
        }

        private func interruptReport(_ interrupt: Bool) -> String {
            appCopy.text(interrupt ? "Yes" : "No")
        }

        private func selectable(_ text: String) -> some View {
            Text(verbatim: text)
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Each toggle is a separate Form row; no ancestor row contains child buttons.
    private struct HistoryCatalogToggle<Label: View>: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Binding var isExpanded: Bool
        var summary: String? = nil
        @ViewBuilder var label: () -> Label

        var body: some View {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    label()
                    Spacer(minLength: 0)
                    if let summary {
                        Text(verbatim: summary).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tertiary).frame(width: 12)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? appCopy.text("Expanded") : appCopy.text("Collapsed"))
        }
    }

    struct HistoryCatalogEntryRow: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let entry: HistoryFunctionRegistration
        @FeatureViewState private var isExpanded = false
        @FeatureViewState private var definitionExpanded = false

        var body: some View {
            Group {
                HistoryCatalogToggle(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: entry.alias).font(.system(.subheadline, design: .monospaced))
                        Text(verbatim: entry.path).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 16)
                if isExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        if let channel = entry.channel { Text(verbatim: appCopy.text("Channel: ") + channel) }
                        if !entry.required.isEmpty {
                            Text(verbatim: appCopy.text("Required: ") + entry.required.sorted().joined(separator: ", "))
                        }
                        if !entry.optional.isEmpty {
                            Text(verbatim: appCopy.text("Optional: ") + entry.optional.sorted().joined(separator: ", "))
                        }
                        if entry.required.isEmpty && entry.optional.isEmpty {
                            Text(appCopy.text("No parameters")).foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .padding(.leading, 32)
                    if let definition = entry.definitionJSON, !definition.isEmpty {
                        HistoryCatalogToggle(isExpanded: $definitionExpanded) { Text(appCopy.text("Definition")) }
                            .padding(.leading, 32)
                        if definitionExpanded {
                            Text(verbatim: definition).font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled).padding(.leading, 48)
                        }
                    }
                }
            }
        }
    }

    struct HistoryStateFlowLayout: Layout {
        let spacing: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let idealWidth = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(.unspecified).width + spacing }
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? max(0, idealWidth - spacing)
            return arrangement(subviews, width: width).size
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let result = arrangement(subviews, width: bounds.width)
            for (index, subview) in subviews.enumerated() {
                subview.place(
                    at: CGPoint(x: bounds.minX + result.origins[index].x, y: bounds.minY + result.origins[index].y),
                    anchor: .topLeading, proposal: ProposedViewSize(result.sizes[index]))
            }
        }

        private func arrangement(_ subviews: Subviews, width: CGFloat)
            -> (origins: [CGPoint], sizes: [CGSize], size: CGSize)
        {
            let availableWidth = max(0, width)
            var origins: [CGPoint] = []
            var sizes: [CGSize] = []
            var x: CGFloat = 0
            var y: CGFloat = 0
            var rowHeight: CGFloat = 0
            for subview in subviews {
                let size = subview.sizeThatFits(ProposedViewSize(width: availableWidth, height: nil))
                if x > 0, x + size.width > availableWidth {
                    x = 0
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                origins.append(CGPoint(x: x, y: y))
                sizes.append(size)
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return (origins, sizes, CGSize(width: availableWidth, height: y + rowHeight))
        }
    }

    @MainActor
    private struct HistoryImageStrip: View {
        let images: [HistoryImageReference]
        let requestJSON: String
        var body: some View {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, reference in
                        HistoryImageThumbnail(reference: reference, requestJSON: requestJSON)
                    }
                }
            }
        }
    }

    @MainActor
    private struct HistoryImageThumbnail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let reference: HistoryImageReference
        let requestJSON: String
        @FeatureViewState private var data: Data?
        @FeatureViewState private var thumbnail: UIImage?
        @FeatureViewState private var failed = false
        @FeatureViewState private var loading = true
        @FeatureViewState private var retry = 0
        @FeatureViewState private var inspecting = false

        var body: some View {
            ZStack {
                if let thumbnail {
                    Button {
                        inspecting = true
                    } label: {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                            .frame(width: 112, height: 84).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(appCopy.text("View image from history"))
                    .accessibilityIdentifier("history.image.\(reference.id)")
                } else if loading {
                    ProgressView().frame(width: 112, height: 84)
                } else if failed {
                    Button(appCopy.text("Retry image"), systemImage: "arrow.clockwise") { retry += 1 }
                        .frame(width: 112, height: 84)
                }
            }
            .frame(width: 112, height: 84)
            .task(id: [requestJSON, reference.id, String(retry)]) {
                loading = true
                failed = false
                thumbnail = nil
                data = nil
                let bytes = await HistoryRecordedImages.promptImageData(reference.id, json: requestJSON)
                let image: UIImage? =
                    if let bytes {
                        await HistoryImageDecoder.decode(bytes, maximumPixelSize: 320)
                    } else { nil }
                guard !Task.isCancelled else { return }
                data = bytes
                thumbnail = image
                failed = image == nil
                loading = false
            }
            .retainedFullScreenCover(isPresented: $inspecting) {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    if let data { HistoryImagePreview(data: data) }
                    Button(appCopy.text("Close"), systemImage: "xmark") { inspecting = false }
                        .padding().foregroundStyle(.white)
                        .background(.black.opacity(0.65), in: Capsule()).padding()
                }
            }
        }

    }

    @MainActor
    struct HistoryImagePreview: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let data: Data
        @FeatureViewState private var image: UIImage?
        @FeatureViewState private var failed = false
        @FeatureViewState private var retry = 0
        var body: some View {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if failed {
                    VStack {
                        Text(appCopy.text("Could not open image"))
                        Button(appCopy.text("Retry"), systemImage: "arrow.clockwise") { retry += 1 }
                    }.foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: retry) {
                failed = false
                let prepared = await HistoryImageDecoder.decode(data, maximumPixelSize: 2048)
                guard !Task.isCancelled else { return }
                image = prepared
                failed = prepared == nil
            }
        }
    }

    @MainActor
    enum HistoryImageDecoder {
        static func decode(_ data: Data, maximumPixelSize: Int) async -> UIImage? {
            guard !Task.isCancelled, data.count <= 4 * 1024 * 1024, let image = UIImage(data: data) else { return nil }
            let longestSide = max(image.size.width, image.size.height)
            guard longestSide > 0 else { return nil }
            let scale = min(1, CGFloat(maximumPixelSize) / longestSide)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            return await image.byPreparingThumbnail(ofSize: size)
        }
    }
    struct HistoryPromptLog: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let requestJSON: String?
        let attempts: [HistoryPromptAttempt]?
        @FeatureViewState private var expansionOverrides: [Int64: Bool] = [:]

        var body: some View {
            if let attempts, attempts.count > 1 {
                ForEach(attempts) { attempt in
                    DisclosureGroup(
                        appCopy.format("Request attempt %lld", attempt.index + 1),
                        isExpanded: Binding(
                            get: { expansionOverrides[attempt.id] ?? (attempt.id == attempts.last?.id) },
                            set: { expansionOverrides[attempt.id] = $0 })
                    ) {
                        HistoryPromptCapture(requestJSON: attempt.requestJSON ?? requestJSON, attempt: attempt)
                    }
                }
            } else {
                HistoryPromptCapture(requestJSON: requestJSON, attempt: attempts?.first)
            }
        }
    }

    private struct HistoryPromptCapture: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let requestJSON: String?
        let attempt: HistoryPromptAttempt?
        @FeatureViewState private var content: (messages: [HistoryMessage], tools: [String])?

        var body: some View {
            Group {
                if let attempt {
                    LabeledContent(appCopy.text("Request capture"), value: captureLabel(attempt))
                }
                if let requestJSON, !requestJSON.isEmpty {
                    if let content {
                        if content.messages.isEmpty {
                            Text(appCopy.text("Prompt messages unavailable")).foregroundStyle(.secondary)
                        }
                        HistoryPromptItems(messages: content.messages, requestJSON: requestJSON)
                        if !content.tools.isEmpty {
                            DisclosureGroup(appCopy.text("Functions")) {
                                ForEach(Array(content.tools.enumerated()), id: \.offset) { index, definition in
                                    DisclosureGroup(appCopy.format("Tool %ld", index + 1)) {
                                        Text(verbatim: definition).font(.caption.monospaced()).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    } else {
                        ProgressView()
                    }
                } else {
                    Text(appCopy.text("Prompt messages unavailable")).foregroundStyle(.secondary)
                }
            }.task(id: requestJSON) {
                content = nil
                guard let requestJSON, !requestJSON.isEmpty else { return }
                let parsed = await HistoryRecordedImages.promptContent(requestJSON)
                guard !Task.isCancelled else { return }
                content = parsed
            }
        }

        private func captureLabel(_ attempt: HistoryPromptAttempt) -> String {
            let format = attempt.format == "local" ? appCopy.text("Local") : attempt.format.uppercased()
            let state =
                switch attempt.captureState {
                case "capturing": appCopy.text("Capture in progress")
                case "completed": appCopy.text("Capture complete")
                case "partial": appCopy.text("Partial capture")
                default: appCopy.text("Not recorded")
                }
            return "\(format) · \(state)"
        }
    }

    private struct HistoryPromptItems: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let messages: [HistoryMessage]
        let requestJSON: String

        var body: some View {
            ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                DisclosureGroup(message.role.rawValue) {
                    if !message.displayContent.isEmpty { selectable(message.displayContent) }
                    if !message.attachedImages.isEmpty {
                        HistoryImageStrip(images: message.attachedImages, requestJSON: requestJSON)
                    }
                    if let id = message.toolCallID { selectable(appCopy.text("Tool Call ID: ") + id) }
                    ForEach(Array((message.toolCalls ?? []).enumerated()), id: \.offset) { _, call in
                        selectable(appCopy.format("Tool Call: %@ · %@", call.name, call.id) + "\n" + call.argumentsJSON)
                    }
                }
            }
        }
        private func selectable(_ text: String) -> some View {
            Text(verbatim: text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }
#endif
