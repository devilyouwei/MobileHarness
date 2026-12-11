#if os(iOS)
    import SwiftUI
    import UI

    @MainActor
    public struct AgentBrainSettingsView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        private enum Selection: Hashable {
            case local
            case cloud(String)
            case unconfigured
        }

        @Bindable private var settings: SettingsState
        private let controls: any SettingsControlling
        private let resources: ModelResourcesState
        private let resourceControls: any ModelResourcesControlling
        private let brain: AgentBrain
        private let save: (BrainSettingsChange) async -> Bool
        @FeatureViewState private var draft: AgentBrainDraft?
        @FeatureViewState private var result: String?
        @FeatureViewState private var selectionError: String?
        @FeatureViewState private var restoreError: String?

        public init(
            brain: AgentBrain, settings: SettingsState, controls: any SettingsControlling,
            resources: ModelResourcesState, resourceControls: any ModelResourcesControlling,
            save: @escaping (BrainSettingsChange) async -> Bool
        ) {
            self.brain = brain
            self.settings = settings
            self.controls = controls
            self.resources = resources
            self.resourceControls = resourceControls
            self.save = save
        }

        public var body: some View {
            Form {
                if let draft {
                    configuration(draft)
                    if let selectionError { Text(appCopy.text(selectionError)).foregroundStyle(.red) }
                    if let result { Text(result).foregroundStyle(.secondary) }
                    if let error = settings.error { Text(appCopy.text(error)).foregroundStyle(.red) }
                } else if let restoreError {
                    Text(appCopy.text(restoreError)).foregroundStyle(.red)
                    Button(appCopy.text("Reload settings")) { Task { await restore() } }
                } else {
                    ProgressView()
                }
            }
            .disabled(settings.isSaving)
            .navigationTitle(appCopy.text(brain.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(settings.isSaving ? appCopy.text("Saving…") : appCopy.text("Save")) {
                        guard let draft else { return }
                        Task {
                            result = nil
                            guard validateLocalSelection(draft) else { return }
                            if await save(.brain(brain, draft)) { result = appCopy.text("Saved successfully") }
                        }
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("settings.\(brain.rawValue).save")
                }
            }
            .task { await restore() }
            .task {
                await resourceControls.restore()
                await resourceControls.refresh()
            }
            .onDisappear { controls.cancelDiscovery() }
        }

        private var canSave: Bool {
            guard !settings.isSaving, let draft, draft != settings.brainDraft(brain) else { return false }
            return draft.usesLocal || draft.providerID == nil
                || !draft.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        @ViewBuilder private func configuration(_ choice: AgentBrainDraft) -> some View {
            Section {
                Picker(appCopy.text("Provider"), selection: Binding(get: { selection }, set: select)) {
                    if brain != .assistant { Text(appCopy.text("Unconfigured")).tag(Selection.unconfigured) }
                    Text(appCopy.text("Local")).tag(Selection.local)
                    ForEach(settings.providers, id: \.id) { provider in
                        Text(provider.name).tag(Selection.cloud(provider.id))
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.\(brain.rawValue).provider")
                if choice.usesLocal {
                    let selected = choice.localModelID(for: brain)
                    Menu {
                        ForEach(resources.localModels(for: brain)) { model in
                            Button {
                                selectLocalModel(model.id)
                            } label: {
                                let title = localModelTitle(model)
                                if model.id == selected {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                            .disabled(!model.available && !model.needsDownload)
                        }
                    } label: {
                        LabeledContent(appCopy.text("Model")) {
                            HStack {
                                Text(
                                    resources.languageModels.first { $0.id == selected }.map(localModelTitle)
                                        ?? appCopy.format("%@ (Unavailable)", selected))
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.\(brain.rawValue).model")
                    if let benchmark = LocalModelBenchmark.recommendation(for: selected, role: brain) {
                        LabeledContent(appCopy.text("Recommendation")) {
                            HStack(spacing: 3) {
                                ForEach(0..<5) { index in
                                    let remaining = benchmark.halfStars - index * 2
                                    Image(
                                        systemName: remaining >= 2
                                            ? "star.fill"
                                            : remaining == 1 ? "star.leadinghalf.filled" : "star")
                                }
                            }
                            .foregroundStyle(.secondary)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(appCopy.format("%@ out of 5 stars", starNumber(benchmark))))
                        }
                    }
                } else if let id = choice.providerID {
                    modelPicker(id)
                }
                if brain == .writer, choice.providerID != nil {
                    let thinking = Binding(
                        get: { draft?.writerThinking ?? false },
                        set: {
                            draft?.writerThinking = $0
                            result = nil
                        })
                    Toggle(appCopy.text("Extended thinking"), isOn: thinking)
                        .accessibilityIdentifier("settings.writer.thinking")
                }
            } footer: {
                if let detail = details(choice) { Text(detail) }
                if brain == .decision, choice.usesLocal {
                    Text(
                        appCopy.text(
                            "Mac interrupt experiments only. Recommendation favors fewer false interruptions; Chinese reliability and device performance still need validation."
                        ))
                }
            }
            if brain == .decision {
                Section(appCopy.text("Latest decision")) {
                    Text(resources.decisionStatus).foregroundStyle(.secondary)
                }
            }
        }

        private func localModelTitle(_ model: LocalModelOption) -> String {
            let title = appCopy.text(model.name)
            return !model.available && !model.needsDownload
                ? appCopy.format("%@ (Unavailable)", title) : title
        }

        private func starNumber(_ benchmark: LocalModelBenchmark) -> String {
            (Double(benchmark.halfStars) / 2).formatted(
                .number.precision(.fractionLength(0...1)).locale(appCopy.locale))
        }

        private func modelPicker(_ id: String) -> some View {
            ProviderModelPicker(
                settings: settings, controls: controls, providerID: id,
                model: Binding(
                    get: { draft?.model ?? "" },
                    set: {
                        draft?.model = $0
                        result = nil
                    }),
                identifier: "settings.\(brain.rawValue).model")
        }

        private func details(_ choice: AgentBrainDraft) -> String? {
            switch brain {
            case .assistant:
                return choice.usesLocal
                    && resources.languageModels.first {
                        $0.id == choice.assistantLocalModelID
                    }?.needsDownload == true ? appCopy.text("Download this model in Agent Models first.") : nil
            case .writer:
                return choice.providerID != nil
                    ? appCopy.text("Extended thinking may take longer.") : nil
            case .decision:
                return nil
            }
        }

        private func validateLocalSelection(_ choice: AgentBrainDraft) -> Bool {
            guard choice.usesLocal else { return true }
            let id = choice.localModelID(for: brain)
            guard let model = resources.localModels(for: brain).first(where: { $0.id == id }) else {
                selectionError = "Select an available model."
                return false
            }
            guard model.available else {
                selectionError =
                    model.needsDownload
                    ? "Download this model in Agent Models first."
                    : (model.unavailableReason ?? "Unavailable")
                return false
            }
            selectionError = nil
            return true
        }

        private func selectLocalModel(_ id: String) {
            guard var choice = draft else { return }
            if brain == .decision { choice.decisionLocalModelID = id }
            if brain == .assistant { choice.assistantLocalModelID = id }
            if brain == .writer { choice.writerLocalModelID = id }
            guard validateLocalSelection(choice) else { return }
            draft = choice
            result = nil
        }

        private var selection: Selection {
            guard let draft else { return .unconfigured }
            if draft.usesLocal { return .local }
            return draft.providerID.map(Selection.cloud) ?? .unconfigured
        }
        private func select(_ selection: Selection) {
            switch selection {
            case .local:
                draft?.usesLocal = true
                setCloudProvider(nil)
                if let draft { _ = validateLocalSelection(draft) }
            case .cloud(let id):
                selectionError = nil
                draft?.usesLocal = false
                setCloudProvider(id)
            case .unconfigured:
                selectionError = nil
                draft?.usesLocal = false
                setCloudProvider(nil)
            }
            result = nil
        }
        private func setCloudProvider(_ id: String?) {
            if draft?.providerID != id {
                draft?.providerID = id
                draft?.model = ""
            }
            result = nil
            if let id { controls.loadModels(providerID: id) }
        }

        private func restore() async {
            do {
                try await controls.restore()
                try Task.checkCancellation()
                if draft == nil {
                    draft = settings.brainDraft(brain)
                    if draft?.usesLocal == true {
                        draft?.providerID = nil
                        draft?.model = ""
                    }
                }
                if draft?.usesLocal == false, let id = draft?.providerID { controls.loadModels(providerID: id) }
                restoreError = nil
            } catch {
                if !Task.isCancelled { restoreError = error.localizedDescription }
            }
        }
    }

    /// Shared discovery and selection rendering for Agent Models and Decision.
    @MainActor
    struct ProviderModelPicker: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Bindable var settings: SettingsState
        let controls: any SettingsControlling
        let providerID: String
        @Binding var model: String
        let identifier: String
        var body: some View {
            let values = settings.modelCatalogs[providerID] ?? []
            Picker(appCopy.text("Model"), selection: $model) {
                Text(appCopy.text("Select a model")).tag("")
                if !model.isEmpty && !values.contains(model) { Text(model).tag(model) }
                ForEach(values, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier(identifier)
            if settings.loadingProviderIDs.contains(providerID) {
                HStack {
                    ProgressView()
                    Text(appCopy.text("Loading models…")).foregroundStyle(.secondary)
                }
            } else if let error = settings.modelErrors[providerID] {
                Text(appCopy.text(error)).font(.caption).foregroundStyle(.red)
                Button(appCopy.text("Reload models")) { controls.loadModels(providerID: providerID) }
            }
        }
    }
#endif
