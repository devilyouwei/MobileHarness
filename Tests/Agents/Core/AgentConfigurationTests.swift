import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageCore
import Testing

@testable import Agents

@Test(.actionCatalog) func bundledAssistantUsesTheActionsTreeAndCodeOwnedOutput() throws {
    let configuration = try AgentConfigurations.load(named: "Assistant")
    #expect(configuration.version == 17 && configuration.agentID == .assistant)
    #expect(configuration.capabilities.actions.isEmpty && configuration.capabilities.tools.isEmpty)
    let startup = Set(try AgentConfigurations.promptConfiguration(named: "Assistant").startup)
    #expect(startup == ["Expression", "Device", "UI", "Speech", "Task"])
    let registry = try AssistantAgent.runtimeCapabilities(configuration.capabilities)
    #expect(
        Set(registry.internalActions.map(\.path.description)) == [
            "Speech.Playback.speak", "Avatar.beginReplyTurn", "Avatar.print",
        ])
    let prepared = ActionCall(
        actionPath: .init(domain: "Speech", module: "Playback", function: "speak"),
        parameters: ["audioID": UUID().uuidString])
    #expect(registry.permits(prepared))
    #expect(throws: GenerationError.unknownCapability) {
        try registry.resolveAction("Speech.Playback.speak", parameters: [:])
    }
    #expect(throws: AgentConfigurationError.resourceMissing("MissingAgent")) {
        try AgentConfigurations.load(named: "MissingAgent")
    }
}

@Test func configurationBoundsAndIdentityUseTheRoleDescriptor() throws {
    for data in [Data(repeating: 0, count: 65_537), Data()] {
        #expect(throws: AgentConfigurationError.invalidFormat) {
            try AgentConfigurations.decodeResource(data, expectedID: .assistant)
        }
    }
    let other = try fixtureAgentConfiguration("other")
    #expect(throws: AgentConfigurationError.identityMismatch) {
        try AssistantAgent(
            promptRegistry: publicPromptRegistry(), chat: FixedTextChat(), configuration: other,
            context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
        )
    }
}

@Test func actionDeclarationsProvideCanonicalPathsAndRejectDuplicateBindings() throws {
    let action = ActionRegistration(
        alias: "render",
        declaration: .init(
            path: .init(domain: "Avatar", module: "", function: "print"), doc: "Render text.",
            parameters: [.init("text")], route: .scheduled))
    let registry = try CapabilityRegistry(actions: [action])
    let call = try registry.resolveAction("render", parameters: ["text": "Hi"])
    #expect(call.actionPath.nodePath == "Avatar")
    #expect(registry.permits(call))
    #expect(!registry.permits(ActionCall(actionPath: call.actionPath, parameters: [:])))
    #expect(throws: GenerationError.duplicateAlias) { try CapabilityRegistry(actions: [action, action]) }
}

@Test func nativeToolProjectionRoundTripsAndValidatesCalls() throws {
    let path = ActionIdentifier(domain: "Memory", module: "", function: "lookup")
    let tool = ToolRegistration(
        alias: "lookup",
        declaration: .init(
            path: path, doc: "Lookup an entry.", parameters: [.init("query", values: ["one", "two"])]))
    let registry = try CapabilityRegistry(tools: [tool])
    let definition = try #require(tool.definition)
    let encoded = try JSONEncoder().encode(definition)
    let roundTrip = try JSONDecoder().decode(NativeToolDefinition.self, from: encoded)
    #expect(roundTrip.function.parameters.properties["query"]?.enum == ["one", "two"])
    #expect(roundTrip.function.parameters.required == ["query"])
    #expect(!roundTrip.function.parameters.additionalProperties)
    #expect(try registry.resolveTool("lookup", arguments: ["query": "one"]).path == path.description)
    #expect(throws: GenerationError.invalidParameters) {
        try registry.resolveTool("lookup", arguments: ["query": "three"])
    }
    #expect(throws: GenerationError.invalidParameters) { try registry.resolveTool("lookup", arguments: [:]) }
    #expect(throws: GenerationError.unknownCapability) { try registry.resolveAction("lookup", parameters: [:]) }
}

