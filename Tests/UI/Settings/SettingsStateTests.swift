import Testing

@testable import UI

@Test func applicationLanguageResolvesSystemFallbackAndRestoresOverrides() {
    #expect(AppLanguagePreference(storedValue: nil).resolve(preferredLanguage: "zh-Hant-TW") == .simplifiedChinese)
    #expect(AppLanguagePreference(storedValue: "unsupported").resolve(preferredLanguage: "es-MX") == .english)
    #expect(AppLanguagePreference(storedValue: "en").resolve(preferredLanguage: "zh-CN") == .english)
    #expect(AppLanguagePreference(storedValue: "zh-Hans").resolve(preferredLanguage: "en-GB") == .simplifiedChinese)
    #expect(AppLanguage.english.speechRecognitionLocale == "en-US")
    #expect(AppLanguage.simplifiedChinese.speechRecognitionLocale == "zh-CN")
    #expect(AppLanguage.english.text("Execution Log") == "Execution Log")
    #expect(AppLanguage.simplifiedChinese.text("Execution Log") == "执行日志")
    #expect(AppLanguage.english.text("Hugging Face") == "Hugging Face")
    #expect(AppLanguage.simplifiedChinese.text("Hugging Face") == "Hugging Face")
    #expect(AppLanguage.english.text("App Language") == "App Language")
    #expect(AppLanguage.simplifiedChinese.text("App Language") == "应用语言")
    #expect(AppLanguage.simplifiedChinese.text("Missing key fixture") == "Missing key fixture")
}

@Test @MainActor func speechSampleTracksLanguageWhilePreservingEdits() {
    let state = SpeechDiagnosticState()
    state.updateLanguage(.simplifiedChinese)
    #expect(state.text == "你好，欢迎使用本地语音助手。")
    state.text = "My test phrase"
    state.updateLanguage(.english)
    #expect(state.text == "My test phrase")
}

@Test @MainActor func providerFormEditsAdvanceRevisionWithoutExecutingOperations() {
    let state = SettingsState(initial: .init(enabled: false, url: "", key: "", model: "default"))
    let revision = state.revision
    state.url = "https://example.test"
    state.key = "editable-fixture"
    #expect(state.revision == revision + 2)
    #expect(!state.isLoading && !state.isSaving)
    #expect(state.modelCatalogs.isEmpty)
}

@Test @MainActor func providerRestorePreservesMultipleProvidersAndRejectsLateResults() {
    let state = SettingsState(initial: .init(enabled: false, url: "", key: "", model: ""))
    let first = CloudSettingsDraft(enabled: false, url: "https://first.invalid", key: "first-fixture", model: "first")
    let second = CloudSettingsDraft(
        enabled: false, url: "https://second.invalid", key: "second-fixture", model: "second")
    let value = CloudSettingsDraft(
        enabled: true, url: second.url, key: second.key, model: second.model, providers: [first, second])
    #expect(state.presentRestored(value, revision: state.revision))
    #expect(state.providers == [first, second])
    #expect(state.url == second.url && state.key == second.key)
    let old = state.revision
    state.url = first.url
    #expect(!state.presentRestored(value, revision: old))
    #expect(state.url == first.url)
}

@Test func providerModalGeneratesDefaultNamesAndValidatesIndependentDraft() throws {
    let first = CloudSettingsDraft(
        enabled: false, url: "https://first.invalid", key: "existing-fixture", model: "model", name: "Provider 1")
    var editor = ProviderEditorDraft(provider: nil, existing: [first])
    #expect(editor.name == "Provider 2")
    editor.url = "https://second.invalid/v1"
    editor.key = "new-fixture"
    let result = try editor.validated(existing: [first])
    #expect(result.name == "Provider 2" && result.key == "new-fixture")
    #expect(first.key == "existing-fixture")
    editor.url = first.url
    #expect(throws: ProviderEditorError.self) { try editor.validated(existing: [first]) }
    var editing = ProviderEditorDraft(provider: first, existing: [first])
    editing.name = "自定义名称"
    #expect(try editing.validated(existing: [first]).key == first.key)
    editing.name = "   "
    #expect(throws: ProviderEditorError.self) { try editing.validated(existing: [first]) }
}

