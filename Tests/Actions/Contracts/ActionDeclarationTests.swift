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

@Test(.actionCatalog) func delegationToolUsesOnlyInstalledBusinessArguments() throws {
    let registry = try AgentConfigurations.registry([.init(path: "AgentTask.update", alias: "ask")], root: .tool)
    let parameters = AgentTaskActionApp.finishDeclaration.toolContext.parameters
    #expect(parameters.required == ["summary"])
    #expect(registry.tools.map(\.path) == ["AgentTask.update"])
    #expect(registry.tools.first?.requiredParameters == ["text"])
    #expect(registry.tools.first?.optionalParameters.isEmpty == true)
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.registry([.init(path: "Agent.Writer.ask", alias: "ask")], root: .tool)
    }
}

@Test(.actionCatalog) func installedCatalogIsImmutableAndOrderIndependent() throws {
    let before = try AgentConfigurations.load(named: "Writer").capabilities.tools.map(\.path)
    try AgentConfigurations.installDeclarations(
        CapabilityModules.declarations.reversed(),
        translations: ActionLocalization.translations(
            for: CapabilityModules.declarations))
    #expect(try AgentConfigurations.load(named: "Writer").capabilities.tools.map(\.path) == before)
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.installDeclarations(CapabilityModules.declarations)
    }
}

@Test func capabilityCoverageRejectsUninstalledTools() throws {
    let path = "Fixture.Local.ask"
    let capabilities = try CapabilityRegistry(internalTools: [.init(path: path, required: ["question"])])
    let catalog = ActionCatalogSnapshot(revision: UUID(), entries: [])
    #expect(throws: HarnessError.forbiddenTool) {
        try CapabilityCoverage.validate(catalog: catalog, capabilities: [capabilities])
    }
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
    var loads: [String] = []
    var unloads: [(path: String, recursive: Bool)] = []
    func load(_ path: String) throws { loads.append(path) }
    func unload(_ path: String, recursive: Bool) throws { unloads.append((path, recursive)) }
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

    #expect(Set(SystemActionApp.contextCommands.map { $0.path.description }) == ["load", "unload"])
    for request in [System.set(key: "topic", value: "相册").call, System.unset(key: "topic").call, System.wait().call] {
        #expect(throws: ActionExecutionError.invalidInvocation) {
            try SystemActionApp.apply(
                request.actionPath, arguments: request.parameters, prompt: RecordingPromptContext())
        }
    }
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

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func globalStateSharesCommittedValuesAcrossSessionsOnlyWithinOneInstallation() async throws {
    let assembly = try BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions)
    let host = ActionsContainer()
    let other = ActionsContainer()
    for container in [host, other] {
        try container.configure(assembly)
        try container.configureExecution(resources: [])
        try container.start()
    }
    let root = try host.root
    let key = System.States.GlobalState
    let prompt = try root.makePromptTree()
    let original = try await prompt.snapshot()
    let stream = try await root.observe(key)
    var iterator = stream.makeAsyncIterator()
    #expect(try await iterator.next() == [:])
    let writer = try await host.shell.register(
        owner: .init(endpoint: "writer", incarnation: "one", sessionID: "first"))
    let round = try await writer.start(roundID: "write")
    let request = System.set(key: "topic", value: "相册")
    let handle = try await round.push(original.manifest.resolve(request.call))
    guard case .value(let receipt) = try await handle.wait() else {
        Issue.record("Expected the set receipt")
        return
    }
    #expect(
        try JSONDecoder().decode([String: String].self, from: Data(receipt.utf8)) == [
            "key": "topic", "operation": "set",
        ])
    #expect(try await round.end().results().status == .succeeded)
    #expect(try await iterator.next() == ["topic": "相册"])
    try await writer.close()
    try prompt.reset()
    let reader = try root.makePromptTree()
    let peer = try await host.shell.register(
        owner: .init(endpoint: "assistant", incarnation: "two", sessionID: "second"),
        dependencies: .init(agent: reader)
    )
    let frozen = try await reader.snapshot()
    #expect(frozen.markdown.contains(#""topic":"相册""#))
    #expect(original.prompt.samples[key.path]?.facts == Data("{}".utf8))
    #expect(try await root.read(key) == ["topic": "相册"])
    #expect(try await other.root.read(key).isEmpty)
    _ = try await root.call(System.set(key: "topic", value: "next"))
    #expect(try await iterator.next() == ["topic": "next"])
    let next = try await peer.start(roundID: "remove")
    let removal = try await next.push(System.unset(key: "topic"))
    #expect(try await removal.wait() == ["key": "topic", "operation": "unset"])
    #expect(try await next.end().results().status == .succeeded)
    #expect(try await iterator.next() == [:])
    #expect(try await root.read(key).isEmpty)
    #expect(try frozen.markdown(.selection(.init())).contains(#""topic":"相册""#))
    _ = try await root.call(System.set(key: "topic", value: "live"))
    try await host.setForeground(false)
    #expect(try await iterator.next() == nil)
    try await host.setForeground(true)
    #expect(try await root.read(key) == ["topic": "live"])
    try await host.stop()
    await #expect(throws: NodeError.self) { try await root.read(key) }
    try await other.stop()
}

