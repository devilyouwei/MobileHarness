import Actions
import AgentCore
import Foundation
import StorageCore
import Testing

@testable import Agents

@Test(.actionCatalog) func localizedPromptsPreserveTechnicalMarkersAndToolSchema() throws {
    let english = try AgentPrompts.assistantInput()
    #expect(english.contains("Take a photo."))
    try AgentPrompts.$language.withValue("zh-Hans") {
        let chinese = try AgentPrompts.assistantInput()
        #expect(chinese.contains("拍张照片。"))
        #expect(chinese.contains("User (ASR) ｜ 13:06:35"))
        #expect(try AgentPrompts.inputMarker("asr") == "User (ASR)")
        let localized = try #require(CapabilityModules.instructions(for: "Camera", language: "zh-Hans"))
        #expect(localized.contains("<Camera.takePhoto delaySeconds=\"3\"/>"))
        #expect(localized != CapabilityModules.instructions(for: "Camera", language: "en"))
    }
    #expect(try AgentPrompts.assistantInput() == english)
}

private func promptData(_ templates: [String: String]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["version": 1, "templates": templates])
}

@Test(.actionCatalog) func promptRenderingIsSinglePassAndRequiresExactVariables() throws {
    let templates = try PromptTemplates(data: promptData(["message": "Before {{value}} after {{value}}."]))
    let input = "{{other}} <wait/> & user data"
    #expect(try templates.render("message", variables: ["value": input]) == "Before \(input) after \(input).")
    #expect(throws: PromptTemplateError.invalidVariables("message")) { try templates.render("message") }
    #expect(throws: PromptTemplateError.invalidVariables("message")) {
        try templates.render("message", variables: ["value": "valid", "other": "unexpected"])
    }
    #expect(throws: PromptTemplateError.missingTemplate("unknown")) { try templates.render("unknown") }
}

@Test(.actionCatalog, arguments: ["{{value", "value}}", "{{}}", "{{nested {{value}}", "{{value + other}}"])
func promptRenderingRejectsMalformedExpressions(body: String) throws {
    #expect(throws: PromptTemplateError.invalidTemplate("message")) {
        try PromptTemplates(data: promptData(["message": body]))
    }
}

@Test(.actionCatalog) func promptDocumentsAndRenderedUTF8HaveExplicitBounds() throws {
    let templates = try PromptTemplates(data: promptData(["message": "{{value}}"]))
    #expect(
        try templates.render("message", variables: ["value": String(repeating: "x", count: 65_536)]).utf8.count
            == 65_536)
    #expect(throws: PromptTemplateError.outputTooLarge) {
        try templates.render("message", variables: ["value": String(repeating: "你", count: 21_846)])
    }
    #expect(throws: PromptTemplateError.invalidTemplate("message")) {
        try PromptTemplates(data: promptData(["message": String(repeating: "x", count: 16_385)]))
    }
    #expect(throws: PromptTemplateError.invalidDocument) { try PromptTemplates(data: Data(count: 65_537)) }
    for source in [
        #"{"version":2,"templates":{"message":"text"}}"#,
        #"{"version":true,"templates":{"message":"text"}}"#,
        #"{"version":1,"templates":{},"unexpected":true}"#,
        #"{"version":1,"templates":{}}"#,
    ] {
        #expect(throws: PromptTemplateError.invalidDocument) { try PromptTemplates(data: Data(source.utf8)) }
    }
    #expect(throws: AgentConfigurationError.resourceMissing("../secret.json")) {
        try AgentPrompts.shared.load("../secret.json")
    }
}

@Test func promptResourcesRenderMarkdownTextAndNamedJSONTemplates() throws {
    let json = try promptData(["message": "JSON {{name}}", "status": "Ready"])
    let prompts = AgentPrompts { path in
        switch path {
        case "prompt.md": Data("# Markdown {{name}}\n".utf8)
        case "prompt.txt": Data("Text {{name}}".utf8)
        case "prompt.json": json
        case "invalid.md": Data([0xff])
        default: throw AgentConfigurationError.resourceMissing(path)
        }
    }
    let variables = ["name": "{{literal}}"]
    #expect(try prompts.render("prompt.md", variables: variables) == "# Markdown {{literal}}\n")
    #expect(try prompts.render("prompt.txt", variables: variables) == "Text {{literal}}")
    #expect(try prompts.render("prompt.json", template: "message", variables: variables) == "JSON {{literal}}")
    #expect(try prompts.render("prompt.json", template: "status") == "Ready")
    #expect(throws: PromptTemplateError.invalidVariables("body")) { try prompts.render("prompt.md") }
    #expect(throws: PromptTemplateError.invalidDocument) { try prompts.load("invalid.md") }
    #expect(throws: PromptTemplateError.unsupportedFormat("prompt.html")) { try prompts.load("prompt.html") }
}

