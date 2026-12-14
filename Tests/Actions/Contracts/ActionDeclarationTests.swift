import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import StorageCore
import Testing

@testable import Actions
@testable import Agents

@Test(.actionCatalog) func sourceBuiltAppIndexKeepsOwnershipAndInstructions() throws {
    let apps = CapabilityModules.apps
    #expect(Set(apps.map(\.id)).count == apps.count)
    for app in apps {
        #expect(!app.summary.isEmpty)
        #expect(app.actions.allSatisfy { $0.path.domain == app.id })
    }
    let album = try #require(apps.first { $0.id == "Album" })
    #expect(album.actions.contains(AlbumActionApp.listDeclaration))
    let guide = try #require(CapabilityModules.instructions(for: "Album", language: "de"))
    #expect(guide.contains("Album.openPhoto"))
    #expect(CapabilityModules.instructions(for: "Album")?.contains("nextCursor") == true)
    #expect(CapabilityModules.instructions(for: "Album.Missing") == nil)
    #expect(AlbumActionApp.selectionState.declaration.path.description == "Album.selection")
}

@Test(.actionCatalog) func actionMacroOwnsSchemasAndModuleProjection() throws {
    let declarations = CapabilityModules.declarations
    #expect(Set(declarations.map(\.path)).count == declarations.count)
    #expect(declarations.contains(CameraActionApp.takePhotoDeclaration))
    #expect(!declarations.contains { $0.path.domain == "Agent" })
    let function = CameraActionApp.takePhotoDefinition(completing: { _ in .value("photo") })
    #expect(function.declaration == CameraActionApp.takePhotoDeclaration)
    try function.validate()
    #expect(CameraActionApp.savePhotoDeclaration.parameters.map(\.name) == ["previewID"])
    let declaration = CameraActionApp.savePhotoDeclaration
    let encoded = try JSONEncoder().encode(declaration)
    let reflected = try JSONDecoder().decode(ActionDeclaration.self, from: encoded)
    #expect(reflected == declaration)
    #expect(reflected.path.description == "Camera.savePhoto")
    #expect(reflected.parameters.first?.required == true)
    #expect(CapabilityModules.apps.flatMap(\.actions).allSatisfy { declarations.contains($0) })

}

@Test(.actionCatalog) func immutableActionCatalogRejectsMissingDuplicateAndReplacementDeclarations() throws {
    #expect(throws: (any Error).self) { try AgentConfigurations.installDeclarations([]) }
    #expect(throws: (any Error).self) {
        try AgentConfigurations.installDeclarations([
            CameraActionApp.takePhotoDeclaration, CameraActionApp.takePhotoDeclaration,
        ])
    }
    #expect(throws: (any Error).self) {
        try AgentConfigurations.installDeclarations([CameraActionApp.takePhotoDeclaration])
    }
    let binding = AgentConfigurations.Binding(path: "Missing.Camera.capture", alias: "capture")
    #expect(throws: (any Error).self) { try AgentConfigurations.registry([binding]) }
    let invalid = ActionDeclaration(path: .init(domain: "Camera", module: "", function: ""), doc: "")
    #expect(throws: (any Error).self) { try invalid.validate() }
}

@Test(.actionCatalog) func actionPromptHistoryAccepts64KiBAndRejectsLargerEvidence() async throws {
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    let prompt = String(repeating: "x", count: 65_536)
    let token = try await store.readCurrent().token
    let record = try await store.begin(
        id: id, user: "task", request: [.init(role: .system, content: prompt)], expecting: token, model: "fixture")
    #expect(record.request.first?.content == prompt)
    try await store.finish(id, state: .completed, reason: "stop")
    await #expect(throws: AssistantHistoryError.invalidRecord) {
        let token = try await store.readCurrent().token
        _ = try await store.begin(
            id: UUID().uuidString, user: "task", request: [.init(role: .system, content: prompt + "x")],
            expecting: token,
            model: "fixture")
    }
}