@Test(.actionCatalog) func internalToolsHavePermissionWithoutModelResolution() throws {
    let internalTool = InternalTool(path: "Camera.showPose", required: ["payload"])
    let registry = try CapabilityRegistry(internalTools: [internalTool])
    let call = Nodes.Camera.showPose(payload: "{}").identified()
    #expect(registry.permits(call))
    #expect(throws: GenerationError.unknownCapability) {
        try registry.resolveTool("Camera.showPose", arguments: ["payload": "{}"])
    }
    #expect(!registry.permits(NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.showPose", arguments: [:])))
}

@Test(.actionCatalog) func codeOwnedTextMappingIsBoundedAndOptional() throws {
    let model = try CapabilityRegistry(actions: [
        .init(
            alias: "express", path: .init(domain: "Expression", module: "", function: "express"),
            requiredParameters: ["emotion"]),
        .init(alias: "wait", path: .init(domain: "", module: "", function: "wait"), tagForm: .both),
    ])
    var actionOnly = AgentGenerator(capabilities: model)
    #expect(try actionOnly.append("<express emotion='smile'/>").count == 1)
    #expect(throws: GenerationError.unknownCapability) { try actionOnly.append("Hello") }
    for count in [0, 9] {
        var invalid = AgentGenerator(
            capabilities: model,
            textMapping: { _ in
                Array(
                    repeating: GenerationEvent.action(
                        ActionCall(
                            actionPath: .init(domain: "Avatar", module: "", function: "print"),
                            parameters: ["text": "Hi"])), count: count)
            })
        #expect(throws: GenerationError.limitExceeded) { try invalid.append("Hi<wait></wait>") }
        #expect(throws: GenerationError.closed) { try invalid.finish() }
    }
    var bounded = AgentGenerator(
        capabilities: model, textMapping: AssistantAgent.mapText, segmentation: try AssistantAgent.textSegmentation)
    for _ in 0..<(ActionCallLimits.callsPerScope / 3) {
        #expect(try bounded.append("Hello<express emotion='smile'/>").count == 3)
    }
    for _ in 0..<(ActionCallLimits.callsPerScope % 3) {
        #expect(try bounded.append("<express emotion='smile'/>").count == 1)
    }
    #expect(throws: GenerationError.limitExceeded) { try bounded.append("<express emotion='smile'/>") }
}

@Test(.actionCatalog) func internalPermissionBoundsAndArgumentValidationRemainEnforced() throws {
    let action = InternalAction(Nodes.Avatar.Members.print)
    let registry = try CapabilityRegistry(internalActions: [action])
    #expect(registry.permits(ActionCall(Nodes.Avatar.print(text: "Hi"))))
    #expect(!registry.permits(ActionCall(actionPath: action.path, parameters: [:])))
    #expect(
        !registry.permits(
            ActionCall(
                actionPath: .init(domain: "Avatar", module: "", function: "beginReplyTurn"), parameters: [:])))
    #expect(throws: GenerationError.limitExceeded) {
        try CapabilityRegistry(internalActions: Array(repeating: action, count: 129))
    }
}

@Test(.actionCatalog) func threeLevelDomainsRemainDistinctAtPermissionBoundary() throws {
    let allowed = InternalAction(domain: "One", module: "Shared", function: "run")
    let registry = try CapabilityRegistry(internalActions: [allowed])
    #expect(registry.permits(ActionCall(actionPath: allowed.path)))
    let other = ActionCall(actionPath: .init(domain: "Two", module: "Shared", function: "run"))
    #expect(!registry.permits(other))
}

