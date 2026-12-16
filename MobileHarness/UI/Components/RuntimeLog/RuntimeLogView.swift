import Foundation

#if os(iOS)
    import SwiftUI

    /// Compact multi-channel status with a read-only execution history sheet.
    @MainActor
    public struct RuntimeLogView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Bindable private var state: RuntimeLogState
        public init(state: RuntimeLogState) {
            self.state = state
        }

        public var body: some View {
            if state.hasRecords || state.observationUnavailable {
                panel
            }
        }

        private var panel: some View {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let channels = state.summaries(at: context.date)
                VStack(alignment: .trailing, spacing: 12) {
                    if !channels.isEmpty || state.observationUnavailable {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(channels.prefix(3))) { channel in
                                HStack(spacing: 10) {
                                    Button {
                                        state.showsExecutionHistory = true
                                    } label: {
                                        HStack(alignment: .top, spacing: 8) {
                                            actionStatusIcon(channel.item.execution.phase)
                                                .frame(width: 16)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(alignment: .top, spacing: 6) {
                                                    channelLabel(channel.id)
                                                    Text(channel.item.title)
                                                        .font(.system(.caption, design: .monospaced).weight(.medium))
                                                }
                                                Text(channel.item.status + extra(channel))
                                                    .font(.caption2).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .foregroundStyle(.primary)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    if !channel.item.isActive {
                                        Button {
                                            state.dismiss(channel.item.id)
                                        } label: {
                                            Image(systemName: "xmark").font(.caption).padding(8)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Hide \(channel.item.title) status")
                                    }
                                }
                            }
                            if state.observationUnavailable {
                                Text("Execution status temporarily unavailable").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: 440)
                        .modifier(ActionPanelGlass())
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    if state.hasRecords {
                        Button {
                            state.showsExecutionHistory = true
                        } label: {
                            Image(systemName: "list.bullet.rectangle")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 48, height: 48)
                        }
                        .buttonStyle(.plain)
                        .modifier(ActionPanelGlass())
                        .accessibilityLabel(appCopy.text("Execution Log"))
                        .accessibilityIdentifier("conversation.actions.history")
                    }
                }
            }
            .sheet(isPresented: $state.showsExecutionHistory) {
                NavigationStack {
                    VStack(spacing: 0) {
                        Picker("Record type", selection: $state.selectedTab) {
                            ForEach(ExecutionLogTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).padding(.horizontal).padding(.top, 12)
                        HStack {
                            Menu {
                                Button("All Agents") { state.selectedSource = "All" }
                                ForEach(state.sources, id: \.self) { source in
                                    Button(source) { state.selectedSource = source }
                                }
                            } label: {
                                Label(
                                    state.selectedSource == "All" ? "All Agents" : state.selectedSource,
                                    systemImage: "line.3.horizontal.decrease")
                            }
                            Spacer()
                            if state.selectedTab == .action {
                                channelFilter
                                Toggle("Internal actions", isOn: $state.showsInternalActions).font(.caption).fixedSize()
                            }
                        }.padding(.horizontal).padding(.vertical, 8)
                        Picker("Status", selection: $state.selectedFilter) {
                            ForEach(ExecutionLogFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
                        List { logRows }
                            .task(id: state.selectedTab == .state && state.showsExecutionHistory) {
                                guard state.selectedTab == .state, state.showsExecutionHistory else {
                                    state.clearStateVariables()
                                    return
                                }
                                while !Task.isCancelled {
                                    await state.refreshStateVariables()
                                    try? await Task.sleep(for: .seconds(2))
                                }
                            }
                            .onDisappear { state.clearStateVariables() }
                    }
                    .navigationTitle(appCopy.text("Execution Log"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { state.showsExecutionHistory = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }

        @ViewBuilder private var logRows: some View {
            switch state.selectedTab {
            case .action:
                let active = state.visibleActions.filter(\.isActive)
                let finished = state.visibleActions.filter { !$0.isActive }
                if !active.isEmpty { Section("Running and queued") { ForEach(active) { historyRow($0) } } }
                if !finished.isEmpty { Section("Recent results") { ForEach(finished.reversed()) { historyRow($0) } } }
                if state.visibleActions.isEmpty { emptyRow("No matching actions") }
                retention(state.evictedCount)
            case .agent:
                let issues = state.runtimeIssues.filter {
                    state.matchesSource([$0.source])
                        && state.matchesStatus(active: false, success: false, failure: true)
                }
                let events = state.agentEvents.filter {
                    state.matchesSource([$0.source])
                        && state.matchesStatus(active: false, success: !$0.isFailure, failure: $0.isFailure)
                }
                if !issues.isEmpty { Section("Runtime issues") { ForEach(issues) { issueRow($0) } } }
                if !events.isEmpty {
                    Section("Agent status") {
                        ForEach(events.reversed()) { event in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(event.source).font(.body.weight(.medium))
                                Text(event.status).font(.subheadline).foregroundStyle(
                                    event.isFailure ? .orange : .secondary)
                                Text(event.time, style: .time).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if issues.isEmpty && events.isEmpty { emptyRow("No matching Agent records") }
                retention(state.issueEvictions + state.agentEventEvictions)
            case .decision:
                ForEach(state.visibleDecisions) { decision in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(
                            decision.source + " · " + appCopy.text(decision.route.rawValue)
                                + (decision.modelName.map { " · " + $0 } ?? "")
                        ).font(.body.weight(.medium))
                        Text(
                            (decision.interruptStatus != nil
                                ? appCopy.text("Interruption outcome") : appCopy.text("Adopted result")) + " · "
                                + (decision.interruptStatus.map { appCopy.text($0) } ?? decision.adoptedResult.rawValue)
                        )
                        .foregroundStyle(
                            decision.isFailure ? .orange : .primary)
                        if decision.route == .keyword {
                            Text(appCopy.text("Matched keyword") + " · " + decision.inputText).foregroundStyle(
                                .secondary)
                        } else {
                            Text(
                                appCopy.text("Model result") + " · "
                                    + (decision.booleanResult.map { $0 ? "true" : "false" } ?? decision.modelResult?
                                        .rawValue ?? appCopy.text("No valid result"))
                            ).foregroundStyle(.secondary)
                            DisclosureGroup {
                                Text(
                                    decision.requests.isEmpty
                                        ? "No model request was sent"
                                        : decision.requests.joined(separator: "\n\n")
                                )
                                .font(.subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("User input").font(.caption).foregroundStyle(.secondary)
                                    Text(decision.inputText).font(.subheadline).lineLimit(2)
                                }
                            }
                        }
                        if let reason = decision.reason {
                            Text(reason).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(decision.time, style: .time)
                                if decision.route == .keyword {
                                    Text(
                                        appCopy.text(
                                            decision.inferenceDuration == nil
                                                ? "Keyword detection time" : "Total detection time")
                                            + " " + decision.duration.formatted(.units(allowed: [.milliseconds])))
                                } else {
                                    Text(
                                        "Decision duration "
                                            + decision.duration.formatted(.units(allowed: [.milliseconds])))
                                }
                            }
                            if let inferenceDuration = decision.inferenceDuration {
                                Text(
                                    appCopy.text("Inference time") + " "
                                        + inferenceDuration.formatted(.units(allowed: [.milliseconds])))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("runtimeLog.decision." + decision.id)
                }
                if state.visibleDecisions.isEmpty { emptyRow("No matching Decision records") }
                retention(state.decisionEvictions)
            case .state:
                ForEach(state.stateVariables) { stateVariableRow($0) }
            }
        }
        private func stateVariableRow(_ variable: StateVariableItem) -> some View {
            DisclosureGroup {
                ForEach(variable.images.indices, id: \.self) { index in
                    StateImage(data: variable.images[index], failure: appCopy.text("Could not open image"))
                }
                Text(verbatim: variable.value).font(.callout.monospaced()).textSelection(.enabled)
                if let writtenAt = variable.writtenAt {
                    Text(writtenAt, format: .dateTime.month().day().hour().minute().second())
                        .font(.caption).foregroundStyle(.secondary)
                }
            } label: {
                stateVariableLabel(variable)
            }
            .accessibilityIdentifier("runtimeLog.variable." + variable.path)
        }

        private struct StateImage: View {
            let data: Data
            let failure: String
            @State private var preview: UIImage?
            @State private var failed = false

            var body: some View {
                VStack {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit()
                    } else if failed {
                        Label(failure, systemImage: "exclamationmark.triangle")
                    } else {
                        ProgressView()
                    }
                }
                .task(id: data) {
                    preview = nil
                    failed = false
                    let image = await UIImage(data: data)?.byPreparingThumbnail(
                        ofSize: CGSize(width: 1600, height: 1600))
                    guard !Task.isCancelled else { return }
                    preview = image
                    failed = image == nil
                }
            }
        }

        private func stateVariableLabel(_ variable: StateVariableItem) -> some View {
            HStack {
                Text(variable.path).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer()
                if variable.isFailure {
                    Text(appCopy.text("Failed")).font(.caption).foregroundStyle(.red)
                } else {
                    Text(appCopy.text(variable.category.rawValue)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        private func emptyRow(_ title: String) -> some View { Text(title).foregroundStyle(.secondary) }
        @ViewBuilder private func retention(_ count: UInt64) -> some View {
            if count > 0 { Text("Removed \(count) older records").font(.footnote).foregroundStyle(.secondary) }
        }
        private var channelFilter: some View {
            Menu {
                Picker("Channel", selection: $state.selectedChannel) {
                    Text("All Channels").tag(nil as String?)
                    ForEach(state.actionChannels, id: \.self) { channel in
                        Text(channel).tag(Optional(channel))
                    }
                }
            } label: {
                if let selected = state.selectedChannel {
                    channelLabel(selected)
                } else {
                    Label("Channel", systemImage: "line.3.horizontal.decrease")
                }
            }
            .accessibilityLabel("Filter by Channel")
            .accessibilityValue(state.selectedChannel ?? "All")
            .accessibilityIdentifier("runtimeLog.action.channelFilter")
        }

        private func channelLabel(_ channel: String) -> some View {
            Text(channel)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(channelColor(channel).opacity(0.22), in: RoundedRectangle(cornerRadius: 5))
        }

        private func channelColor(_ channel: String) -> Color {
            switch channel {
            case "Camera": return .cyan
            case ActionActivityItem.controlChannel: return .teal
            case "Avatar": return .indigo
            case "Expression": return .orange
            case "Listening": return .teal
            case "ListeningControl": return .mint
            case "Device": return .blue
            case "History": return .gray
            case "Island": return .purple
            case "Settings.Models": return .brown
            case "Provider": return .yellow
            case "NexArm": return .orange
            case "Speech": return .pink
            case "Vision": return .green
            case "Web": return .gray
            case "UI": return .purple
            default:
                let palette: [Color] = [.blue, .purple, .orange, .teal, .pink, .indigo, .brown, .cyan]
                let hash = channel.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
                return palette[Int(hash % UInt32(palette.count))]
            }
        }

        private func actionStatusIcon(_ phase: ActionActivityItem.Execution.Phase) -> some View {
            let appearance: (symbol: String, color: Color) =
                switch phase {
                case .queued: ("clock", .secondary)
                case .running: ("arrow.triangle.2.circlepath", .blue)
                case .cancelling: ("hourglass", .orange)
                case .succeeded: ("checkmark.circle", .green)
                case .failed: ("exclamationmark.circle", .red)
                case .cancelled: ("minus.circle", .secondary)
                }
            return Image(systemName: appearance.symbol)
                .foregroundStyle(appearance.color)
                .accessibilityHidden(true)
        }

        private func issueRow(_ issue: ExecutionIssue) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                Text(issue.title).font(.body.weight(.medium))
                Text(issue.source).font(.caption).foregroundStyle(.secondary)
                if let category = issue.category { Text("Category: " + category).font(.caption) }
                Text(issue.message).font(.subheadline).textSelection(.enabled)
                Text(issue.time, style: .time).font(.caption).foregroundStyle(.secondary)
                if let code = issue.failureCode { Text("Error code: " + code).font(.caption) }
                if let input = issue.inputID {
                    Text("Source input: " + input).font(.caption2).textSelection(.enabled)
                }
                if let context = issue.context {
                    DisclosureGroup("Related context") {
                        Text("Worker: " + context.workerID)
                        if let callID = context.callID { Text("Source call: " + callID) }
                        if let sessionID = context.sessionID { Text("Session: " + sessionID) }
                        if let roundID = context.roundID { Text("Model request / round: " + roundID) }
                    }.font(.caption).textSelection(.enabled)
                }
            }
        }

        private func extra(_ channel: ActionChannelSummary) -> String {
            var parts: [String] = []
            if channel.additionalRunning > 0 { parts.append("\(channel.additionalRunning) more running") }
            if channel.queued > 0 { parts.append("\(channel.queued) more queued") }
            return parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")
        }

        private func historyRow(_ item: ActionActivityItem) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    actionStatusIcon(item.execution.phase)
                        .frame(width: 20)
                    Text(item.title)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Text(item.execution.endedAt ?? item.execution.startedAt ?? item.execution.admittedAt, style: .time)
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    channelLabel(item.channel)
                    if !item.source.isEmpty { Text(item.source) }
                    if item.isInternal { Text("Internal") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(item.status)
                    if let start = item.execution.startedAt, let end = item.execution.endedAt {
                        Text(end.timeIntervalSince(start).formatted(.number.precision(.fractionLength(2))) + " sec")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                DisclosureGroup("Inputs and outputs") {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Input parameters").font(.caption.weight(.semibold))
                            if item.parameters.isEmpty {
                                Text("No parameters").font(.caption).foregroundStyle(.secondary)
                            } else {
                                ForEach(item.parameters.sorted { $0.key < $1.key }, id: \.key) { parameter in
                                    Text(parameter.key + " = " + (parameter.value.isEmpty ? "\"\"" : parameter.value))
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Output").font(.caption.weight(.semibold))
                            if let output = item.output {
                                Text(output.isEmpty ? "Empty string" : output)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            } else {
                                Text(item.isActive ? "Waiting for result" : "No result received")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(Array(item.issueDescriptions.enumerated()), id: \.offset) { _, description in
                                Text(description).font(.caption).textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                .font(.subheadline)
                .accessibilityIdentifier("runtimeLog.action.details." + item.id)
            }
            .padding(.vertical, 4)
        }
    }
    private struct ActionPanelGlass: ViewModifier {
        @ViewBuilder
        func body(content: Content) -> some View {
            content.glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20))
        }
    }

#endif