@Test(.actionCatalog) func scheduledCallsUseTheirOwningNodePath() throws {
    let input = ActionExecutionContext(source: "assistant", sessionID: "session", inputID: "input")
    let envelope = ExecutionEnvelope(schedulingScope: .group("group"), context: input)
    for (name, expected) in [
        ("wait", ""), ("Camera.takePhoto", "Camera"), ("Camera.startRecording", "Camera"),
        ("Camera.stopRecording", "Camera"), ("Settings.Models.list", "Settings.Models"),
    ] {
        let path = try #require(ActionIdentifier(path: name))
        let request = FunctionRequest(actionPath: path)
        #expect(try ScheduledAction(envelope: envelope, call: request).channel == expected)
    }
}

@Test func owningNodePathExcludesOnlyTheFunctionName() throws {
    for (path, expected) in [("wait", ""), ("Avatar.print", "Avatar"), ("Settings.Models.download", "Settings.Models")]
    {
        let id = try #require(ActionIdentifier(path: path))
        #expect(id.nodePath == expected)
    }
}

@Test(.actionCatalog) func localToolProjectionRequiresItsDeclaredOwnerAndNativeProtocol() throws {
    let binding = AgentConfigurations.Binding(
        path: "Agent.Writer.ask", alias: "ask")
    let registry = try AgentConfigurations.registry([binding], root: .tool, owner: .writer)
    #expect(registry.tools.map(\.path) == ["Agent.Writer.ask"])
    #expect(registry.tools.first?.requiredParameters == ["question"])
    #expect(throws: AgentConfigurationError.self) { try AgentConfigurations.registry([binding]) }
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.registry([binding], root: .tool, owner: .assistant)
    }
    let action = AgentConfigurations.Binding(
        path: binding.path, alias: "ask")
    #expect(throws: AgentConfigurationError.self) { try AgentConfigurations.registry([action], owner: .writer) }
}

@Test func injectedLocalCatalogRejectsDuplicateAndConflictingImplementations() throws {
    let external = ActionDeclaration(path: .init(domain: "Fixture", module: "External", function: "read"), doc: "Read.")
    let local = AgentLocalTool(
        owner: .init(rawValue: "fixtureRole"),
        declaration: .init(path: .init(domain: "Fixture", module: "Local", function: "ask"), doc: "Ask."))
    let catalog = try AgentFunctionCatalog(declarations: [external], localTools: [local])
    #expect(
        try catalog.declaration(path: local.declaration.path.description, callType: "tool", owner: local.owner)
            == local.declaration)
    #expect(throws: AgentConfigurationError.self) {
        try catalog.declaration(path: local.declaration.path.description, callType: "tool", owner: .assistant)
    }
    #expect(throws: AgentConfigurationError.self) {
        try AgentFunctionCatalog(declarations: [external], localTools: [local, local])
    }
    #expect(throws: AgentConfigurationError.self) {
        try AgentFunctionCatalog(declarations: [local.declaration], localTools: [local])
    }
    #expect(throws: AgentConfigurationError.self) {
        try AgentFunctionCatalog(
            declarations: [external], localTools: [.init(owner: .init(rawValue: ""), declaration: local.declaration)])
    }
}

@Test(.actionCatalog) func localCatalogInstallationIsImmutableAndOrderIndependent() throws {
    let before = try AgentConfigurations.load(named: "Writer").capabilities.tools.map(\.path)
    try AgentConfigurations.installDeclarations(
        CapabilityModules.declarations.reversed(), localTools: AgentContracts.localTools.reversed(),
        translations: ActionLocalization.translations(
            for: CapabilityModules.declarations))
    #expect(try AgentConfigurations.load(named: "Writer").capabilities.tools.map(\.path) == before)
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.installDeclarations(CapabilityModules.declarations)
    }
    let changed = AgentContracts.localTools.map { AgentLocalTool(owner: .assistant, declaration: $0.declaration) }
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.installDeclarations(CapabilityModules.declarations, localTools: changed)
    }
}