@Test(.actionCatalog) func typedUIRequestsSubscribeOnlyAtTheirBusinessOwner() throws {
    let configurations = try AgentConfigurations.all()
    let owners: [String: AgentID] = [
        "photography.camera": .visionPerception, "history.intent": .memory,
        "app.interaction": .applicationControl, "model.resource.intent": .applicationControl,
        "provider.settings": .applicationControl, "provider.discovery": .applicationControl,
    ]
    for contract in owners.keys {
        let subscribers = configurations.filter {
            $0.communication.subscriptions.contains { $0.sources.contains("user") && $0.protocol == contract }
        }.map(\.agentID)
        #expect(subscribers.isEmpty)
    }
}

@Test(.actionCatalog) func eachAgentModelCatalogUsesOneProtocolPerFunction() throws {
    for role in try AgentConfigurations.all() {
        let catalog = role.capabilities
        let actions = catalog.actions.map { $0.path.description }
        let tools = catalog.tools.map(\.path)
        #expect(Set(actions).count == actions.count)
        #expect(Set(tools).count == tools.count)
        #expect(Set(actions).isDisjoint(with: Set(tools)))
    }
    let runtime = try ApplicationControlAgent(
        sessionID: UUID().uuidString,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "applicationControl"), scope: UUID().uuidString,
            state: ApplicationControlContextState())
    )
    #expect(
        !runtime.descriptor.capabilities.permits(
            NodeInvocation(
                id: UUID().uuidString, fixturePath: "UI.Navigation.open", arguments: ["destination": "settings"]
            )))
}

@Test(arguments: [9, 11]) func agentConfigurationRejectsRetiredDocumentVersion(version: Int) throws {
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset("Assistant", "Agent.json"))
    var descriptor = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    descriptor["version"] = version
    #expect(throws: AgentConfigurationError.unsupportedVersion(version)) {
        try AgentConfigurations.decodeResource(
            JSONSerialization.data(withJSONObject: descriptor), expectedID: .assistant)
    }
}

@Test(.actionCatalog) func bundledDescriptionsUseTheOwnersLocalizedMarkdown() throws {
    for name in try AgentConfigurations.installedRoleNames() {
        for language in ["en", "zh-Hans"] {
            let file = language == "en" ? "Description.md" : "Description.zh-Hans.md"
            let expected = try String(
                decoding: AgentConfigurations.data(AgentConfigurations.roleAsset(name, file)),
                as: UTF8.self
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let text = try AgentPrompts.$language.withValue(language) {
                try AgentConfigurations.publicDescription(named: name)
            }
            #expect(!expected.isEmpty && text == expected)
        }
    }
}

@Test(.actionCatalog) func writerDeclaresOnlyConsumedInputsAndPeerReports() throws {
    let communication = try AgentConfigurations.load(named: "Writer").communication
    #expect(communication.requests == ["agent.task.v1"])
    #expect(try AgentConfigurations.load(named: "Writer").executionFeedback.isEmpty)
    #expect(communication.publications == [.init(channel: "agent.task", protocol: "agent.task.events.v1")])
    #expect(communication.subscriptions.isEmpty)
}

@Test func rolePackageDiscoveryRejectsAnEmptyBundleAndMalformedEntries() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
    defer { try? FileManager.default.removeItem(at: url) }
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let bundle = try #require(Bundle(url: url))
    let root = try #require(bundle.resourceURL)
    #expect(throws: AgentConfigurationError.self) { try AgentConfigurations.discoverRoleNames(in: bundle) }
    for role in ["Writer", "Assistant"] {
        let package = root.appendingPathComponent(role + ".bundle")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: package.appendingPathComponent("Agent.json"))
    }
    #expect(try AgentConfigurations.discoverRoleNames(in: bundle) == ["Assistant", "Writer"])
    let malformed = root.appendingPathComponent("Incomplete.bundle")
    try FileManager.default.createDirectory(at: malformed, withIntermediateDirectories: true)
    #expect(throws: AgentConfigurationError.self) { try AgentConfigurations.discoverRoleNames(in: bundle) }
}