@Test(.actionCatalog) @MainActor func globalStateRejectsInvalidWritesWithoutPublishing() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let root = try host.root
    let key = System.States.GlobalState
    let observation = try host.observeState(paths: [key.path])
    let large = String(repeating: "a", count: 1024)
    for i in 0..<3 { _ = try await root.call(System.set(key: "k\(i)", value: large)) }
    let previous = try await root.read(key)
    let revision = observation.revision
    _ = try await root.call(System.set(key: "k0", value: large))
    _ = try await root.call(System.unset(key: "absent"))
    for (name, value) in [("", "x"), (String(repeating: "键", count: 22), "v"), ("k0", large + "z"), ("k3", large)] {
        await #expect(throws: (any Error).self) { try await root.call(System.set(key: name, value: value)) }
    }
    await #expect(throws: (any Error).self) { try await root.call(System.unset(key: "")) }
    #expect(observation.revision == revision)
    #expect(try await root.read(key) == previous)
    for i in 3..<32 { _ = try await root.call(System.set(key: "k\(i)", value: "v")) }
    let full = try await root.read(key)
    #expect(full.count == 32)
    await #expect(throws: (any Error).self) { try await root.call(System.set(key: "extra", value: "v")) }
    #expect(try await root.read(key) == full)
    _ = try await root.call(System.unset(key: "k0"))
    _ = try await root.call(System.set(key: "extra", value: "v"))
    #expect(try await root.read(key)["extra"] == "v")
    try await host.stop()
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