@Test func capabilityCoverageRequiresExplicitExactLocalToolPaths() throws {
    let path = "Fixture.Local.ask"
    let capabilities = try CapabilityRegistry(internalTools: [.init(path: path, required: ["question"])])
    let catalog = ActionCatalogSnapshot(revision: UUID(), entries: [])
    #expect(throws: HarnessError.forbiddenTool) {
        try CapabilityCoverage.validate(catalog: catalog, capabilities: [capabilities])
    }
    #expect(throws: HarnessError.forbiddenTool) {
        try CapabilityCoverage.validate(
            catalog: catalog, capabilities: [capabilities], locallyExecutedTools: ["Fixture.Local"])
    }
    try CapabilityCoverage.validate(catalog: catalog, capabilities: [capabilities], locallyExecutedTools: [path])
    #expect(!capabilities.permits(NodeInvocation(id: "model", fixturePath: path)))
}

@Test func actionTranslationsOverlayDeclarationsAndKeepDefaultsForMissingEntries() throws {
    let declarations = CapabilityModules.declarations
    let translations = try ActionLocalization.translations(
        for: declarations)
    let chinese = try #require(translations["zh-Hans"])
    #expect(translations.keys.sorted() == ["zh-Hans"])
    let declaration = try #require(declarations.first { $0.path.description == "UI.Island.setPresentation" })
    let translated = declaration.localized(try #require(chinese[declaration.path.description]))
    #expect(translated.doc != declaration.doc)
    #expect(translated.parameters.map(\.name) == declaration.parameters.map(\.name))
    #expect(translated.parameters.map(\.valueType) == declaration.parameters.map(\.valueType))
    let untranslated = ActionDeclaration(path: declaration.path, doc: "Fixture", parameters: declaration.parameters)
    #expect(untranslated.localized(.init(description: "x")).parameters == untranslated.parameters)
}

@Test func catalogLocalizesNestedStateFieldsWithoutSamplingTheReader() throws {
    let reader = try #require(
        [UIActionApp.windowsState].first { $0.declaration.path.description == "UI.windows" })
    let chinese = try #require(reader.translations["zh-Hans"])
    #expect(chinese.doc == "此场景的窗口，按从后到前的顺序排列。")
    guard case .array(.object(let fields)) = chinese.schema,
        let frame = fields.first(where: { $0.name == "frame" }), case .object(let geometry) = frame.type
    else {
        Issue.record("Missing window geometry schema")
        return
    }
    #expect(geometry.first { $0.name == "width" }?.type == .constrained(.number, .init(unit: "pt", minimum: 0)))
}

@Test func scopedTranslationLookupChecksItsOwnParameterSchema() throws {
    let action = AlbumActionApp.listDeclaration
    let translations = try ActionLocalization.translations(for: [action])
    #expect(translations["zh-Hans"]?.count == 1)
    let incomplete = ActionDeclaration(path: action.path, doc: action.doc, docTable: action.docTable)
    do {
        _ = try ActionLocalization.translations(for: [incomplete])
        Issue.record("Expected an unknown-parameter error")
    } catch ActionLocalizationError.unknownParameter(let function, _) {
        #expect(function == action.path.description)
    }
}

@Test func everyDocumentedActionHasChineseTranslation() throws {
    let declarations = CapabilityModules.declarations.filter { $0.docTable != nil }
    let chinese = try #require(
        try ActionLocalization.translations(
            for: declarations)["zh-Hans"])
    #expect(!declarations.isEmpty)
    let untranslated = declarations.map(\.path.description).filter { chinese[$0]?.description.isEmpty != false }
    #expect(untranslated.sorted().isEmpty)
}

@Test func artifactPresentationLoadsItsDomainTableForTheChosenLanguage() {
    #expect(ArtifactText.project.localized(in: .simplifiedChinese) == "作品")
    #expect(WebWorkspaceText.preparing.localized(in: .simplifiedChinese) == "正在准备创作…")
    #expect(ArtifactText.saved.localized(in: .simplifiedChinese) == "作品已保存")
    #expect(WebWorkspaceText.previewRestoreFailure("A%/B", language: .simplifiedChinese) == "作品预览恢复失败（A%/B）")
    #expect(
        WebWorkspaceText.previewRestoreFailure("A%/B", language: .english)
            == "Could not restore the project preview (A%/B)")
    #expect(ArtifactText.project.localized(in: .english) == "Project")
}

