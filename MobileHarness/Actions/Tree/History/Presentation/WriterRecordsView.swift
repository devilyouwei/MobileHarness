import Foundation
#if os(iOS)
    import SwiftUI
    import UIKit
    import UI

    @MainActor public struct WriterRecordsView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        private let controls: any WriterRecordsControlling
        private let artifacts: any WriterArtifactsControlling
        @FeatureViewState private var pages = WriterRecordPages<WriterWorkspaceItem, String>()
        private var items: [WriterWorkspaceItem] { pages.items }
        @FeatureViewState private var failure: String?
        @FeatureViewState private var loading = false
        @FeatureViewState private var activity: WriterWorkspaceActivity?
        @FeatureViewState private var activityUnavailable = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @FeatureViewState private var clearingLogs = false
        @FeatureViewState private var delegationTotal = 0
        public init(controls: any WriterRecordsControlling, artifacts: any WriterArtifactsControlling) {
            self.controls = controls
            self.artifacts = artifacts
        }
        public var body: some View {
            List {
                if let failure { Text(failure).foregroundStyle(.red) }
                Section(appCopy.text("Current status")) {
                    if let activity {
                        activityPanel(activity)
                    } else {
                        Text(appCopy.text(activityUnavailable ? "Status unavailable" : "Loading…")).foregroundStyle(
                            .secondary)
                    }
                }
                Section {
                    NavigationLink {
                        WriterDelegationsView(controls: controls, artifacts: artifacts)
                    } label: {
                        LabeledContent(appCopy.text("Assignments"), value: String(delegationTotal))
                    }.accessibilityIdentifier("writer.delegations")
                }
                Section {
                    ForEach(items) { item in
                        NavigationLink {
                            WriterWorkspaceDetail(seed: item, controls: controls, artifacts: artifacts).id(item.id)
                        } label: {
                            workspaceRow(item)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .accessibilityIdentifier("writer.workspace." + item.id)
                    }
                    if items.isEmpty && !loading && failure == nil { Text(appCopy.text("No workspaces yet")) }
                    if !pages.hasLoaded || pages.next != nil {
                        Button(loading ? appCopy.text("Loading…") : "Load More") { Task { await load(reset: false) } }
                            .disabled(loading)
                    }
                } header: {
                    HStack {
                        Text(appCopy.text("Workspace"))
                        Spacer()
                        Text(appCopy.text("Last modified")).font(.caption).padding(.trailing, 18)
                    }
                }
            }.navigationTitle(appCopy.text("My Writer")).navigationBarTitleDisplayMode(.inline).task {
                while !Task.isCancelled {
                    await load(reset: true)
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }.refreshable { await load(reset: true) }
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
                                failure = "Could not clear logs: \(error)"
                            }
                        }
                    }
                } message: {
                    Text(
                        appCopy.text(
                            "Deletes all Assistant and Writer request logs. Tasks, workspaces, messages, and other details are kept."
                        ))
                }
        }
        private func activityPanel(_ snapshot: WriterWorkspaceActivity) -> some View {
            let appearance: (label: String, icon: String, color: Color) =
                switch snapshot.phase {
                case .working: ("Working", "waveform", .green)
                case .selecting: ("Workspace entry", "magnifyingglass", .blue)
                case .waiting: ("Waiting for input", "ellipsis.bubble", .orange)
                case .paused: ("Paused", "pause.circle", .secondary)
                case .idle: ("Idle", "circle.dashed", .secondary)
                }
            let fallback = snapshot.phase == .selecting ? "Selecting a workspace…" : "No active workspace"
            return VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 13) {
                    Image(systemName: appearance.icon)
                        .font(.title2)
                        .symbolEffect(.variableColor.iterative, isActive: snapshot.phase == .working && !reduceMotion)
                        .foregroundStyle(appearance.color)
                        .frame(width: 44, height: 44)
                        .background(appearance.color.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(appCopy.text(appearance.label)).font(.subheadline).foregroundStyle(appearance.color)
                        Text(verbatim: snapshot.current?.title ?? appCopy.text(fallback)).font(.headline)
                    }
                }
                Divider()
                HStack {
                    Text(appCopy.text("Opened"))
                    Spacer()
                    Text(
                        snapshot.open.count == 1
                            ? appCopy.text("1 workspace") : appCopy.format("%@ workspaces", String(snapshot.open.count))
                    )
                }.font(.subheadline).foregroundStyle(.secondary)
                if !snapshot.open.isEmpty {
                    HistoryStateFlowLayout(spacing: 7) {
                        ForEach(snapshot.open) { workspace in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(
                                        snapshot.phase == .working && workspace.id == snapshot.current?.id
                                            ? Color.green : Color.blue
                                    )
                                    .frame(width: 7, height: 7)
                                Text(verbatim: workspace.title).font(.footnote)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 13))
                        }
                    }
                }
            }.padding(.vertical, 6)
        }

        private func workspaceRow(_ item: WriterWorkspaceItem) -> some View {
            let working = activity?.phase == .working && activity?.current?.id == item.id
            let opened = activity?.open.contains { $0.id == item.id } == true
            let tint: Color = working ? .green : opened ? .blue : Color(red: 0.65, green: 0.5, blue: 0.82)
            let label = appCopy.text(working ? "Working" : opened ? "Opened" : "Not open")
            return HStack(spacing: 10) {
                VStack(spacing: 4) {
                    Image(
                        systemName: activity == nil
                            ? "questionmark.circle"
                            : working ? "waveform" : opened ? "folder.fill" : "pencil.and.outline"
                    )
                    .font(.system(size: 21))
                    .symbolEffect(.variableColor.iterative, isActive: working && !reduceMotion)
                    if opened { Text(label).font(.caption2).fixedSize(horizontal: false, vertical: true) }
                }
                .foregroundStyle(tint).frame(width: 46)
                .accessibilityElement(children: .ignore).accessibilityLabel(
                    activity == nil ? appCopy.text("Status unavailable") : label)
                VStack(alignment: .leading, spacing: 6) {
                    HistoryStateFlowLayout(spacing: 6) {
                        Text(verbatim: item.title).font(.body).lineLimit(2)
                        if let outcome = activity?.outcomes[item.id] {
                            let failed = outcome == .failed
                            let color: Color = failed ? .red : .orange
                            Label(
                                appCopy.text(failed ? "Last run failed" : "Last run cancelled"),
                                systemImage: failed ? "exclamationmark.circle.fill" : "xmark.circle.fill"
                            )
                            .labelStyle(.titleAndIcon).font(.caption2).foregroundStyle(color)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        metadata(item, stacked: false)
                        metadata(item, stacked: true)
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 12)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 56 }
        }
        @ViewBuilder private func metadata(_ item: WriterWorkspaceItem, stacked: Bool) -> some View {
            if stacked {
                VStack(alignment: .leading, spacing: 4) {
                    workspaceFacts(item)
                    workspaceDate(item).frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else {
                HStack(spacing: 8) {
                    workspaceFacts(item).fixedSize()
                    Spacer(minLength: 0)
                    workspaceDate(item)
                }
            }
        }
        private func workspaceFacts(_ item: WriterWorkspaceItem) -> some View {
            HStack(spacing: 5) {
                Text(item.id)
                Text("·")
                Text(appCopy.format("%@ messages", String(item.requestCount)))
            }
        }
        private func workspaceDate(_ item: WriterWorkspaceItem) -> some View {
            Text(HistoryListPresentation.date(item.updatedAt))
                .fixedSize()
                .accessibilityLabel(appCopy.format("Last modified %@", item.updatedAt.formatted()))
        }
        private func load(reset: Bool) async {
            guard !loading else { return }
            loading = true
            defer { loading = false }
            do {
                let snapshot = try await controls.workspaceActivity()
                try Task.checkCancellation()
                activity = snapshot
                activityUnavailable = false
            } catch is CancellationError { return } catch {
                activity = nil
                activityUnavailable = true
            }
            do {
                let total = try await controls.delegationCount()
                var refreshed = reset ? WriterRecordPages<WriterWorkspaceItem, String>() : pages
                let pageCount = reset ? max(1, (items.count + 19) / 20) : 1
                for _ in 0..<pageCount {
                    try Task.checkCancellation()
                    let page = try await controls.workspaces(before: refreshed.next)
                    try refreshed.apply(page.items, next: page.nextID, reset: false)
                    if refreshed.next == nil { break }
                }
                delegationTotal = total
                pages = refreshed
                failure = nil
            } catch is CancellationError {} catch { failure = "Could not load: \(error)" }
        }
    }
    @MainActor private struct WriterRecordPagingFooter<Item: Identifiable & Sendable>: View {
        let cursor: UInt64
        @Binding var pages: WriterRecordPages<Item, UInt64>
        @Binding var reading: Bool
        let read: @MainActor (UInt64) async throws -> (items: [Item], next: UInt64?)
        var body: some View {
            HistoryPagingFooter(cursor: cursor, state: pages.paging, enabled: !reading || pages.paging.isLoading) {
                retry in await load(before: cursor, retry: retry)
            }
        }
        private func load(before cursor: UInt64, retry: Bool) async {
            guard !reading, pages.next == cursor, !Task.isCancelled,
                let ticket = pages.paging.begin(after: cursor, retry: retry)
            else { return }
            reading = true
            defer { reading = false }
            do {
                let page = try await read(cursor)
                try pages.apply(page.items, next: page.next, reset: false)
                pages.paging.finish(ticket)
            } catch is CancellationError {
                pages.paging.cancel(ticket)
            } catch {
                pages.paging.finish(ticket, error: "Could not load: \(error)")
            }
        }
    }
    @MainActor private struct WriterDelegationsView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let controls: any WriterRecordsControlling
        let artifacts: any WriterArtifactsControlling
        @FeatureViewState private var pages = WriterRecordPages<WriterDelegationItem, UInt64>()
        @FeatureViewState private var reading = false
        @FeatureViewState private var failure: String?
        var body: some View {
            List {
                if let failure { Text(failure).foregroundStyle(.red) }
                ForEach(pages.items) { item in
                    NavigationLink {
                        WriterDelegationDetail(seed: item, controls: controls, artifacts: artifacts)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.goal).lineLimit(2)
                            Text(item.sourceAgent + " · " + item.date.formatted() + " · " + item.state).font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }.accessibilityIdentifier("writer.delegation." + item.id)
                }
                if let cursor = pages.next {
                    WriterRecordPagingFooter(cursor: cursor, pages: $pages, reading: $reading) { before in
                        let page = try await controls.delegations(before: before)
                        return (page.items, page.next)
                    }
                }
            }.navigationTitle(appCopy.text("Assignments")).task { if !pages.hasLoaded { await load() } }.refreshable {
                await load()
            }
        }
        private func load() async {
            guard !reading else { return }
            reading = true
            defer { reading = false }
            do {
                let page = try await controls.delegations(before: nil)
                try pages.apply(page.items, next: page.next, reset: true)
                failure = nil
            } catch is CancellationError {} catch { failure = String(describing: error) }
        }
    }
    @MainActor private struct WriterDelegationDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let seed: WriterDelegationItem
        let controls: any WriterRecordsControlling
        let artifacts: any WriterArtifactsControlling
        @FeatureViewState private var current: WriterDelegationItem?
        @FeatureViewState private var pages = WriterRecordPages<WriterRequestItem, UInt64>()
        @FeatureViewState private var reading = false
        @FeatureViewState private var failure: String?
        private var item: WriterDelegationItem { current ?? seed }
        var body: some View {
            List {
                Section(appCopy.text("Assignment")) {
                    LabeledContent(appCopy.text("Source Agent"), value: item.sourceAgent)
                    if let source = item.sourceContext {
                        LabeledContent(appCopy.text("Source conversation"), value: source)
                    }
                    LabeledContent(appCopy.text("Received at"), value: item.date.formatted())
                    LabeledContent(appCopy.text("Status"), value: appCopy.text(item.stateTitle))
                    Text(item.goal)
                }
                if let waiting = item.waiting { Section(appCopy.text("Waiting for input")) { Text(verbatim: waiting) } }
                Section(appCopy.text("Original input")) { Text(verbatim: item.input).textSelection(.enabled) }
                if let result = item.result {
                    Section(appCopy.text("Result")) { Text(verbatim: result).textSelection(.enabled) }
                }
                if let error = item.failure {
                    Section(appCopy.text("Failed")) { Text(verbatim: error).foregroundStyle(.red) }
                }
                if !item.workspaces.isEmpty {
                    Section(appCopy.text("Workspace")) {
                        ForEach(item.workspaces) { workspace in
                            NavigationLink {
                                WriterWorkspaceDetail(seed: workspace, controls: controls, artifacts: artifacts)
                            } label: {
                                Text(workspace.title + (workspace.isDeleted ? appCopy.text(" (deleted)") : ""))
                            }
                        }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                Section(appCopy.text("Workspace entry")) {
                    ForEach(pages.items) { row in
                        NavigationLink {
                            WriterRequestDetail(requestID: row.id, controls: controls)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(row.displayTitle)
                                Text(row.date.formatted()).font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("writer.preflight.request." + row.id)
                    }
                    if let next = pages.next {
                        Button(appCopy.text("Load more")) { Task { await load(after: next, reset: false) } }.disabled(
                            reading)
                    }
                }
            }.navigationTitle(appCopy.text("Assignment details")).task {
                if !pages.hasLoaded { await load(after: 0, reset: true) }
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .seconds(2))
                        current = try await controls.delegation(seed.id)
                        if pages.next == nil {
                            let rows = pages.items
                            await load(after: rows.count > 20 ? rows[rows.count - 21].position : 0, reset: false)
                        }
                    } catch { return }
                }
            }.refreshable { await load(after: 0, reset: true) }
        }
        private func load(after: UInt64, reset: Bool) async {
            guard !reading else { return }
            reading = true
            defer { reading = false }
            do {
                let updated = try await controls.delegation(seed.id)
                let page = try await controls.preflight(seed.id, after: after)
                try pages.apply(page.items, next: page.nextPosition, reset: reset)
                current = updated
                failure = nil
            } catch is CancellationError {} catch { failure = String(describing: error) }
        }
    }
    @MainActor private struct WriterWorkspaceDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let seed: WriterWorkspaceItem
        let controls: any WriterRecordsControlling
        let artifacts: any WriterArtifactsControlling
        @FeatureViewState private var current: WriterWorkspaceItem?
        @FeatureViewState private var pages = WriterRecordPages<WriterRequestItem, UInt64>()
        private var items: [WriterRequestItem] { pages.items }
        @FeatureViewState private var failure: String?
        @FeatureViewState private var sharing: String?
        @FeatureViewState private var showsShare = false
        @FeatureViewState private var sharingBusy = false
        @FeatureViewState private var reading = false
        var body: some View {
            List {
                Section {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "pencil.and.outline").foregroundStyle(.purple)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 5) {
                            Text((current ?? seed).id).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(verbatim: (current ?? seed).title).font(.body).foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("writer.workspace.title")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let date = (current ?? seed).startedAt {
                        LabeledContent(
                            appCopy.text("Started at"), value: date.formatted(date: .abbreviated, time: .standard)
                        )
                        .accessibilityIdentifier("writer.workspace.started")
                    }
                    LabeledContent(
                        appCopy.text("Updated at"),
                        value: (current ?? seed).updatedAt.formatted(date: .abbreviated, time: .standard)
                    )
                    .accessibilityIdentifier("writer.workspace.updated")
                    LabeledContent(appCopy.text("Message count"), value: String((current ?? seed).requestCount))
                    if (current ?? seed).isDeleted {
                        LabeledContent(appCopy.text("Status"), value: appCopy.text("Workspace deleted"))
                    }
                    if !(current ?? seed).isDeleted {
                        let project = seed.workspaceID
                        NavigationLink {
                            WriterArtifactDetail(
                                item: .init(id: project, title: seed.title, state: "draft", entry: "index.html"),
                                controls: artifacts)
                        } label: {
                            Label(appCopy.text("Browse files"), systemImage: "folder")
                        }.accessibilityIdentifier("writer.workspace.files")
                    } else {
                        Label(appCopy.text("No project directory yet"), systemImage: "folder").foregroundStyle(
                            .secondary)
                    }

                }
                if let failure { Text(failure).foregroundStyle(.red) }
                ForEach(WriterRequestGroup.consecutive(items)) { group in
                    Section {
                        ForEach(group.items) { item in
                            NavigationLink {
                                WriterRequestDetail(requestID: item.id, controls: controls)
                            } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    Text(String(item.number)).font(
                                        .system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit()
                                    )
                                    .frame(minWidth: 34, minHeight: 36).padding(.horizontal, 3)
                                    .foregroundStyle(numberTint(item))
                                    .background(numberTint(item).opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                                    .accessibilityLabel("Round \(item.number)")
                                    VStack(alignment: .leading, spacing: 7) {
                                        Text(verbatim: item.displayTitle).font(.body).foregroundStyle(.primary)
                                            .lineLimit(2).truncationMode(.tail)
                                        HStack(spacing: 8) {
                                            Text(item.date, format: .dateTime.month().day().hour().minute().second())
                                                .foregroundStyle(.secondary).lineLimit(1)
                                            Spacer(minLength: 0)
                                            Text(appCopy.text(item.statusTitle)).padding(.horizontal, 6).padding(
                                                .vertical, 2
                                            )
                                            .foregroundStyle(stateTint(item.state))
                                            .background(stateTint(item.state).opacity(0.12), in: Capsule()).fixedSize()
                                        }.font(.caption2)
                                    }
                                }.padding(.vertical, 3)
                            }.accessibilityIdentifier("writer.request." + item.id)
                        }
                    } header: {
                        Text(verbatim: group.title ?? appCopy.text("Workspace messages")).lineLimit(2)
                            .textCase(nil)
                            .accessibilityIdentifier("writer.workspace.delegation." + group.id)
                    }
                }
                Section {
                    if let cursor = pages.next {
                        WriterRecordPagingFooter(cursor: cursor, pages: $pages, reading: $reading) { before in
                            let page = try await controls.requests(workspaceID: seed.id, before: before)
                            return (page.items, page.nextPosition)
                        }
                    }
                }
            }.navigationTitle(appCopy.text("Workspace"))
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(appCopy.text("Export"), systemImage: "square.and.arrow.up") { showsShare = true }
                            .labelStyle(.iconOnly)
                            .disabled(sharingBusy)
                            .accessibilityLabel(appCopy.text("Export workspace records"))
                            .accessibilityIdentifier("writer.workspace.export")
                    }
                }
                .task {
                    if !pages.hasLoaded { await load() }
                    while !Task.isCancelled {
                        do {
                            try await Task.sleep(for: .seconds(2))
                            await refreshVisible()
                        } catch is CancellationError { return } catch {
                            failure = "Could not update records: \(error)"
                            return
                        }
                    }
                }.refreshable { await load() }
                .sheet(isPresented: $showsShare) {
                    Group {
                        if let sharing {
                            WriterTextShare(text: sharing)
                        } else {
                            ProgressView(appCopy.text("Exporting…"))
                        }
                    }
                    .task {
                        guard !sharingBusy else { return }
                        sharingBusy = true
                        defer { sharingBusy = false }
                        do { sharing = try await controls.shareWorkspace(seed.id) } catch is CancellationError {
                        } catch {
                            failure = "Export failed: \(error)"
                            showsShare = false
                        }
                    }
                }
        }
        private func stateTint(_ state: String) -> Color {
            switch state {
            case "failed": .red
            case "cancelled": .secondary
            case "interrupted": .orange
            case "completed": .green
            default: .blue
            }
        }
        private func numberTint(_ item: WriterRequestItem) -> Color {
            item.state == "failed" ? .red : .gray
        }
        private func refreshVisible() async {
            guard !reading else { return }
            guard !items.isEmpty else {
                await load()
                return
            }
            reading = true
            defer { reading = false }
            // Read a contiguous ascending batch after the anchor, leaving room for new messages.
            let count = min(10, items.count)
            let after = items.count > count ? items[count].position : 0
            do {
                let updated = try await controls.workspace(seed.id)
                let page = try await controls.requests(workspaceID: seed.id, after: after)
                try pages.replaceHead(Array(page.items.reversed()), replacing: count)
                current = updated
                failure = nil
            } catch is CancellationError {} catch { failure = "Could not update records: \(error)" }
        }
        private func load() async {
            guard !reading else { return }
            reading = true
            defer { reading = false }
            do {
                let updated = try await controls.workspace(seed.id)
                let page = try await controls.requests(workspaceID: seed.id, before: nil)
                try pages.apply(page.items, next: page.nextPosition, reset: true)
                current = updated
                failure = nil
            } catch is CancellationError {} catch { failure = "Could not load: \(error)" }
        }
    }
    @MainActor private struct WriterRequestDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let requestID: String
        let controls: any WriterRecordsControlling
        @FeatureViewState private var detail: WriterRequestDetails?
        @FeatureViewState private var failure: String?
        @FeatureViewState private var confirmsClearing = false
        @FeatureViewState private var reading = false
        @FeatureViewState private var clearing = false

        var body: some View {
            List {
                if let failure { Text(failure).foregroundStyle(.red) }
                if let detail {
                    WriterRequestSections(
                        detail: detail, controls: controls, canClearLogs: !reading
                    ) {
                        confirmsClearing = true
                    }.disabled(clearing)
                } else if failure == nil {
                    ProgressView()
                }
            }
            .navigationTitle(appCopy.text("Request details"))
            .task { await load() }
            .refreshable { await load() }
            .confirmationDialog(
                appCopy.text("Clear this request log?"), isPresented: $confirmsClearing, titleVisibility: .visible
            ) {
                Button(appCopy.text("Clear log"), role: .destructive) { Task { await clearLogs() } }
            }
        }

        private func load() async {
            guard !reading, !clearing else { return }
            reading = true
            defer { reading = false }
            do {
                let result = try await controls.requestDetail(requestID)
                try Task.checkCancellation()
                detail = result
                failure = nil
            } catch is CancellationError {} catch {
                failure = "Could not load: \(error)"
            }
        }

        private func clearLogs() async {
            guard !reading, !clearing, detail?.request?.logsCleared == false else { return }
            clearing = true
            defer { clearing = false }
            do {
                try await controls.clearRequestLogs(requestID: requestID)
                detail?.clearLogs()
                failure = nil
            } catch {
                failure = "Could not clear logs: \(error)"
            }
        }
    }

    @MainActor private struct WriterRequestSections: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let detail: WriterRequestDetails
        let controls: any WriterRecordsControlling
        let canClearLogs: Bool
        let clearLogs: () -> Void

        var body: some View {
            overview
            Section(appCopy.text("Input for this round")) {
                let inputs = detail.request.map(WriterRecordPresentation.requestInputs) ?? []
                if inputs.isEmpty {
                    inputRow(detail.fallbackInput, title: appCopy.text("Input"))
                } else {
                    ForEach(Array(inputs.enumerated()), id: \.offset) { _, message in
                        inputRow(
                            message.content,
                            title: message.role == .tool ? appCopy.text("Tool feedback") : appCopy.text("User input"),
                            message: message)
                    }
                }
                if let request = detail.request { tools(request) }
            }
            if let request = detail.request, !request.toolCalls.isEmpty {
                Section(appCopy.text("Tool calls for this round")) {
                    ForEach(request.toolCalls) { call in
                        WriterRequestToolCard(call: call)
                    }
                }
            }
            output
            if let request = detail.request { logs(request) }
        }

        private var overview: some View {
            let summary = detail.summary
            return Section(appCopy.text("Round overview")) {
                Text(appCopy.format("Round %@ · %@", String(summary.number), appCopy.text(summary.title))).font(
                    .headline
                )
                .accessibilityIdentifier("writer.detail.overview")
                LabeledContent(appCopy.text("Phase"), value: summary.phase)
                if let id = summary.workspaceID {
                    WriterRecordIdentifier(label: appCopy.text("Workspace ID"), value: id)
                }
                if let path = summary.path { LabeledContent(appCopy.text("Target file"), value: path) }
                if summary.attempt > 1 { LabeledContent(appCopy.text("Attempts"), value: String(summary.attempt)) }
                if let request = detail.request {
                    LabeledContent(appCopy.text("Model"), value: WriterRequestItem.statusTitle(request.state.rawValue))
                        .accessibilityIdentifier("writer.detail.model-state")
                    if let tool = WriterRecordPresentation.toolState(request.toolCalls) {
                        LabeledContent(appCopy.text("Tool"), value: WriterRecordPresentation.toolStateTitle(tool))
                            .accessibilityIdentifier("writer.detail.tool-state")
                    }
                    LabeledContent(appCopy.text("Request time")) {
                        Text(summary.date, format: .dateTime.year().month().day().hour().minute().second())
                    }
                    WriterRecordIdentifier(label: appCopy.text("Request ID"), value: request.id)
                } else {
                    LabeledContent(appCopy.text("Recorded at")) {
                        Text(summary.date, format: .dateTime.year().month().day().hour().minute().second())
                    }
                }
            }
        }

        @ViewBuilder private func inputRow(_ content: String, title: String, message: HistoryMessage? = nil)
            -> some View
        {
            let isTool = message?.role == .tool
            DisclosureGroup {
                WriterRecordedText(content)
                if let id = message?.toolCallID {
                    WriterRecordIdentifier(label: appCopy.text("Source call ID"), value: id)
                }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(isTool && message?.toolName != nil ? "\(title) · \(message?.toolName ?? "")" : title)
                    Text(verbatim: WriterRecordPresentation.inputSummary(content, isTool: isTool))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(isTool ? 5 : 3)
                }
            }
            if let call = message?.toolCallID, let source = detail.toolSources[call] {
                NavigationLink {
                    WriterRequestDetail(requestID: source, controls: controls)
                } label: {
                    Text(appCopy.text("View source call"))
                }.accessibilityIdentifier("writer.detail.tool-source")
            }
        }

        @ViewBuilder private func tools(_ request: HistoryModelRequest) -> some View {
            switch Result(catching: { try WriterRecordPresentation.tools(request) }) {
            case .success(let entries?):
                DisclosureGroup("Available tools (\(entries.count))") {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        HistoryCatalogEntryRow(entry: entry)
                    }
                }.accessibilityIdentifier("writer.request.tools")
                    .disabled(entries.isEmpty)
            case .success(nil):
                LabeledContent(appCopy.text("Available tools"), value: appCopy.text("Unrecorded"))
            case .failure:
                LabeledContent(appCopy.text("Available tools"), value: appCopy.text("Could not read"))
            }
        }

        @ViewBuilder private var output: some View {
            let content = detail.request.flatMap { $0.response.isEmpty ? nil : $0 }
            if content != nil || detail.finalization != nil {
                Section(appCopy.text("Output for this round")) {
                    if let content {
                        let path = WriterRecordPresentation.contentPath(content)
                        DisclosureGroup {
                            WriterRecordedText(content.response).accessibilityIdentifier("writer.request.source")
                        } label: {
                            Label(
                                path ?? appCopy.text("Generated text"),
                                systemImage: path == nil ? "text.alignleft" : "doc.text")
                        }.accessibilityIdentifier("writer.request.content.toggle")
                    }
                    if let finalization = detail.finalization {
                        let status =
                            finalization.state == .completed ? appCopy.text("Succeeded") : appCopy.text("Failed")
                        if let evidence = finalization.error ?? finalization.result, !evidence.isEmpty {
                            DisclosureGroup(appCopy.text("Host cleanup · ") + status) { WriterRecordedText(evidence) }
                        } else {
                            LabeledContent(appCopy.text("Host cleanup"), value: status)
                        }
                    }
                }
            }
        }

        private func logs(_ request: HistoryModelRequest) -> some View {
            Section(appCopy.text("Debug log")) {
                if request.logsCleared == true {
                    Text(appCopy.text("Log cleared")).foregroundStyle(.secondary)
                        .accessibilityIdentifier("writer.prompts.cleared")
                } else {
                    DisclosureGroup(appCopy.text("Full prompts")) {
                        HistoryPromptLog(
                            requestJSON: request.requestParametersJSON, attempts: request.requestPromptAttempts)
                    }
                    DisclosureGroup(appCopy.text("Generation metrics")) {
                        LabeledContent(
                            appCopy.text("Model name"),
                            value: request.model.flatMap { $0.isEmpty ? nil : $0 } ?? appCopy.text("Unrecorded"))
                        if let modelID = request.modelID, modelID != request.model {
                            Text(appCopy.format("Model ID: %@", modelID)).textSelection(.enabled)
                        }
                        if let providerModelID = request.providerModelID, providerModelID != request.modelID {
                            Text(appCopy.format("Provider model: %@", providerModelID)).textSelection(.enabled)
                        }
                        LabeledContent(
                            appCopy.text("Output token limit"),
                            value: request.maximumOutputTokens?.formatted() ?? appCopy.text("Unrecorded"))
                        LabeledContent(
                            "Temperature", value: request.temperature?.formatted() ?? appCopy.text("Unrecorded"))
                        Text(WriterRecordPresentation.firstToken(request)).accessibilityIdentifier(
                            "writer.request.ttft")
                        Text(WriterRecordPresentation.requestDuration(request, at: .now)).accessibilityIdentifier(
                            "writer.request.duration")
                        LabeledContent(
                            appCopy.text("Finish reason"), value: request.finishReason ?? appCopy.text("Unrecorded"))
                        if let usage = request.tokenUsage {
                            LabeledContent(
                                appCopy.text("Input / Output / Total tokens"),
                                value: [usage.input, usage.generated, usage.total].map { $0?.formatted() ?? "—" }
                                    .joined(separator: " / "))
                            if let cached = usage.cachedInput {
                                LabeledContent(appCopy.text("Cache read tokens"), value: cached.formatted())
                            }
                            if let written = usage.cacheWriteInput {
                                LabeledContent(appCopy.text("Cache write tokens"), value: written.formatted())
                            }
                        } else {
                            LabeledContent(appCopy.text("Token usage"), value: appCopy.text("Unrecorded"))
                        }
                        if let diagnostic = request.failureDiagnostic {
                            WriterFailureDetail(diagnostic: diagnostic)
                        } else if let error = request.error {
                            Text(error).foregroundStyle(.red).textSelection(.enabled)
                        }
                    }.accessibilityIdentifier("writer.detail.generation")
                    Button(appCopy.text("Clear this request log"), role: .destructive, action: clearLogs)
                        .disabled(!canClearLogs)
                        .accessibilityIdentifier("writer.detail.clear-logs")
                }
            }
        }
    }

    @MainActor private struct WriterRequestToolCard: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let call: HistoryToolCall

        var body: some View {
            let arguments =
                (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any])?
                .compactMapValues { $0 as? String } ?? [:]
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent {
                    Text(WriterRecordPresentation.toolStateTitle(call.state))
                        .foregroundStyle(call.state == .failed ? Color.red : Color.secondary)
                } label: {
                    Text(verbatim: call.name)
                        .font(.headline)
                }
                if let path = arguments["path"] ?? arguments["entry"] ?? arguments["workspaceID"] {
                    LabeledContent(appCopy.text("Goal"), value: path)
                }
                if let destination = arguments["destination"] {
                    LabeledContent(appCopy.text("Destination path"), value: destination)
                }
                DisclosureGroup(appCopy.text("Arguments")) { WriterRecordedText(call.argumentsJSON) }
                if let output = call.output {
                    DisclosureGroup(appCopy.text("Result")) { WriterRecordedText(output) }
                } else {
                    LabeledContent(
                        appCopy.text("Result"),
                        value: call.state == .received ? appCopy.text("Pending") : appCopy.text("Unrecorded"))
                }
                WriterRecordIdentifier(label: appCopy.text("Call ID"), value: call.providerID)
                if let diagnostic = call.failureDiagnostic {
                    WriterFailureDetail(diagnostic: diagnostic)
                } else if let error = call.error {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                }
            }
        }
    }

    @MainActor private struct WriterRecordIdentifier: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let label: String
        let value: String
        var body: some View {
            LabeledContent {
                HStack {
                    Text(verbatim: value).font(.system(.caption, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                    Button(appCopy.text("Copy") + label, systemImage: "document.on.document") {
                        UIPasteboard.general.string = value
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            } label: {
                Text(label)
            }
        }
    }

    private struct WriterRecordedText: View {
        let value: String
        init(_ value: String) { self.value = value }
        var body: some View {
            Text(verbatim: value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }

    @MainActor private struct WriterFailureDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let diagnostic: HistoryFailureDiagnostic
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(diagnostic.message).foregroundStyle(.red).textSelection(.enabled)
                LabeledContent(appCopy.text("Category"), value: diagnostic.category)
                LabeledContent(appCopy.text("Phase"), value: diagnostic.stage)
                LabeledContent(appCopy.text("Error code"), value: diagnostic.code)
                ForEach(diagnostic.details.keys.sorted(), id: \.self) { key in
                    LabeledContent(key, value: diagnostic.details[key] ?? "").textSelection(.enabled)
                }
                ForEach(Array(diagnostic.causes.enumerated()), id: \.offset) { index, cause in
                    DisclosureGroup("Related cause \(index + 1)") {
                        Text(cause.message).foregroundStyle(.red).textSelection(.enabled)
                        LabeledContent(appCopy.text("Category"), value: cause.category)
                        LabeledContent(appCopy.text("Phase"), value: cause.stage)
                        LabeledContent(appCopy.text("Error code"), value: cause.code)
                        ForEach(cause.details.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: cause.details[key] ?? "").textSelection(.enabled)
                        }
                    }
                }
            }.font(.caption)
        }
    }

    private struct WriterTextShare: UIViewControllerRepresentable {
        let text: String
        func makeUIViewController(context: Context) -> UIActivityViewController {
            .init(activityItems: [text], applicationActivities: nil)
        }
        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
    @MainActor private struct WriterArtifactDetail: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let item: WriterArtifactItem
        let controls: any WriterArtifactsControlling
        @FeatureViewState private var snapshot: WriterArtifactSnapshot?
        @FeatureViewState private var failure: String?
        @FeatureViewState private var busy = false
        @FeatureViewState private var operation: Task<Void, Never>?
        @FeatureViewState private var share: WriterShareFile?
        var body: some View {
            List {
                if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
                if let snapshot {
                    Section {
                        Text(
                            snapshot.item.state == "published"
                                ? appCopy.text("Published project snapshot")
                                : appCopy.text("Draft snapshot · May contain unfinished work")
                        )
                        .foregroundStyle(.secondary)
                    }
                    Section(appCopy.text("Export current snapshot")) {
                        Button(appCopy.text("Export all source files (ZIP)")) {
                            export(snapshot, path: nil, pdf: false)
                        }
                        Button(appCopy.text("Export project PDF")) {
                            export(snapshot, path: snapshot.item.entry, pdf: true)
                        }
                        if busy { ProgressView(appCopy.text("Preparing export…")) }
                    }.disabled(busy)
                    Section(appCopy.text("Files")) {
                        ForEach(snapshot.files) { file in
                            NavigationLink(file.path) {
                                WriterFileView(snapshot: snapshot, file: file, controls: controls)
                                    .navigationTitle(file.path)
                            }
                        }
                    }
                }
            }.navigationTitle(item.title)
                .task {
                    do { snapshot = try await controls.read(item.id) } catch { failure = "Could not load: \(error)" }
                }
                .sheet(
                    item: $share,
                    onDismiss: {
                        operation = Task {
                            do { try await controls.discardExport() } catch {
                                failure = "Export cleanup failed: \(error)"
                            }
                        }
                    }
                ) { WriterActivitySheet(url: $0.url) }
                .onDisappear { operation?.cancel() }
        }
        private func export(_ snapshot: WriterArtifactSnapshot, path: String?, pdf: Bool) {
            guard !busy else { return }
            busy = true
            failure = nil
            operation = Task {
                defer { busy = false }
                do {
                    let url = try await controls.export(snapshot, path: path, pdf: pdf)
                    try Task.checkCancellation()
                    share = WriterShareFile(url: url)
                } catch is CancellationError {} catch { failure = "Export failed: \(error)" }
            }
        }
    }
    @MainActor private struct WriterFileView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let snapshot: WriterArtifactSnapshot
        let file: WriterArtifactFile
        let controls: any WriterArtifactsControlling
        @FeatureViewState private var preview: WriterFilePreview?
        @FeatureViewState private var page = WebPageContainer()
        @Environment(\.scenePhase) private var scenePhase
        @FeatureViewState private var failure: String?
        @FeatureViewState private var source = false
        @FeatureViewState private var busy = false
        @FeatureViewState private var operation: Task<Void, Never>?
        @FeatureViewState private var share: WriterShareFile?
        var body: some View {
            VStack {
                Toggle(appCopy.text("View source"), isOn: $source).padding(.horizontal)
                if let failure { Text(failure).foregroundStyle(.red) }
                if !source, preview != nil {
                    WebPageView(page: page)
                } else {
                    ScrollView {
                        Text(file.content).font(.system(.body, design: .monospaced)).textSelection(.enabled).padding()
                    }
                }
            }.task {
                do {
                    let prepared = try await controls.preview(snapshot, path: file.path)
                    preview = prepared
                    page.setAvailable(scenePhase == .active)
                    _ = try await page.loadLocal(prepared.url, executesScripts: true, readAccessRoot: prepared.root)
                } catch {
                    failure = "Preview failed: \(error)"
                }
            }
            .toolbar {
                Button(appCopy.text("Export source file")) { export(pdf: false) }.disabled(busy)
                Button("PDF") { export(pdf: true) }.disabled(busy)
            }
            .sheet(
                item: $share,
                onDismiss: {
                    operation = Task {
                        do { try await controls.discardExport() } catch { failure = "Export cleanup failed: \(error)" }
                    }
                }
            ) { WriterActivitySheet(url: $0.url) }
            .onChange(of: scenePhase) { _, value in page.setAvailable(value == .active) }
            .onDisappear {
                page.close()
                operation?.cancel()
                page.close()
                Task { do { try await controls.closePreview() } catch { failure = "Preview cleanup failed: \(error)" } }
            }
        }
        private func export(pdf: Bool) {
            guard !busy else { return }
            busy = true
            failure = nil
            operation = Task {
                defer { busy = false }
                do {
                    let url = try await controls.export(snapshot, path: file.path, pdf: pdf)
                    try Task.checkCancellation()
                    share = WriterShareFile(url: url)
                } catch is CancellationError {} catch { failure = "Export failed: \(error)" }
            }
        }
    }
    private struct WriterShareFile: Identifiable {
        let id = UUID()
        let url: URL
    }
    private struct WriterActivitySheet: UIViewControllerRepresentable {
        let url: URL
        func makeUIViewController(context: Context) -> UIActivityViewController {
            UIActivityViewController(activityItems: [url], applicationActivities: nil)
        }
        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
#endif