@Test func promptResourcesUnloadReloadsWithoutChangingAnExistingSnapshot() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-\(UUID().uuidString).md")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("Original {{name}}".utf8).write(to: file)
    let prompts = AgentPrompts { _ in try Data(contentsOf: file) }
    let original = try prompts.load("prompt.md")
    try Data("Updated {{name}}".utf8).write(to: file)
    let variables = ["name": "sample"]
    #expect(try prompts.render("prompt.md", variables: variables) == "Original sample")
    prompts.unload("prompt.md")
    #expect(try prompts.render("prompt.md", variables: variables) == "Updated sample")
    #expect(try original.render(variables: variables) == "Original sample")
}

@Test(.actionCatalog) func titleOnlyTemplatesRemainSeparateFromConversation() throws {
    let memory = try AgentPrompts.titleTemplates()
    let excerpt = try memory.render("title.excerpt", variables: ["user": "{{assistant}}", "assistant": "response"])
    #expect(excerpt == "User: {{assistant}}\nAssistant: response")
    #expect(try memory.render("title.user", variables: ["excerpts": excerpt]) == excerpt)
    #expect(throws: PromptTemplateError.missingTemplate("system")) { try memory.render("system") }
}

@Test(.actionCatalog) func assistantDelegationUsesPublicDescriptionsAndItsOwnTemplate() throws {
    try AgentPrompts.$language.withValue("en") {
        let configuration = try AgentConfigurations.load(named: "Assistant")
        let send = ActionRegistration(alias: "send", path: .init(domain: "", module: "", function: "send"))
        let catalog = try AssistantAgent.runtimeCapabilities(CapabilityRegistry(actions: [send]))
        let description = try AgentConfigurations.publicDescription(named: "Writer")
        let allowed = try AssistantContextState.systemPrompt(
            catalog, tasks: nil, communication: configuration.communication, displayName: "Alo", tree: "")
        let denied = try AssistantContextState.systemPrompt(
            catalog, tasks: nil, communication: .empty, displayName: nil, tree: "")
        #expect(allowed.contains("on a phone. Your name is \"Alo\". Understand"))
        #expect(!denied.contains("Your name is"))
        #expect(allowed.contains("Agent ID=writer; description=" + description))
        #expect(!denied.contains("# DELEGATABLE AGENTS"))
        #expect(!allowed.contains(try AgentConfigurations.identityInstructions(named: "Writer")))
    }
}

@Test(arguments: [
    ("index.html", "responsive mobile layouts"), ("main.css", "responsive mobile layouts"),
    ("app.js", "JavaScript must work in WebKit"), ("notes.MD", "consistent headings"),
    ("data.json", "valid JSON"), ("drawing.svg", "valid SVG with a viewBox"),
    ("notes.txt", "plain text preserving"), ("LICENSE", "plain text preserving"),
])
func writerContentResourcesPreserveFormatAndRetryRules(path: String, rule: String) throws {
    let prompt = try WriterWorkflow.contentInstructions(path)
    #expect(prompt.contains("Output ONLY the requested file content or replacement fragment"))
    #expect(prompt.contains("No explanation, outer Markdown wrapping, XML commands or tool calls"))
    #expect(prompt.contains(rule))
    #expect(!prompt.contains("Previous attempt failed"))
    let retry = try WriterWorkflow.contentInstructions(path, retry: true)
    #expect(retry.hasPrefix(prompt) && retry.contains("Previous attempt failed"))
}