@Test(.actionCatalog) @MainActor
func ownerStateDoesNotRequireExecutionOrShell() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [AgentTaskActionApp()]))
    try host.start()
    #expect(throws: ActionsContainerError.self) { try host.shell }
    let owners = try host.owners
    let directory = try host.installedTree().directory
    actor Writer {}
    let owner = Writer()
    let replacementOwner = Writer()
    defer {
        _fixLifetime(owner)
        _fixLifetime(replacementOwner)
    }
    let grant = try host.registerOwner(owner)
    #expect(try host.registerOwner(owner) === grant)
    #expect(grant.typeName == String(reflecting: Writer.self))
    #expect(throws: ActionExecutionError.invalidInvocation) { try host.registerOwner(replacementOwner) }
    #expect(try await grant.read(AgentTask.States.list, in: directory).isEmpty)
    try await host.unregisterOwner(grant)
    await #expect(throws: NodeError.self) { try await grant.read(AgentTask.States.list, in: directory) }
    let replacement = try owners.register(replacementOwner)
    #expect(replacement !== grant)
    await #expect(throws: NodeError.self) { try await host.unregisterOwner(grant) }
    #expect(try await replacement.read(AgentTask.States.list, in: directory).isEmpty)
    try await host.stop()
    #expect(throws: NodeError.self) { try owners.register(replacementOwner) }
    await #expect(throws: NodeError.self) { try await replacement.read(AgentTask.States.list, in: directory) }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func ownerStateIsolatedAcrossChannelsPromptsAndRevocation() async throws {
    let assembly = try BehaviorAssembly(
        capabilityModules: [AgentTaskActionApp(), SpeechActionApp()], rootFunctions: SystemActionApp.functions)
    let host = ActionsContainer()
    let other = ActionsContainer()
    for container in [host, other] {
        try container.configure(assembly)
        try container.configureExecution(resources: [])
        try container.start()
    }
    let shell = try host.shell
    final class Assistant {}
    actor Writer {}
    let owner = Assistant()
    let writer = Writer()
    let successor = Assistant()
    defer {
        _fixLifetime(owner)
        _fixLifetime(writer)
        _fixLifetime(successor)
    }
    let grant = try host.registerOwner(owner)
    let second = try host.registerOwner(writer)
    let left = try host.root.makePromptTree(startup: [AgentTask.self, Speech.self], credential: grant)
    let right = try host.root.makePromptTree(startup: [AgentTask.self, Speech.self], credential: second)
    let anonymous = try host.root.makePromptTree(startup: [AgentTask.self, Speech.self])
    #expect(throws: NodeError.self) { try other.root.makePromptTree(credential: grant) }
    await #expect(throws: NodeError.self) {
        try await shell.register(credential: second, dependencies: .init(agent: left))
    }
    await #expect(throws: NodeError.self) { try await shell.register(dependencies: .init(agent: left)) }
    await #expect(throws: NodeError.self) {
        try await shell.register(credential: grant, dependencies: .init(agent: anonymous))
    }
    let a = try await shell.register(credential: grant, dependencies: .init(agent: left))
    let b = try await shell.register(credential: second, dependencies: .init(agent: right))
    let foreignDirectory = try other.installedTree().directory
    await #expect(throws: NodeError.self) {
        try await grant.read(AgentTask.States.list, in: foreignDirectory)
    }
    await #expect(throws: NodeError.self) { try await other.shell.register(credential: grant) }
    await #expect(throws: NodeError.self) { try await b.snapshot(left) }
    let policy = Speech.States.speaking
    let tasks = AgentTask.States.list
    let bare = try host.root.node(Speech.self)
    #expect(try await bare.read(policy).enabled)
    var shared = try await bare.observe(policy).makeAsyncIterator()
    #expect(try await shared.next()?.enabled == true)
    let observer = try b.observeState(paths: [policy.path, tasks.path])
    var changes = try await a.observe(policy).makeAsyncIterator()
    #expect(try await changes.next()?.enabled == true)
    let original = try await a.snapshot(left)
    let round = try await a.start(roundID: "private")
    try await round.push(Speech.setSpeaking(enabled: false, wakeCondition: "shared-condition")).wait()
    try await round.push(AgentTask.update(text: "secret-task")).wait()
    _ = try await round.push(System.set(key: "public", value: "common")).wait()
    #expect(try await round.end().results().status == .succeeded)
    #expect(try await changes.next()?.enabled == false)
    #expect(try await a.read(tasks).first?.requirements == ["secret-task"])
    #expect(try await b.read(tasks).isEmpty)
    #expect(try await !b.read(policy).enabled)
    #expect(try await shared.next()?.wakeCondition == "shared-condition")
    #expect(try await other.root.node(Speech.self).read(policy).enabled)
    #expect(try await b.read(System.States.GlobalState) == ["public": "common"])
    #expect(observer.revision == 1)
    let mine = try await a.snapshot(left)
    let theirs = try await b.snapshot(right)
    #expect(mine.markdown.contains("secret-task") && mine.markdown.contains("shared-condition"))
    #expect(!theirs.markdown.contains("secret-task") && theirs.markdown.contains("shared-condition"))
    #expect(!original.markdown.contains("shared-condition"))
    #expect(try await left.snapshot().markdown.contains("shared-condition"))
    #expect(try await left.snapshot().markdown.contains("secret-task"))
    #expect(try await !anonymous.snapshot().markdown.contains("secret-"))
    try await a.close()
    #expect(try await changes.next() == nil)
    let replacement = try await shell.register(credential: grant)
    #expect(try await replacement.read(policy).enabled == false)
    let subscription = try replacement.observeState(paths: [policy.path])
    try await host.unregisterOwner(grant)
    #expect(subscription.isCancelled)
    await #expect(throws: NodeError.self) { try await replacement.read(policy) }
    await #expect(throws: NodeError.self) { try await shell.register(credential: grant) }
    let fresh = try await shell.register(credential: host.registerOwner(successor))
    #expect(try await !fresh.read(policy).enabled)
    #expect(try await fresh.read(tasks).first?.requirements == ["secret-task"])
    #expect(!observer.isCancelled)
    try await host.stop()
    #expect(observer.isCancelled)
    try await other.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func ownerStateOmitsPrivateSamplesAndRejectsAnonymousReadsAndWrites() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [AgentTaskActionApp(), SpeechActionApp()]))
    try host.configureExecution(resources: [])
    try host.start()
    let shell = try host.shell
    let key = AgentTask.States.list
    let tree = try host.root.makePromptTree(startup: [AgentTask.self])
    let a = try await shell.register(dependencies: .init(agent: tree))
    let b = try await shell.register()
    let snapshot = try await a.snapshot(tree)
    // Static workflow instructions can mention the path. Anonymous reflection exposes no field or value.
    #expect(!snapshot.markdown.contains("- `AgentTask.list`"))
    #expect(snapshot.prompt.samples[key.path] == nil)
    #expect(!snapshot.manifest.states.contains { $0.path == key.path })
    #expect(!snapshot.prompt.states.contains { $0.declaration.path == key.path })
    await #expect(throws: NodeError.self) { try await a.read(key) }
    await #expect(throws: NodeError.self) { try await a.observe(key) }
    #expect(throws: NodeError.self) { try a.observeState(paths: [key.path, Speech.States.speaking.path]) }
    let observation = try a.observeState(paths: [Speech.States.speaking.path])
    let round = try await a.start(roundID: "scoped")
    let denied = try await round.push(AgentTask.update(text: "no writer"))
    await #expect(throws: NodeError.self) { try await denied.wait() }
    try await round.push(Speech.setSpeaking(enabled: true, wakeCondition: nil)).wait()
    #expect(observation.revision == 0)
    try await round.push(Speech.setSpeaking(enabled: false, wakeCondition: "one")).wait()
    #expect(try await round.end().results().status == .partialFailure)
    #expect(try await !b.read(Speech.States.speaking).enabled)
    #expect(observation.revision == 1)
    try await host.stop()
}

