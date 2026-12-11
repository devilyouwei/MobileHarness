#if os(iOS)
    import UI
    import SwiftUI

    @MainActor struct SettingsWelcomeOverlay: View {
        let assembly: any SettingsPageProviding
        @Bindable var state: SettingsPages
        @Environment(\.locale) private var locale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: locale.identifier) }
        var body: some View {
            Color.clear.frame(width: 0, height: 0)
                .sheet(
                    isPresented: $state.showsWelcome,
                    onDismiss: {
                        if state.opensModelsAfterWelcome {
                            state.opensModelsAfterWelcome = false
                            assembly.navigation.show(.language)
                        }
                    }
                ) {
                    WelcomeProviderView(
                        settings: assembly.settings,
                        save: { url, key in
                            let saved = await assembly.settingsControls.saveWelcomeProvider(url: url, key: key)
                            if saved {
                                state.opensModelsAfterWelcome = true
                                state.showsWelcome = false
                            }
                            return saved
                        }, skip: { state.showsWelcome = false })
                }
                .alert(
                    appCopy.text("Could not load model settings"),
                    isPresented: Binding(
                        get: { state.welcomeRestoreError != nil },
                        set: { if !$0 { state.welcomeRestoreError = nil } }
                    )
                ) {
                    Button(appCopy.text("Retry")) { Task { await state.prepareWelcome(using: assembly) } }
                    Button(appCopy.text("Later"), role: .cancel) {}
                } message: {
                    Text(state.welcomeRestoreError ?? appCopy.text("Try again later"))
                }
        }
    }

    /// First-run provider entry; persistence remains behind the existing settings controller.
    @MainActor
    struct WelcomeProviderView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let settings: SettingsState
        let save: (String, String) async -> Bool
        let skip: () -> Void
        @FeatureViewState private var url = ""
        @FeatureViewState private var key = ""
        @FeatureViewState private var error: String?

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.largeTitle).foregroundStyle(.tint)
                                .accessibilityHidden(true)
                            Text(appCopy.text("Connect your AI service")).font(.title2.bold())
                            Text(appCopy.text("Connect an AI service to choose models for your assistants."))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 12)
                    }
                    Section {
                        HStack {
                            TextField(appCopy.text("URL (optional, defaults to OpenAI)"), text: $url)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityLabel(appCopy.text("Service URL. Leave blank to use OpenAI."))
                                .accessibilityIdentifier("welcome.provider.url")
                            pasteButton("URL", text: $url)
                        }
                        HStack {
                            SecureField(appCopy.text("API key"), text: $key)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .privacySensitive()
                                .accessibilityIdentifier("welcome.provider.key")
                            pasteButton("API key", text: $key)
                        }
                    } header: {
                        Text(appCopy.text("Cloud service"))
                    } footer: {
                        Text(
                            appCopy.text(
                                "Leave the URL blank to use OpenAI, or enter a compatible service URL. Your API key is saved securely on this device."
                            ))
                    }
                    if let error {
                        Section { Text(error).foregroundStyle(.red) }
                            .accessibilityIdentifier("welcome.provider.error")
                    }
                    Section {
                        Button {
                            Task {
                                error = nil
                                if !(await save(url, key)) {
                                    error = settings.error ?? appCopy.text("Could not save. Try again.")
                                } else {
                                    key = ""
                                }
                            }
                        } label: {
                            HStack {
                                if settings.isSaving { ProgressView() }
                                Text(
                                    settings.isSaving
                                        ? appCopy.text("Saving…") : appCopy.text("Save and choose a model")
                                )
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("welcome.provider.save")
                    }
                }
                .disabled(settings.isSaving)
                .navigationTitle("Welcome")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(appCopy.text("Set up later"), action: skip).disabled(settings.isSaving)
                            .accessibilityIdentifier("welcome.provider.skip")
                    }
                }
            }
            .interactiveDismissDisabled(settings.isSaving)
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
            .accessibilityIdentifier(title == "URL" ? "welcome.provider.pasteURL" : "welcome.provider.pasteKey")
        }
    }
#endif