@Test(.actionCatalog) func promptResourcesKeepRoleOwnershipAndLiteralUserData() throws {
    let instruction = "Use {{goal}} literally; File: misleading.txt"
    let content = try AgentPrompts.text(
        "Writer/ContentPrompts", "request",
        ["goal": "Build a chart", "path": "index.html", "instruction": instruction, "context": "{{path}}"])
    #expect(content.contains("Edit:\nFile: index.html\n" + instruction))
    #expect(content.hasSuffix("File context (data):\n{{path}}"))
    #expect(throws: (any Error).self) {
        try AgentPrompts.text("Writer/ContentPrompts", "request", ["goal": "incomplete"])
    }
    #expect(throws: (any Error).self) { try AgentPrompts.shared.load("System.bundle/OutputProtocol.md") }
    #expect(throws: (any Error).self) { try AgentPrompts.shared.load("Shared/AgentCatalog.json") }
    #expect(try AgentPrompts.assistantInput().contains("ASR"))
    #expect(try AgentPrompts.text("Writer/ContentPrompts", "instructions").contains("Output ONLY"))
    let recovery = try AgentPrompts.text("Writer/Recovery", "controlRecovery")
    #expect(recovery.contains("Keep valid earlier results"))
    // Action documentation remains attached to the canonical implementation.
    #expect(CameraActionApp.savePhotoDeclaration.doc.contains("preview"))
    #expect(!CameraActionApp.savePhotoDeclaration.doc.contains("@prompt:"))
}

@Test func allOwnedPromptResourcesArePackagedAndCompile() throws {
    let agents = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("MobileHarness/Agents")
    let roles = try AgentConfigurations.installedRoleNames()
    #expect(roles == ["ApplicationControl", "Assistant", "Memory", "SpeechPerception", "VisionPerception", "Writer"])
    let packages = roles.map { role in
        (source: agents.appendingPathComponent("\(role)/Resources/\(role).bundle"), bundlePath: "\(role).bundle")
    }
    for package in packages {
        let files = try #require(FileManager.default.enumerator(at: package.source, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "json" || file.pathExtension == "md" {
            let data = try Data(contentsOf: file)
            let relative = String(file.path.dropFirst(package.source.path.count + 1))
            let bundled = try AgentConfigurations.readAsset(package.bundlePath + "/" + relative)
            #expect(bundled == data)
            if file.pathExtension == "md" {
                _ = try PromptTemplates(data: bundled, format: .text)
            } else if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                object["templates"] != nil
            {
                _ = try PromptTemplates(data: bundled)
            }
        }
    }
    #expect(throws: AgentConfigurationError.self) {
        try AgentConfigurations.roleAsset("MissingRole", "Agent.json")
    }
    #expect(throws: (any Error).self) {
        try AgentConfigurations.readAsset("Catalog.json")
    }
}

extension AgentConfiguration {
    /// Runtime capabilities of the Assistant.
    var assistantFixed: CapabilityRegistry {
        get throws {
            try AssistantAgent.runtimeCapabilities(capabilities)
        }
    }
}

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func assistantMountReflectsLocalizedActionsAndWorkflows(language: String) throws {
    let root = try CapabilityModules.tree(for: fixtureActionAssembly())
    var mount = try ActionCapabilityMount(
        root: root, startup: AgentConfigurations.appAccess(named: "Assistant").startup)
    let original = try ActionTreePrompt(view: mount.view(language: language)).markdown
    #expect(original.contains("## Camera\n"))
    #expect(!original.contains("<Camera.takePhoto"))
    // The System guide is part of the tree; call scheduling is in the separate Shell guide.
    #expect(original.contains(#"<set key="selectedMedia""#) && !original.contains("<wait></wait>"))
    try mount.load("Camera")
    let expanded = try ActionTreePrompt(view: mount.view(language: language)).markdown
    let camera = try #require(CapabilityModules.instructions(for: "Camera", language: language))
    for line in camera.components(separatedBy: "\n") where line.hasPrefix("<Camera.") {
        #expect(expanded.contains(line))
    }
    #expect(expanded.contains("delaySeconds"))
    #expect(expanded.contains("- `<Camera.takePhoto"))
    try mount.unload("Camera")
    #expect(try ActionTreePrompt(view: mount.view(language: language)).markdown == original)
}

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func cameraGuideUsesExecutableActionsAndKeepsCaptureSaveAndVideoDistinct(language: String) throws {
    let guide = try #require(CapabilityModules.instructions(for: "Camera", language: language))
    let registry = try fixtureAssistantRegistry(loading: ["Camera"])
    let calls = ["Camera.open", "Camera.takePhoto", "Camera.savePhoto", "Camera.startRecording"]
    var trace = GenerationTrace(capabilities: registry, textMapping: { _ in [] })
    for line in guide.components(separatedBy: "\n") where line.hasPrefix("<Camera.") {
        try trace.append(line.replacingOccurrences(of: "{previewID}", with: "photo_1"))
    }
    trace.finish()
    #expect(trace.parserError == nil)
    #expect(trace.calls.map(\.actionPath.description) == calls)
    #expect(trace.calls[1].parameters["delaySeconds"] == "3")
    #expect(trace.calls[2].parameters["previewID"] == "photo_1")
    for name in ["startRecording", "stopRecording", "saveVideo", "ignoreVideo"] {
        #expect(guide.contains(name))
    }
}