@Test(.actionCatalog) func uiAppPublishesReadOnlySchemasAndStableActionNames() throws {
    let paths = Set(CapabilityModules.declarations.map { $0.path.description })
    #expect(paths.contains("UI.inspect"))
    #expect(!paths.contains("UI.AppPage.operate"))
    #expect(!paths.contains("UI.inspectWindows"))

    let declarations = [
        UIActionApp.windowsState.declaration, UIActionApp.componentsState.declaration,
        UIToast.visibleState.declaration, UIActionApp.screenshotsState.declaration,
    ]
    #expect(Set(declarations.map(\.path)).count == declarations.count)
    let windows = try #require(declarations.first { $0.path.description == "UI.windows" })
    guard case .array(.object(let fields)) = windows.schema else {
        Issue.record("Expected a structured window list")
        return
    }
    #expect(fields.contains { $0.name == "frame" })
    let media = try #require(declarations.first { $0.path.description == "UI.screenshots" })
    #expect(media.schema == .array(.image))
}

/// Records the mutations that a root context command forwards to the prompt transaction.
private final class RecordingPromptContext: PromptContext, @unchecked Sendable {
    var globalValues: [String: String] = [:]
    var loads: [String] = []
    var unloads: [(path: String, recursive: Bool)] = []
    func load(_ path: String) throws { loads.append(path) }
    func unload(_ path: String, recursive: Bool) throws { unloads.append((path, recursive)) }
    func set(_ value: String, for key: String) throws { globalValues[key] = value }
    func unset(_ key: String) throws { globalValues[key] = nil }
}

@Test(.actionCatalog) func rootContextCommandsValidateArgumentsBeforeMutation() async throws {
    let root = try CapabilityModules.tree(
        for: BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions))
    #expect(
        Set(root.actions.map { $0.path.description }) == [
            "load", "unload", "set", "unset", "wait", "send",
        ])
    #expect(
        Set(root.actions.filter { $0.route == .context }.map(\.path))
            == Set(SystemActionApp.contextCommands.map(\.path)))
    #expect(ActionIdentifier(path: "wait") == SystemActions.waitDeclaration.path)
    #expect(SystemActions.nodeDefinition.path.isEmpty)
    #expect(ActionIdentifier(path: ".wait") == nil)
    #expect(ActionIdentifier(path: "") == nil)
    let directory = try ActionCapabilityDirectory(root: root)
    let markdown = try directory.markdown(.init())
    #expect(markdown.contains("- `<load path="))
    #expect(markdown.contains("- `GlobalState`"))
    #expect(!markdown.contains("`System.") && !markdown.contains("<System."))
    #expect(ActionIdentifier(path: "System..wait") == nil)

    let session = RecordingPromptContext()
    let set = SystemActions.setDeclaration.path
    let delete = SystemActions.unsetDeclaration.path
    #expect(
        try SystemActionApp.apply(set, arguments: ["key": "topic", "value": "相册"], prompt: session)
            == .value(#"{"key":"topic","operation":"set"}"#))
    #expect(throws: ActionArguments.ValidationError.missing("key")) {
        try SystemActionApp.apply(delete, arguments: ["path": "topic"], prompt: session)
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("value")) {
        try SystemActionApp.apply(
            set, arguments: ["key": "topic", "value": String(repeating: "a", count: 1025)], prompt: session)
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("key")) {
        try SystemActionApp.apply(
            set, arguments: ["key": String(repeating: "k", count: 65), "value": "a"], prompt: session)
    }
    #expect(throws: ActionExecutionError.invalidInvocation) {
        try SystemActionApp.apply(SystemActions.waitDeclaration.path, arguments: [:], prompt: session)
    }
    #expect(session.globalValues == ["topic": "相册"])
    let reader = try #require(try directory.project(.init(), globalState: session.globalValues).states.first)
    let snapshot = try await reader.read()
    #expect(try JSONDecoder().decode([String: String].self, from: snapshot.facts) == ["topic": "相册"])
    #expect(
        try await directory.snapshot(.init(), globalState: session.globalValues).markdown.contains(
            #""topic":"相册""#))
    #expect(try SystemActionApp.apply(delete, arguments: ["key": "topic"], prompt: session) != .completed)
    #expect(session.globalValues.isEmpty)
}