@Test(.actionCatalog) @MainActor
func ownerStateSurvivesObjectReplacementAndSpansSessions() async throws {
    final class Client {}
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [AgentTaskActionApp()]))
    try host.configureExecution(resources: [])
    try host.start()
    let node = try host.root.node(AgentTask.self)
    var original: Client? = Client()
    let grant = try host.registerOwner(try #require(original))
    let first = try await host.shell.register(
        owner: .init(endpoint: "a", incarnation: "one", sessionID: "first"), credential: grant)
    let second = try await host.shell.register(
        owner: .init(endpoint: "b", incarnation: "two", sessionID: "second"), credential: grant)
    let key = AgentTask.States.list
    let observation = try second.observeState(paths: [key.path])
    try await node.call(AgentTask.update(text: "remember"), credential: grant)
    #expect(observation.revision == 1)
    #expect(try await first.read(key) == second.read(key))
    try await first.close()
    #expect(try await second.read(key).first?.requirements == ["remember"])
    original = nil
    await #expect(throws: NodeError.self) { try await second.read(key) }
    let successor = Client()
    defer { _fixLifetime(successor) }
    let replacement = try host.registerOwner(successor)
    #expect(replacement !== grant)
    let channel = try await host.shell.register(credential: replacement)
    #expect(observation.isCancelled)
    #expect(try await channel.read(key).first?.requirements == ["remember"])
    await #expect(throws: (any Error).self) {
        try await node.call(AgentTask.cancel(reason: "stale"), credential: grant)
    }
    #expect(try await channel.read(key).count == 1)
    try await host.stop()
}