@Test func deterministicRoleConfigurationCanOmitPeerRoutesAndStartupCapabilities() throws {
    let configuration = Data(
        #"{"version":17,"id":"example","category":"perception","channels":{},"actions":{"startup":[]}}"#.utf8)
    let role = try AgentConfigurations.decodeResource(configuration, expectedID: .init(rawValue: "example"))
    #expect(role.communication.sendChannels.isEmpty)
    #expect(role.communication.requests.isEmpty)
    #expect(role.communication.publications.isEmpty)
    #expect(role.communication.subscriptions.isEmpty)
    #expect(role.actions.startup.isEmpty)
}

@Test func roleConfigurationsRejectStateDeclarations() throws {
    for name in try AgentConfigurations.installedRoleNames() {
        let data = try AgentConfigurations.data(AgentConfigurations.roleAsset(name, "Agent.json"))
        var document = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let id = try #require(document["id"] as? String)
        let decoded = try AgentConfigurations.decodeResource(data, expectedID: .init(rawValue: id))
        #expect(decoded.version == 17)
        #expect(document["states"] == nil)
        document["states"] = []
        let obsolete = try JSONSerialization.data(withJSONObject: document)
        #expect(throws: AgentConfigurationError.invalidFormat) {
            try AgentConfigurations.decodeResource(obsolete, expectedID: .init(rawValue: id))
        }
    }
}

@Test(.actionCatalog, arguments: ["inlineDescription", "oldVersion", "unknownField", "wrongID", "feedback"])
func invalidAgentResourceMetadataFailsExplicitly(failure: String) throws {
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset("Writer", "Agent.json"))
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    switch failure {
    case "feedback": resource["feedback"] = [] as [String]
    case "inlineDescription": resource["description"] = "Use the Markdown resource"
    case "oldVersion": resource["version"] = 8
    case "unknownField": resource["privateInstructions"] = "must not be public"
    case "wrongID": resource["id"] = "assistant"
    default: Issue.record("Unknown fixture")
    }
    let mutated = try JSONSerialization.data(withJSONObject: resource)
    #expect(throws: (any Error).self) { try AgentConfigurations.decodeResource(mutated, expectedID: .writer) }
}

@Test(arguments: ["VisionPerception", "SpeechPerception", "ApplicationControl", "Memory"])
func fixedWorkflowsRejectModelSkills(name: String) throws {
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset(name, "Agent.json"))
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let id = try #require(resource["id"] as? String)
    resource["skills"] = ["basic-interaction"]
    #expect(throws: AgentConfigurationError.invalidFormat) {
        try AgentConfigurations.decodeResource(
            JSONSerialization.data(withJSONObject: resource), expectedID: .init(rawValue: id))
    }
}

@Test(.actionCatalog) func bundledAgentsDeclareTheirCategories() throws {
    let expected: [String: AgentCategory] = [
        "Assistant": .cognition, "Writer": .cognition, "Memory": .cognition,
        "SpeechPerception": .perception, "VisionPerception": .perception,
        "ApplicationControl": .perception,
    ]
    #expect(try AgentConfigurations.all().count == expected.count)
    for (name, category) in expected {
        let config = try AgentConfigurations.load(named: name)
        let data = try AgentConfigurations.data(AgentConfigurations.roleAsset(name, "Agent.json"))
        let resource = try AgentConfigurations.decodeResource(data, expectedID: config.agentID)
        #expect(resource.category == category)
        #expect(config.category == category)
        #expect(try config.restrictingCommunication(to: []).category == category)
    }
}