@Test func providerModalAcceptsHTTPAndHTTPSIPAddresses() throws {
    for url in ["http://192.168.1.20:11434/v1", "https://192.168.1.20:8443/v1", "http://[::1]:8080/v1"] {
        var draft = ProviderEditorDraft(provider: nil, existing: [])
        draft.url = url
        #expect(try draft.validated(existing: []).url == url)
    }
    var draft = ProviderEditorDraft(provider: nil, existing: [])
    draft.url = "ftp://192.168.1.20/v1"
    #expect(throws: ProviderEditorError.self) { try draft.validated(existing: []) }
}

@Test func blankProviderURLResolvesToOpenAIDefaultAndPreventsDuplicates() throws {
    for url in ["", "  ", "\n\t"] {
        var editor = ProviderEditorDraft(provider: nil, existing: [])
        editor.url = url
        editor.key = "fixture-key"
        let value = try editor.validated(existing: [])
        #expect(value.url == "https://api.openai.com/v1")
        #expect(value.key == "fixture-key" && value.name == "Provider 1")
        #expect(throws: ProviderEditorError.self) { try editor.validated(existing: [value]) }
        var editing = ProviderEditorDraft(provider: value, existing: [value])
        editing.url = ""
        #expect(try editing.validated(existing: [value]).url == value.url)
    }
}

@Test @MainActor func writerThinkingDraftRestoresIndependentlyOfAssistantSelection() {
    let draft = CloudSettingsDraft(enabled: true, url: "https://assistant.test", key: "fixture", model: "assistant")
    let state = SettingsState(initial: draft)
    #expect(!state.writerThinking)
    state.writerThinking = true
    #expect(state.selectedModel == "assistant")
    let revision = state.revision
    #expect(state.presentRestored(draft, revision: revision))
    #expect(!state.writerThinking && state.selectedModel == "assistant")
}

@Test @MainActor func decisionErrorToastUsesGlobalSurfaceAndLocalizedCopy() {
    let notices = HomeNoticeState()
    let key = "The selected Decision model timed out. Input queued."
    let message = AppLanguage.simplifiedChinese.text(key)
    #expect(message == "所选决策模型超时，消息已入队。")
    notices.offerToast(
        .init(id: "decision", title: "Decision", source: "assistant", message: key, userMessage: message))
    #expect(notices.visibleNotice?.text == message)
    #expect(notices.visibleNotice?.tone == .error)
    notices.notify("Saved", tone: .info)
    #expect(notices.visibleNotice?.text == "Saved" && notices.errorToast == nil)
    #expect(notices.visibleNotice?.tone == .info)
    let notificationID = notices.visibleNotice?.id
    notices.dismissToast(id: "decision")
    #expect(notices.visibleNotice?.id == notificationID)
    if let notificationID { notices.dismissToast(id: notificationID) }
    #expect(notices.visibleNotice == nil)
}

@Test @MainActor func localModelSettingsExposeOnlyProjectedRoles() {
    let resources = ModelResourcesState()
    let models: [LocalModelOption] = [
        .init(
            id: "new-chat", name: "New Chat", artifactID: "artifact", roles: [.assistant, .writer],
            nativeDecision: false, available: true),
        .init(
            id: "system", name: "System", artifactID: nil, roles: [.assistant, .decision],
            nativeDecision: false, available: false),
    ]
    #expect(resources.applySnapshot(.init(items: [], languageModels: models), generation: resources.beginRefresh()))
    #expect(resources.localModels(for: .assistant).map(\.id) == ["new-chat", "system"])
    #expect(resources.localModels(for: .writer).map(\.id) == ["new-chat"])
    #expect(resources.localModels(for: .decision).first?.available == false)
    #expect(resources.modelIDs(for: .language) == ["artifact"])
}

@Test func localModelRecommendationsUseRoleSpecificMeasurements() {
    let expected = ["vela3-fast": 6, "d3-edge": 5, "vela3.1-fast": 4, "laya-multilingual": 3]
    for (id, stars) in expected {
        #expect(LocalModelBenchmark.recommendation(for: id, role: .decision)?.halfStars == stars)
        #expect(LocalModelBenchmark.recommendation(for: id, role: .assistant) == nil)
        #expect(LocalModelBenchmark.recommendation(for: id, role: .writer) == nil)
    }
    #expect(LocalModelBenchmark.recommendation(for: "gemma4-e2b", role: .decision) == nil)
    #expect(LocalModelBenchmark.recommendation(for: "apple-system", role: .decision) == nil)
}
