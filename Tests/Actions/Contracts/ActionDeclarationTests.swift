import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import StorageCore
import Testing

@testable import Actions
@testable import Agents

@Test(.actionCatalog) func actionMacroOwnsSchemasAndModuleProjection() throws {
    let declarations = CapabilityModules.declarations
    #expect(Set(declarations.map(\.path)).count == declarations.count)
    #expect(declarations.contains(CameraActions.takePhotoDeclaration))
    #expect(!declarations.contains { $0.path.domain == "Agent" })
    let function = CameraActions.takePhotoDefinition(handler: { _ in })
    #expect(function.declaration == CameraActions.takePhotoDeclaration)
    try function.validate()
    #expect(CameraActions.savePhotoDeclaration.parameters.map(\.name) == ["previewID"])
    let object = try CameraActions.savePhotoDeclaration.actionObject(alias: "save")
    #expect(object["examples"] == nil)
    #expect(object["alias"] as? String == "save")
    #expect((object["parameters"] as? [[String: Any]])?.first?["required"] as? Bool == true)
    let toolDeclarations = declarations + WriterLocalTools.declarations
    #expect(Set(toolDeclarations.map(\.path)).count == toolDeclarations.count)
    for registry in try AgentConfigurations.skillRegistries() {
        for tool in registry.tools {
            let declaration = try #require(toolDeclarations.first { $0.path.description == tool.path })
            #expect(tool.requiredParameters == Set(declaration.parameters.filter(\.required).map(\.name)))
        }
    }
}

@Test(.actionCatalog) func immutableActionCatalogRejectsMissingDuplicateAndReplacementDeclarations() throws {
    #expect(throws: (any Error).self) { try AgentConfigurations.installDeclarations([]) }
    #expect(throws: (any Error).self) {
        try AgentConfigurations.installDeclarations([
            CameraActions.takePhotoDeclaration, CameraActions.takePhotoDeclaration,
        ])
    }
    #expect(throws: (any Error).self) {
        try AgentConfigurations.installDeclarations([CameraActions.takePhotoDeclaration])
    }
    let binding = try JSONDecoder().decode(
        AgentConfigurations.Binding.self,
        from: Data(
            #"{"path":"Missing.Camera.capture","callType":"action","alias":"capture","channel":"Camera"}"#.utf8))
    #expect(throws: (any Error).self) { try AgentConfigurations.registry([binding]) }
    let invalid = ActionDeclaration(path: .init(domain: "Camera", module: "Capture", function: "broken"), doc: "")
    #expect(throws: (any Error).self) { try invalid.validate() }
}

@Test(.actionCatalog) func skillPromptHistoryAccepts64KiBAndRejectsLargerEvidence() async throws {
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

@Test(.actionCatalog) func actionChannelAliasesAgreeAcrossSkillAuthorizationAndAdmission() throws {
    let input = ActionExecutionContext(source: "assistant", sessionID: "session", inputID: "input")
    let envelope = ExecutionEnvelope(schedulingScope: .group("group"), context: input)
    let request = FunctionRequest(actionPath: .init(domain: "Shell", module: "Scheduler", function: "wait"))
    let base = ["path": "Shell.Scheduler.wait", "alias": "wait", "callType": "action"]
    let cases: [(Any?, String)] = [
        (nil, ""), (NSNull(), ""), ("", ""), ("*", ""), ("main", "main"), ("Speech", "Speech"),
    ]
    for (raw, expected) in cases {
        var document: [String: Any] = base
        document["channel"] = raw
        let binding = try JSONDecoder().decode(
            AgentConfigurations.Binding.self,
            from: JSONSerialization.data(withJSONObject: document))
        let supplied = raw as? String
        let registry = try AgentConfigurations.registry([binding])
        let call = try registry.resolveAction("wait", parameters: ["time": "1"])
        #expect(call.channel == expected)
        #expect(!registry.channels.contains("*") && !registry.channels.contains(""))
        #expect(
            registry.permits(ActionCall(actionPath: call.actionPath, channel: supplied, parameters: call.parameters)))
        #expect(try ScheduledAction(envelope: envelope, call: request, channel: supplied).channel == expected)
    }
    for invalid in [" *", "*suffix", " "] {
        #expect(throws: ActionExecutionError.self) {
            try ScheduledAction(envelope: envelope, call: request, channel: invalid)
        }
    }
}