@Test(.actionCatalog) func appDirectoryPublishesAnnotatedSettingsAndHistoryOperations() throws {
    let paths = Set(CapabilityModules.declarations.map { $0.path.description })
    #expect(paths.contains("Settings.Bluetooth.control"))
    #expect(paths.contains("NexArm.control"))
    #expect(paths.contains("UI.snapshot"))
    #expect(paths.contains("History.list"))
    #expect(paths.contains("Settings.Bluetooth.showBluetoothHome"))
    #expect(
        paths.isDisjoint(with: [
            "Settings.Bluetooth.showBluetoothSettings", "Settings.Provider.showProviderResult",
            "Settings.Models.showResources", "Settings.Models.showResourceFailure",
            "Settings.Models.showResourceOperationFailure", "Settings.Models.showResourcePreferenceFailure",
            "History.showHistory",
        ]))
    for prefix in [
        "UI.Navigation.", "UI.AppPage.", "Settings.Presentation.",
        "System.Device.",
    ] {
        #expect(!paths.contains { $0.hasPrefix(prefix) })
    }
}

@Test(.actionCatalog) @MainActor func globalStateRendersOnlyTheValuesTheCallerSupplies() async throws {
    let root = try CapabilityModules.tree(
        for: BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions))
    let directory = try ActionCapabilityDirectory(root: root)
    #expect(try directory.project(.init()).states.map { $0.declaration.path.description } == ["GlobalState"])
    for expected in [["selected": "one"], [:]] {
        let state = try #require(
            try directory.project(.init(), globalState: expected).states.first {
                $0.declaration.path.description == "GlobalState"
            })
        let value = try await state.read()
        #expect(try JSONDecoder().decode([String: String].self, from: value.facts) == expected)
    }
    #expect(SystemActions.waitDeclaration.tagForm == .both)
}

@Test(.actionCatalog) func systemOwnsPermanentRootAndContextCommands() throws {
    let root = try CapabilityModules.tree(
        for: BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions))
    let paths = Set(root.actions.map(\.path))
    #expect(
        paths
            == Set([
                SystemActions.waitDeclaration.path, SystemActions.loadDeclaration.path,
                SystemActions.unloadDeclaration.path, SystemActions.setDeclaration.path,
                SystemActions.unsetDeclaration.path, SystemActions.sendDeclaration.path,
            ]))
    #expect(!CapabilityModules.apps.contains { ["System", "Shell"].contains($0.id) })
    #expect(root.children.isEmpty)
    #expect(root.instructions["en"]?.contains("[[load]]") == true)

    let list = AlbumActionApp.listDeclaration
    let app = try ActionCapabilityNode(
        path: "Album", summary: "Photos", actions: [list], instructions: ["en": "Select a photo"])
    let directory = try ActionCapabilityDirectory(
        root: .init(path: "", summary: "System", actions: root.actions, children: [app]))
    #expect(try directory.project(.init()).children.first?.visible == false)
    let session = RecordingPromptContext()
    let load = SystemActions.loadDeclaration.path
    #expect(
        try SystemActionApp.apply(load, arguments: ["path": "Album"], prompt: session)
            == .value(#"{"operation":"load","path":"Album"}"#))
    _ = try SystemActionApp.apply(load, arguments: ["path": ""], prompt: session)
    #expect(throws: ActionArguments.ValidationError.invalidValue("path")) {
        try SystemActionApp.apply(load, arguments: ["path": String(repeating: "a", count: 257)], prompt: session)
    }
    #expect(session.loads == ["Album", ""])
    let selected = try directory.project(.init(session.loads), language: "de")
    #expect(selected.children.first?.instructions == "Select a photo")
    #expect(selected.children.first?.actions == [list])
    #expect(throws: ActionCapabilityError.unknownNode("Album.Missing")) {
        try directory.project(.init(["Album.Missing"]))
    }
    #expect(Set(try directory.project(.init()).actions.map(\.path)) == paths)
    let required = try ActionCapabilityDirectory(
        root: .init(path: "", summary: "System", children: [app], requiredChildren: ["Album"]))
    #expect(try required.project(.init()).children.first?.visible == true)
    #expect(try required.isRequiredChild("Album") && !directory.isRequiredChild("Album"))
}