@Test(.actionCatalog) func writerFileWorkflowAppearsOnlyAfterExpandingTheModule() throws {
    let root = try CapabilityModules.tree(for: fixtureActionAssembly())
    var mount = try ActionCapabilityMount(root: root, startup: ["Editor"])
    let library = try ActionTreePrompt(view: mount.view()).markdown
    #expect(library.contains("### Editor.Files\n"))
    #expect(!library.contains("<Editor.Files.viewLines"))
    try mount.load("Editor.Files")
    let workspace = try ActionTreePrompt(view: mount.view()).markdown
    #expect(workspace.contains("Editor.Files.viewLines"))
}

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func assistantSystemPromptOrdersOutputShellTreeThenPeers(language: String) throws {
    try AgentPrompts.$language.withValue(language) {
        let configuration = try AgentConfigurations.load(named: "Assistant")
        let send = ActionRegistration(alias: "send", path: .init(domain: "", module: "", function: "send"))
        let catalog = try AssistantAgent.runtimeCapabilities(CapabilityRegistry(actions: [send]))
        let tree = "# System\n\nTree fixture"
        let prompt = try AssistantContextState.systemPrompt(
            catalog, tasks: nil, communication: configuration.communication, displayName: nil, tree: tree)
        let shell = try ActionShellPrompt(language: language).markdown
        let delegation = try AgentPrompts.load(role: "Assistant", asset: "Delegation.json").render("heading")
        let output = try AgentPrompts.load(role: "Assistant", asset: "OutputProtocol.md").render(
            "body", variables: ["callLimit": String(ActionCallLimits.callsPerScope)])
        let sections = [try AgentPrompts.assistantInput(), output, shell, tree, delegation]
        let positions = try sections.map { try #require(prompt.range(of: $0)).lowerBound }
        #expect(positions == positions.sorted())
        // The Shell guide introduces the tree directly below it.
        #expect(prompt.contains(shell + "\n\n" + tree))
        #expect(!prompt.contains("{{"))
    }
}

/// Actions describes call syntax that the Agents parser must accept against the real Assistant catalog.
@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func actionsPromptExamplesParseAgainstTheAssistantCatalog(language: String) throws {
    let capabilities = try fixtureAssistantRegistry()
    let guides = [
        try ActionShellPrompt(language: language).markdown,
        try #require(CapabilityModules.instructions(for: "", language: language)),
    ]
    var examples: [String] = []
    for guide in guides {
        let blocks = guide.components(separatedBy: "```xml\n")
        examples += blocks.dropFirst().compactMap { $0.components(separatedBy: "\n```").first }
        // Inline code outside the fenced blocks.
        let prose = blocks.enumerated().map {
            $0.offset == 0 ? $0.element : $0.element.components(separatedBy: "\n```").dropFirst().joined()
        }
        examples += prose.joined().matches(of: /`([^`\n]*<[^`\n]*)`/).map { String($0.1) }
    }
    #expect(examples.count >= 12)
    for example in examples {
        let filled = example.replacing(/\{[^}]+\}/, with: "x")
        var generator = AgentGenerator(
            capabilities: capabilities, textMapping: AssistantAgent.mapText,
            segmentation: try AssistantAgent.textSegmentation)
        let events: [GenerationEvent]
        do { events = try generator.append(filled) + generator.finish() } catch {
            Issue.record("\(example): \(error)")
            continue
        }
        #expect(!events.contains { if case .rejected = $0 { true } else { false } }, "\(example)")
        #expect(events.contains { $0.actionCall != nil }, "\(example)")
    }
}