@Test(.actionCatalog) func toolSkillChannelHasNoEffectOnBindingOrRegistry() throws {
    let json = #"{"path":"UI.Expression.express","alias":"express","callType":"tool","channel":"UnusedLane"}"#
    let decoded = try JSONDecoder().decode(AgentConfigurations.Binding.self, from: Data(json.utf8))
    let plain = AgentConfigurations.Binding(path: decoded.path, callType: "tool", alias: "express", channel: nil)
    #expect(decoded == plain)
    let registry = try AgentConfigurations.registry([decoded])
    #expect(registry.actions.isEmpty && registry.channels.isEmpty)
    #expect(try registry.resolveTool("express", arguments: ["emotion": "smile"]).toolPath == decoded.path)
}

@Test(.actionCatalog) func localToolProjectionRequiresItsDeclaredOwnerAndNativeProtocol() throws {
    let binding = AgentConfigurations.Binding(
        path: "Agent.Writer.ask", callType: "tool", alias: "ask", channel: nil)
    let registry = try AgentConfigurations.registry([binding], owner: .writer)
    #expect(registry.tools.map(\.path) == ["Agent.Writer.ask"])
    #expect(registry.tools.first?.requiredParameters == ["question"])
    #expect(throws: AgentConfigurationError.self) { try AgentConfigurations.registry([binding]) }
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.registry([binding], owner: .assistant)
    }
    let action = AgentConfigurations.Binding(
        path: binding.path, callType: "action", alias: "ask", channel: "Control")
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
    #expect(!capabilities.permits(ToolCall(id: "model", toolPath: path)))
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
    let untranslated = try #require(declarations.first { chinese[$0.path.description] == nil })
    #expect(untranslated.localized(.init(description: "x")).parameters == untranslated.parameters)
}

@Test func actionTranslationsRejectUnknownFunctionsAndParameters() throws {
    let declarations = CapabilityModules.declarations
    #expect(throws: ActionLocalizationError.self) {
        try ActionLocalization.translations(
            for: declarations.filter { $0.path.description != "UI.Island.setPresentation" })
    }
}

@Test func everySkillBoundActionHasChineseTranslation() throws {
    let declarations = CapabilityModules.declarations
    let chinese = try #require(
        try ActionLocalization.translations(
            for: declarations)["zh-Hans"])
    let skills = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
            "MobileHarness/Agents/Resources/Skills")
    let known = Set(declarations.map { $0.path.description })
    var bound: Set<String> = []
    for case let url as URL in try #require(FileManager.default.enumerator(at: skills, includingPropertiesForKeys: nil))
    where url.lastPathComponent == "Skill.json" {
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let actions = try #require(object["useActions"] as? [[String: Any]])
        bound.formUnion(actions.compactMap { $0["path"] as? String }.filter(known.contains))
    }
    #expect(!bound.isEmpty)
    #expect(bound.filter { chinese[$0] == nil }.sorted().isEmpty)
}

@Test func artifactPresentationLoadsItsDomainTableForTheChosenLanguage() {
    #expect(ArtifactText.project.localized(in: .simplifiedChinese) == "作品")
    #expect(ArtifactText.preparing.localized(in: .simplifiedChinese) == "正在准备创作…")
    #expect(ArtifactText.saved.localized(in: .simplifiedChinese) == "作品已保存")
    #expect(ArtifactText.previewRestoreFailure("A%/B", language: .simplifiedChinese) == "作品预览恢复失败（A%/B）")
    #expect(
        ArtifactText.previewRestoreFailure("A%/B", language: .english) == "Could not restore the project preview (A%/B)"
    )
    #expect(ArtifactText.project.localized(in: .english) == "Project")
}