@Test(.actionCatalog) func systemUnloadForwardsItsRecursiveOption() throws {
    let unload = SystemActions.unloadDeclaration.path
    let session = RecordingPromptContext()
    for flag: String? in [nil, "false", "true"] {
        var arguments = ["path": "Notes"]
        arguments["recursive"] = flag
        #expect(try SystemActionApp.apply(unload, arguments: arguments, prompt: session) == .completed)
    }
    #expect(session.unloads.map(\.recursive) == [false, false, true])
    #expect(throws: ActionArguments.ValidationError.invalidValue("recursive")) {
        try SystemActionApp.apply(unload, arguments: ["path": "Notes", "recursive": "yes"], prompt: session)
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("path")) {
        try SystemActionApp.apply(unload, arguments: ["path": " "], prompt: session)
    }
    #expect(session.unloads.count == 3)
}

@Test(.actionCatalog) func nodeOwnedDocumentationAndOptionalGuidesAreLocalized() throws {
    #expect(ArtifactFiles.viewLinesDeclaration.docTable == "Editor.Files")
    #expect(SettingsBluetooth.controlDeclaration.docTable == "Settings.Bluetooth")
    for path in ["Device", "Diagnostics", "Settings"] {
        #expect(CapabilityModules.instructions(for: path) == nil)
        #expect(CapabilityModules.instructions(for: path, language: "zh-Hans") == nil)
    }
    let chinese = try #require(CapabilityModules.instructions(for: "Settings.Bluetooth", language: "zh-Hans"))
    #expect(chinese.contains("查找并连接设备") && chinese.contains("[[Settings.Bluetooth.readStatus]]"))
    let english = try #require(CapabilityModules.instructions(for: "Settings.Bluetooth", language: "en"))
    #expect(CapabilityModules.instructions(for: "Settings.Bluetooth", language: "fr") == english)
    let translations = try ActionLocalization.translations(for: [ArtifactFiles.viewLinesDeclaration])
    #expect(translations["zh-Hans"]?[ArtifactFiles.viewLinesDeclaration.path.description]?.description.isEmpty == false)
}

@Test(.actionCatalog) func artifactHierarchyKeepsWorkspaceAndFileOperationsSeparate() throws {
    #expect(EditorActionApp.nodeDefinition.declarations().count == 15)
    #expect(ArtifactFiles.nodeDefinition.declarations().count == 12)
    #expect(EditorActionApp.childDefinitions.map(\.path) == ["Editor.Files"])
    #expect(EditorActionApp().definitions.isEmpty)
    try assertAppHierarchy(
        parent: EditorActionApp.nodeDefinition, child: ArtifactFiles.nodeDefinition,
        actions: EditorActionApp.actions, states: [], exact: ArtifactFiles.viewLinesDeclaration.path)
}

@Test(.actionCatalog) func settingsHierarchyKeepsRootStatesAndBluetoothControlsSeparate() throws {
    #expect(
        SettingsActionApp.childDefinitions.map(\.path) == [
            "Settings.Bluetooth", "Settings.Models", "Settings.Provider",
        ])
    #expect(SettingsActionApp.actions.contains(SettingsProvider.saveSettingsDeclaration))
    #expect(SettingsActionApp.actions.contains(SettingsBluetooth.showBluetoothHomeDeclaration))
    #expect(!CapabilityModules.apps.contains { $0.id == "Bluetooth" })
    #expect(SettingsActionApp().definitions.isEmpty && SettingsActionApp().appStates.isEmpty)
    let states = [
        SettingsActionApp.settingsState.declaration,
        SettingsActionApp.speechCheckState.declaration, SettingsBluetooth.connectionState.declaration,
    ]
    try assertAppHierarchy(
        parent: SettingsActionApp.nodeDefinition, child: SettingsBluetooth.nodeDefinition,
        actions: SettingsBluetooth.nodeDefinition.declarations(), states: states,
        exact: SettingsBluetooth.connectionState.declaration.path)
}

