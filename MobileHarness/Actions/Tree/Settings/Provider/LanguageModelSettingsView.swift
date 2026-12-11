#if os(iOS)
    import SwiftUI
    import UI

    @MainActor
    public struct LanguageModelSettingsView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @FeatureViewState private var providerEditor: ProviderEditorDraft?
        @FeatureViewState private var deletingID: String?
        private let notices: HomeNoticeState
        @Bindable var settings: SettingsState
        let settingsControls: any SettingsControlling
        let modelResources: ModelResourcesState
        let modelResourceControls: any ModelResourcesControlling
        @Binding var providerDraft: [CloudSettingsDraft]?
        let save: (BrainSettingsChange) async -> Bool
        let navigate: (AgentBrain) -> Void
        @FeatureViewState private var restored = false

        private var providers: [CloudSettingsDraft] { providerDraft ?? settings.providers }

        public init(
            settings: SettingsState, settingsControls: any SettingsControlling,
            modelResources: ModelResourcesState, modelResourceControls: any ModelResourcesControlling,
            notices: HomeNoticeState, providerDraft: Binding<[CloudSettingsDraft]?>,
            save: @escaping (BrainSettingsChange) async -> Bool,
            navigate: @escaping (AgentBrain) -> Void
        ) {
            self.settings = settings
            self.settingsControls = settingsControls
            self.modelResources = modelResources
            self.modelResourceControls = modelResourceControls
            self.notices = notices
            self._providerDraft = providerDraft
            self.save = save
            self.navigate = navigate
        }
        public var body: some View {
            Form {
                Section(appCopy.text("Cloud Providers & Models")) {
                    ForEach(providers, id: \.id) { provider in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(provider.name).font(.body.weight(.medium)).lineLimit(1)
                            Text(provider.url).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(appCopy.text("Delete"), role: .destructive) { deletingID = provider.id }
                            Button(appCopy.text("Edit")) {
                                providerEditor = ProviderEditorDraft(provider: provider, existing: providers)
                            }.tint(.blue)
                        }
                    }
                    Button(appCopy.text("Add Provider"), systemImage: "plus.circle") {
                        providerEditor = ProviderEditorDraft(provider: nil, existing: providers)
                    }.disabled(!restored || providers.count >= 32)
                }
                Section(appCopy.text("Agent Models")) {
                    ForEach(AgentBrain.allCases) { brain in
                        Button {
                            navigate(brain)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(appCopy.text(brain.title))
                                    if restored {
                                        Text(summary(brain)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    if brain == .decision {
                                        ViewThatFits(in: .horizontal) {
                                            HStack(spacing: 6) {
                                                decisionUsageTag("Interrupt")
                                                decisionUsageTag("Awake")
                                            }
                                            VStack(alignment: .leading, spacing: 4) {
                                                decisionUsageTag("Interrupt")
                                                decisionUsageTag("Awake")
                                            }
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.\(brain.rawValue).open")
                    }
                }
                ModelResourceSections(
                    state: modelResources, controls: modelResourceControls, group: .language, includesDecision: true)
            }
            .disabled(settings.isSaving)
            .navigationTitle(appCopy.text("Agent Models"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            // Keep native back navigation mounted; the App-owned save continues across navigation.
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            let succeeded = await save(.providers(providers))
                            if succeeded { providerDraft = nil }
                            notices.notify(
                                succeeded
                                    ? appCopy.text("Saved successfully")
                                    : (settings.error ?? appCopy.text("Could not save. Try again.")),
                                tone: succeeded ? .info : .error
                            )
                        }
                    } label: {
                        Text(appCopy.text("Save"))
                            .opacity(settings.isSaving ? 0 : 1)
                            .overlay {
                                ProgressView().opacity(settings.isSaving ? 1 : 0)
                            }
                            .accessibilityLabel(settings.isSaving ? appCopy.text("Saving") : appCopy.text("Save"))
                    }
                    .disabled(!restored || settings.isSaving || providerDraft == nil)
                    .accessibilityIdentifier("settings.save")
                }
            }
            .sheet(item: $providerEditor) { draft in
                ProviderEditorView(initial: draft, existing: providers) { value in
                    var updated = providers
                    if let index = updated.firstIndex(where: { $0.id == value.id }) {
                        updated[index] = value
                    } else {
                        updated.append(value)
                    }
                    providerDraft = updated
                }
            }
            .alert(
                appCopy.text("Delete provider?"),
                isPresented: Binding(get: { deletingID != nil }, set: { if !$0 { deletingID = nil } }),
                presenting: deletingID
            ) { id in
                Button(appCopy.text("Cancel"), role: .cancel) { deletingID = nil }
                Button(appCopy.text("Delete"), role: .destructive) {
                    providerDraft = providers.filter { $0.id != id }
                    deletingID = nil
                }
            } message: { _ in
                Text(
                    appCopy.text(
                        "After saving, Assistant will use a local model. Select another model for Writer and Decision if they use this provider."
                    ))
            }
            .task {
                do {
                    try await settingsControls.restore()
                    try Task.checkCancellation()
                    restored = true
                } catch {
                    if !Task.isCancelled {
                        settings.present(.error(error.localizedDescription))
                        notices.notify(error.localizedDescription, tone: .error)
                    }
                }
            }
        }

        private func decisionUsageTag(_ title: String) -> some View {
            Text(appCopy.text(title))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
        }

        private func summary(_ brain: AgentBrain) -> String {
            let choice = settings.brainDraft(brain)
            if choice.usesLocal {
                let id = choice.localModelID(for: brain)
                let model = modelResources.languageModels.first { $0.id == id }
                return appCopy.format("Local · %@", appCopy.text(model?.name ?? id))
            }
            guard let provider = settings.providers.first(where: { $0.id == choice.providerID }) else {
                return appCopy.text("Unconfigured")
            }
            return [provider.name, choice.model].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    @MainActor
    private struct ProviderEditorView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Environment(\.dismiss) private var dismiss
        @FeatureViewState var draft: ProviderEditorDraft
        @FeatureViewState private var error: String?
        let existing: [CloudSettingsDraft]
        let confirm: (CloudSettingsDraft) -> Void
        init(
            initial: ProviderEditorDraft, existing: [CloudSettingsDraft],
            confirm: @escaping (CloudSettingsDraft) -> Void
        ) {
            _draft = State(initialValue: initial)
            self.existing = existing
            self.confirm = confirm
        }
        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        HStack {
                            TextField(appCopy.text("Name"), text: $draft.name)
                                .accessibilityIdentifier("settings.cloud.name")
                            pasteButton(appCopy.text("Name"), text: $draft.name)
                        }
                        HStack {
                            TextField(appCopy.text("URL (optional, defaults to OpenAI)"), text: $draft.url)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityLabel(appCopy.text("Service URL. Leave blank to use OpenAI."))
                                .accessibilityIdentifier("settings.cloud.url")
                            pasteButton("URL", text: $draft.url)
                        }
                        HStack {
                            SecureField(appCopy.text("API key (optional)"), text: $draft.key)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .privacySensitive()
                                .accessibilityIdentifier("settings.cloud.key")
                            pasteButton("Key", text: $draft.key)
                        }
                    } footer: {
                        Text(
                            appCopy.text(
                                "Leave the URL blank to use OpenAI. After confirming, tap Save on the previous page."
                            ))
                    }
                    if let error { Section { Text(appCopy.text(error)).foregroundStyle(.red) } }
                }
                .navigationTitle(
                    draft.originalURL == nil ? appCopy.text("Add Provider") : appCopy.text("Edit Provider")
                )
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(appCopy.text("Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(appCopy.text("Confirm")) {
                            do {
                                let value = try draft.validated(existing: existing)
                                confirm(value)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
        private func pasteButton(_ title: String, text: Binding<String>) -> some View {
            PasteButton(payloadType: String.self) { values in
                if let value = values.first {
                    text.wrappedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel(appCopy.format("Paste %@", String(describing: title)))
        }
    }

#endif