@Test(.actionCatalog, arguments: [AgentCategory.perception, .cognition])
func agentDescriptorsPreserveConfiguredCategory(category: AgentCategory) throws {
    let assistant = try AssistantAgent(
        promptRegistry: publicPromptRegistry(),
        configuration: fixtureAgentConfiguration("assistant", category: category),
        context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    #expect(assistant.descriptor.category == category)
    let memory = try MemoryAgent(
        sessionID: UUID().uuidString, configuration: fixtureAgentConfiguration("memory", category: category),
        context: AgentContextRepository(agent: .memory, scope: UUID().uuidString, state: MemoryContextState()))
    #expect(memory.descriptor.category == category)
}

@Test(.actionCatalog, arguments: ["missing", "null", "unknown", "uppercase", "number", "array", "oldVersion"])
func agentCategoryRejectsInvalidRoleDescriptor(mutation: String) throws {
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset("Assistant", "Agent.json"))
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    func mutate(_ value: inout [String: Any], previousVersion: Int) {
        switch mutation {
        case "missing": value.removeValue(forKey: "category")
        case "null": value["category"] = NSNull()
        case "unknown": value["category"] = "execution"
        case "uppercase": value["category"] = "Cognition"
        case "number": value["category"] = 1
        case "array": value["category"] = ["cognition"]
        default: value["version"] = previousVersion
        }
    }
    mutate(&resource, previousVersion: 9)
    #expect(throws: (any Error).self) {
        try AgentConfigurations.decodeResource(JSONSerialization.data(withJSONObject: resource), expectedID: .assistant)
    }
}

@Test(.actionCatalog) func requestProtocolEnablementRequiresOneCompleteCodeImplementation() throws {
    let writer = try AgentConfigurations.load(named: "Writer")
    #expect(throws: AgentProtocolStartupError.self) {
        try AgentContracts.validateProtocols(writer, implementations: [])
    }
    let incomplete = AgentRequestImplementation(
        protocolID: "agent.task.v1", role: WriterAgent.self, operations: [.submit],
        handler: { try await $0.receiveRequest($1) })
    #expect(throws: AgentProtocolStartupError.self) {
        try AgentContracts.validateProtocols(writer, implementations: [incomplete])
    }
    let complete = try #require(AgentContracts.requestImplementations[.writer]?.first)
    #expect(throws: AgentProtocolStartupError.self) {
        try AgentContracts.validateProtocols(writer, implementations: [complete, complete])
    }
    try AgentContracts.validateProtocols(writer)
    #expect(complete.acceptsTextSubmission)
}

@Test(.actionCatalog) func taskReportPublicationDeclarationsMatchTheirCodeOwners() throws {
    for name in ["Assistant", "Writer", "Memory", "VisionPerception", "ApplicationControl"] {
        let configuration = try AgentConfigurations.load(named: name)
        #expect(
            configuration.communication.publications.contains {
                $0.channel == "agent.task" && $0.protocol == "agent.task.events.v1"
            })
        try AgentContracts.validateEventImplementations(configuration)
    }
    // A syntactically valid declaration cannot invent a producer implementation.
    let unsupported = try communicationConfiguration("assistant", publishes: true)
    #expect(throws: AgentProtocolStartupError.self) {
        try AgentContracts.validateEventImplementations(unsupported)
    }
}

@Test(arguments: [
    "agent.task.v1", "agent.task.events.v1", "user.input.speech.v1",
    "perception.speech.activity.v1", "perception.speech.keyword.v1", "agent.interruption.v1",
])
func missingPeerChannelRejectsBundledRoleAtLoad(protocolID: String) throws {
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset("Assistant", "Agent.json"))
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var channels = try #require(resource["channels"] as? [String: Any])
    channels.removeValue(forKey: protocolID)
    resource["channels"] = channels
    let changed = try JSONSerialization.data(withJSONObject: resource)
    #expect(
        throws: AgentProtocolStartupError(
            agentID: .assistant, field: "channels." + protocolID,
            protocolID: protocolID, reason: .missingRequiredProtocol)
    ) {
        try AgentConfigurations.decodeResource(changed, expectedID: .assistant)
    }
}

@Test func toolResultCannotBeDeclaredAsPeerTraffic() throws {
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset("Writer", "Agent.json"))
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var channels = try #require(resource["channels"] as? [String: Any])
    channels["tool.call.result.v1"] = ["type": "send", "name": "tool.call", "receive": true] as [String: Any]
    resource["channels"] = channels
    #expect(throws: AgentConfigurationError.invalidField("channels.tool.call.result.v1")) {
        try AgentConfigurations.decodeResource(JSONSerialization.data(withJSONObject: resource), expectedID: .writer)
    }
}