/// The real macro metadata feeds the shared builder; inert readers keep this a reflection regression.
private func assertAppHierarchy(
    parent: ActionNodeDefinition, child: ActionNodeDefinition,
    actions: [ActionDeclaration], states declarations: [AppStateDeclaration], exact: ActionIdentifier
) throws {
    let states = declarations.map { declaration in
        ReadOnlyAppState<Void>(path: declaration.path, doc: declaration.doc, schema: declaration.schema) { _ in
            Issue.record("Directory reflection sampled live State")
            return .init(facts: Data())
        }.bound(to: ())
    }
    let app = try ActionCapabilityNode(
        path: parent.path, summary: "App", instructions: ["en": "Root workflow."],
        children: ActionCapabilityNode.modules(
            for: parent.path, actions: actions, states: states,
            localizedSummaries: [child.path: child.summaries],
            instructions: [child.path: ["en": "Child workflow."]]))
    let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "System", children: [app]))
    func prompt(_ paths: [String]) throws -> ActionTreePrompt {
        try ActionTreePrompt(view: directory.project(.init(paths)))
    }
    let initial = try prompt([]).markdown
    #expect(initial.contains("Actions: \(actions.count), States: \(states.count)."))
    let parentPrompt = try prompt([parent.path])
    let parentActions = actions.filter { $0.path.module.isEmpty }
    let parentStates = states.filter { $0.declaration.path.module.isEmpty }
    let childActions = actions.filter { !$0.path.module.isEmpty }
    let childStates = states.filter { !$0.declaration.path.module.isEmpty }
    #expect(Set(parentPrompt.manifest.actions.map(\.path)) == Set(parentActions.map(\.path)))
    #expect(Set(parentPrompt.states.map(\.declaration.path)) == Set(parentStates.map(\.declaration.path)))
    #expect(parentPrompt.markdown.contains("### " + child.path + "\n"))
    #expect(
        parentPrompt.markdown.contains(
            "Unexpanded. Actions: \(childActions.count), States: \(childStates.count)."))
    #expect(!parentPrompt.markdown.contains("Child workflow."))

    let expanded = try prompt([parent.path, child.path])
    #expect(Set(expanded.manifest.actions.map(\.path)) == Set(actions.map(\.path)))
    #expect(Set(expanded.states.map(\.declaration.path)) == Set(states.map(\.declaration.path)))
    #expect(expanded.markdown.contains("Root workflow.") && expanded.markdown.contains("Child workflow."))
    #expect(try prompt([child.path, parent.path, child.path]).markdown == expanded.markdown)

    let leaf = try prompt([exact.description])
    #expect(Set(leaf.manifest.actions.map(\.path)) == Set(actions.filter { $0.path == exact }.map(\.path)))
    #expect(
        leaf.states.map(\.declaration.path) == states.filter { $0.declaration.path == exact }.map(\.declaration.path))
}

@Test(.actionCatalog) @MainActor func contextSelectsPackagedActionAndParameterLanguage() async throws {
    let assembly = try BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions)
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))
    let action = SystemActions.loadDeclaration
    let table = try ActionLocalization.translations(for: [action])
    let translation = try #require(table["zh-Hans"]?[action.path.description])
    let parameter = try #require(translation.parameters["path"]?.description)
    #expect(!parameter.isEmpty)
    let text = try await directory.snapshot(.init(), language: "zh-Hans").markdown
    #expect(text.contains(translation.description) && text.contains(parameter))
    #expect(try directory.markdown(.init(), language: "fr").contains(action.doc))
}
