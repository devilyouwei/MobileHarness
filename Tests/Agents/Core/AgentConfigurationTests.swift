import AgentCore
import Foundation
import StorageCore
import Testing

@testable import Agents

@Test(.actionCatalog) func skillRootsRejectForeignPackagesAndBindingFields() throws {
    _ = try AgentConfigurations.skill("basic-interaction")
    #expect(throws: AgentConfigurationError.self) {
        try AgentSkillLoader.expand(["basic-interaction"], owner: .writer)
    }
    let path = "Skills/ToolCall/WriterWorkspace/Skill.json"
    let data = try AgentConfigurations.data(path)
    let original = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    for key in ["channel", "callType"] {
        var document = original
        var bindings = try #require(document["functions"] as? [[String: Any]])
        bindings[0][key] = NSNull()
        document["functions"] = bindings
        let malformed = try JSONSerialization.data(withJSONObject: document)
        #expect(throws: AgentConfigurationError.self) { try AgentConfigurations.decodeSkill(malformed, from: .tool) }
    }
}

@Test(.actionCatalog, arguments: ["writer-workspace", "writer-file-editing"])
func writerSkillsAreScopedToTheirOwner(id: String) throws {
    #expect(try AgentConfigurations.baseSkills(named: "Writer") == ["writer-workspace"])
    let expected = id == "writer-workspace" ? [id] : ["writer-workspace", id]
    #expect(try AgentSkillLoader.expand([id], owner: .writer) == expected)
    #expect(throws: AgentConfigurationError.self) { try AgentSkillLoader.expand([id], owner: .assistant) }
    #expect(throws: AgentConfigurationError.self) {
        try AgentSkillLoader.registry([id], fixed: CapabilityRegistry())
    }
    let overview = try AgentConfigurations.skillOverview()
    #expect(overview.contains("camera-and-vision"))
    #expect(!overview.contains(id))
    let capabilities = try AgentConfigurations.load(named: "Writer").capabilities
    #expect(
        Set(capabilities.tools.map(\.alias)) == [
            "workspace.search", "workspace.open", "workspace.delete", "workspace.enter", "workspace.create", "ask",
            "finish",
        ])
    #expect(
        try capabilities.resolveTool("workspace.enter", arguments: ["workspaceID": "workspace_1"]).toolPath
            == "Agent.Writer.enter")
    let editing = try WriterControlDomain.editing.registry()
    #expect(Set(capabilities.tools.map(\.alias)).isSubset(of: Set(editing.tools.map(\.alias))))
    #expect(try editing.resolveTool("finish", arguments: ["summary": "done"]).toolPath == "Agent.Writer.finish")
    let writer = try WriterAgent.capabilities()
    #expect(
        try writer.resolveTool("workspace.open", arguments: ["workspaceID": "workspace_1"]).toolPath
            == "Artifacts.Workspace.open")
    #expect(throws: GenerationError.self) { try writer.resolveTool("workspace.open", arguments: ["taskID": "task_1"]) }
    #expect(throws: GenerationError.self) {
        try writer.resolveTool("read", arguments: ["path": "document.md", "taskID": "task_1"])
    }
    for legacy in ["searchWorkspaces", "create", "enter", "open", "delete"] {
        #expect(throws: GenerationError.unknownCapability) { try writer.resolveTool(legacy, arguments: [:]) }
    }
    #expect(try editing.resolveTool("search", arguments: ["query": "text"]).toolPath == "Artifacts.Workspace.search")
    #expect(throws: GenerationError.self) {
        try editing.resolveTool("search", arguments: ["query": "text", "limit": "3"])
    }
    #expect(throws: GenerationError.self) {
        try editing.resolveTool("diff", arguments: ["savepoint": "savepoint_1", "limit": "3"])
    }
    #expect(throws: GenerationError.self) { try writer.resolveTool("publish", arguments: ["summary": "done"]) }
}

private func document() -> [String: Any] {
    [
        "version": 9, "category": "cognition",
        "signals": [
            "requests": [], "feedback": ["action.result.v1"], "subscriptions": [], "publications": [],
        ],
        "id": "assistant",
        "actions": [
            "screen": [
                [
                    "alias": "render", "path": ["domain": "UI", "module": "Caption", "function": "print"],
                    "doc": "Render text.",
                    "parameters": [
                        [
                            "name": "text", "valueType": "string", "required": true,
                            "description": "Caption text.", "constraints": "Nonblank, at most 2000 UTF-8 bytes.",
                        ]
                    ],
                ]
            ], "main": [],
        ],
        "tools": [],
    ]
}

private func decode(_ document: [String: Any]) throws -> AgentConfiguration {
    try AgentConfiguration(
        contracts: AgentContracts.communication,
        data: JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]))
}

@Test(
    .actionCatalog,
    arguments: [
        "version", "unknownKey", "missingKey", "unknownNestedKey", "duplicateAlias", "duplicateParameter", "overlap",
        "invalidParameter", "unknownTextAction", "invalidTextSchema", "duplicateTextAction",
        "tooManyChannels", "wrongType", "emptyDescription", "unknownValueType", "missingExampleParameter",
        "unknownParameterField", "tooManyExamples", "blankExample", "nonStringExample", "numericRequired",
        "longDescription", "unknownExampleField", "emptyExamples", "badHidden", "nullHidden", "unclosedXML",
        "unknownAction",
    ])
func agentConfigurationRejectsInvalidDocuments(_ mutation: String) throws {
    var root = document()
    var action = ((root["actions"] as! [String: [[String: Any]]])["screen"]!)[0]
    var parameter = (action["parameters"] as! [[String: Any]])[0]
    switch mutation {
    case "version": root["version"] = 2
    case "unknownKey": root["textAction"] = ["render"]
    case "missingKey": root.removeValue(forKey: "actions")
    case "unknownNestedKey": action["descripton"] = "typo"
    case "duplicateAlias":
        root["scheduling"] = ["wait"]
        action["alias"] = "wait"
    case "duplicateParameter": action["parameters"] = [parameter, parameter]
    case "overlap":
        parameter["required"] = false
        action["parameters"] = [(action["parameters"] as! [[String: Any]])[0], parameter]
    case "invalidParameter":
        parameter["name"] = "bad key"
        action["parameters"] = [parameter]
    case "unknownTextAction": root["textActions"] = ["say"]
    case "invalidTextSchema":
        parameter["required"] = "not a boolean"
        action["parameters"] = [parameter]
    case "duplicateChannel": root["channels"] = ["main", "main"]
    case "duplicateTextAction": root["textActions"] = ["render", "render"]
    case "tooManyChannels": break
    case "wrongType": action["defaultChannel"] = 42
    case "emptyDescription": action["doc"] = " "
    case "unknownValueType":
        parameter["valueType"] = "object"
        action["parameters"] = [parameter]
    case "missingExampleParameter": action["examples"] = ["<render/>"]
    case "unknownParameterField":
        parameter["minimum"] = 0
        action["parameters"] = [parameter]
    case "tooManyExamples":
        action["examples"] = Array(repeating: "<render text=\"Hi\"/>", count: 9)
    case "blankExample": action["examples"] = [" "]
    case "nonStringExample": action["examples"] = [["description": "Bad", "parameters": ["text": 12]]]
    case "numericRequired":
        parameter["required"] = 1
        action["parameters"] = [parameter]
    case "textType":
        parameter["valueType"] = "number"
        action["parameters"] = [parameter]
    case "longDescription": action["doc"] = String(repeating: "a", count: 2049)
    case "unknownExampleField":
        action["examples"] = [["description": "Hi", "parameters": ["text": "hi"], "xml": "<render/>"]]
    case "emptyExamples": action["examples"] = [Any]()
    case "badHidden": action["hidden"] = "false"
    case "nullHidden": action["hidden"] = NSNull()
    case "unclosedXML": action["examples"] = ["<channel.main><render text=\"Hi\"/>"]
    case "unknownAction": action["examples"] = ["<missing/>"]
    default: break
    }
    root["actions"] = ["screen": [action], "main": []]
    if mutation == "tooManyChannels" {
        root["actions"] = Dictionary(uniqueKeysWithValues: (0..<17).map { ("channel\($0)", [[String: Any]]()) })
    }
    if mutation == "missingKey" { root.removeValue(forKey: "actions") }
    #expect(throws: (any Error).self) { try decode(root) }
}

@Test(.actionCatalog) func bundledConfigurationsSeparateFixedAndSkillFunctions() throws {
    let config = try AgentConfigurations.load(named: "Assistant")
    #expect(config.version == 11 && config.agentID == .assistant)
    #expect(config.capabilities.actions.contains { $0.alias == "express" })
    #expect(config.capabilities.controls.isEmpty)
    #expect(!config.capabilities.actions.contains { $0.path.domain == "Agent" })
    #expect(config.capabilities.tools.isEmpty)
    var skills = AgentTaskSkillState()
    let maximum = try AssistantAgent.runtimeCapabilities(config.capabilities)
    try skills.initialize(fixed: maximum, baseSkills: try AgentConfigurations.baseSkills(named: "Assistant"))
    let active = try skills.registry(fixed: maximum)
    #expect(active.tools.isEmpty)
    #expect(!active.actions.contains { $0.path.domain == "Camera" })
    #expect(active.controls.contains { $0.alias == "state.set" })
    #expect(Set(active.controls.map(\.path.module)) == ["State", "Skill", "Message"] && active.controls.count == 6)
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    let registry = agent.descriptor.capabilities
    #expect(
        Set(registry.internalActions.map { $0.path.description }) == [
            "Speech.Playback.speak", "UI.Caption.beginReplyTurn", "UI.Caption.print",
        ])
    #expect(
        Set(registry.internalTools.map(\.path)) == [
            "Speech.Playback.speak", "Speech.Playback.setVolume", "UI.Expression.setReplyWaiting", "UI.Island.present",
            "UI.Island.end",
        ])
    #expect(registry.tools.isEmpty)
    #expect(!registry.actions.contains { $0.path.description == "UI.Expression.setReplyWaiting" })
    #expect(!registry.internalTools.contains { $0.path == "Speech.Listening.update" })
    #expect(
        registry.permits(
            ActionCall(
                actionPath: .init(domain: "Speech", module: "Playback", function: "speak"),
                channel: "Speech", parameters: ["audioID": UUID().uuidString])))
    #expect(
        !registry.permits(
            ActionCall(
                actionPath: .init(domain: "Speech", module: "Playback", function: "speak"),
                channel: "Speech", parameters: ["text": "unconverted"])))
    for name in ["say", "print", "playAudio", "beginReplyTurn"] {
        #expect(throws: GenerationError.unknownCapability) { try registry.resolveAction(name, parameters: [:]) }
        var generator = AgentGenerator(
            capabilities: registry, textMapping: AssistantAgent.mapText,
            segmentation: try AssistantAgent.textSegmentation)
        #expect(
            try generator.append("<\(name)/>") == [
                .rejected(
                    CallRejection(kind: .action, alias: name, reason: .unknownCapability))
            ])
    }
    for name in ["SpeechPerception", "VisionPerception", "ApplicationControl", "Memory"] {
        let capabilities = try AgentConfigurations.load(named: name).capabilities
        #expect(try AgentConfigurations.baseSkills(named: name).isEmpty)
        #expect(capabilities.actions.isEmpty && capabilities.tools.isEmpty)
    }
    #expect(throws: AgentConfigurationError.resourceMissing("MissingAgent")) {
        try AgentConfigurations.load(named: "MissingAgent")
    }
}

@Test(.actionCatalog) func configurationBoundsIdentityAndOldVersionRejection() throws {
    #expect(throws: AgentConfigurationError.invalidFormat) {
        try AgentConfiguration(contracts: AgentContracts.communication, data: Data(repeating: 0, count: 65537))
    }
    #expect(throws: AgentConfigurationError.invalidFormat) {
        try AgentConfiguration(contracts: AgentContracts.communication, data: Data("invalid JSON".utf8))
    }
    var root = document()
    root["id"] = "other"
    let other = try decode(root)
    #expect(throws: AgentConfigurationError.identityMismatch) {
        try AssistantAgent(
            stateContext: try publicStateFixture(),
            chat: FixedTextChat(), configuration: other,
            context: try AgentContextRepository(
                agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
        )
    }
    root["version"] = 4
    #expect(throws: AgentConfigurationError.unsupportedVersion(4)) { try decode(root) }
    for key in ["channels", "textActions", "textOutput", "internal", "schemaVersion", "agentID", "controls"] {
        var old = document()
        old[key] = []
        #expect(throws: AgentConfigurationError.self) { try decode(old) }
    }
}

@Test(.actionCatalog) func actionGroupsDeriveDefaultsAndRejectDuplicateAliasesAcrossGroups() throws {
    var root = document()
    let config = try decode(root)
    #expect(config.capabilities.channels == ["screen", "main"])
    #expect(try config.capabilities.resolveAction("render", parameters: ["text": "Hi"]).channel == "screen")
    let registered = try config.capabilities.resolveAction("render", parameters: ["text": "Hi"])
    #expect(config.capabilities.permits(registered))
    #expect(
        !config.capabilities.permits(
            ActionCall(actionPath: registered.actionPath, channel: "main", parameters: registered.parameters)))
    let actions = root["actions"] as! [String: [[String: Any]]]
    root["actions"] = ["screen": actions["screen"]!, "other": actions["screen"]!]
    #expect(throws: GenerationError.duplicateAlias) { try decode(root) }
}

@Test(.actionCatalog) func englishPromptContainsOnlyCallableActionsAndSpeechPolicy() throws {
    let config = try AgentConfigurations.load(named: "Assistant")
    let maximum = try AssistantAgent.runtimeCapabilities(config.capabilities)
    var skills = AgentTaskSkillState()
    try skills.initialize(fixed: maximum, baseSkills: try AgentConfigurations.baseSkills(named: "Assistant"))
    let registry = try skills.registry(fixed: maximum)
    let prompt = try AssistantAgent.systemPrompt(capabilities: registry)
    #expect(!prompt.contains("Available Channels:"))
    #expect(
        prompt.contains(
            "# AGENT CONTROLS\nFunctions this Agent runs itself, in the order emitted. They are not Actions: no Channel,"
                + " never scheduled, always outside paired Actions."))
    #expect(!prompt.contains("Channel Control"))
    #expect(prompt.contains("Action express:"))
    #expect(prompt.contains("Each Action uses its registered Channel, shown in the current Action catalog."))
    #expect(!prompt.contains("Action dance:"))
    #expect(!prompt.contains("Action takePhoto:"))
    #expect(prompt.contains("## BasicInteraction"))
    #expect(prompt.contains("is converted to speech and displayed as captions"))
    for text in [
        "Action say:", "Action print:", "playAudio", "audioID", "beginReplyTurn", "runtimeInfo", "not callable",
    ] {
        #expect(!prompt.contains(text))
    }
    #expect(prompt.contains("express is transient"))
    var generator = AgentGenerator(
        capabilities: registry, textMapping: AssistantAgent.mapText, segmentation: try AssistantAgent.textSegmentation)
    let events = try generator.append("<wait>Hello.</wait><express emotion='smile'/>") + generator.finish()
    #expect(
        events.compactMap(\.actionCall).filter { !$0.isWait }.map(\.actionPath.function) == [
            "speak", "print", "express",
        ])
    #expect(events[0] == .action(.init(actionPath: ActionCall.waitPath, scope: .start)))
    #expect(events[3] == .action(.init(actionPath: ActionCall.waitPath, scope: .end)))
}

private func nativeTool() -> [String: Any] {
    [
        "type": "function",
        "function": [
            "name": "lookup", "description": "Lookup an entry.", "strict": true,
            "parameters": [
                "type": "object", "properties": ["query": ["type": "string", "enum": ["one", "two"]]],
                "required": ["query"], "additionalProperties": false,
            ],
        ],
    ]
}

@Test(.actionCatalog) func nativeToolSchemaRoundTripsAndValidatesCalls() throws {
    var root = document()
    root["tools"] = [
        ["path": ["domain": "Memory", "module": "Query", "function": "lookup"], "definition": nativeTool()]
    ]
    let registry = try decode(root).capabilities
    let definition = try #require(registry.tools.first?.definition)
    let roundTrip = try JSONSerialization.jsonObject(with: JSONEncoder().encode(definition)) as! NSDictionary
    #expect(roundTrip == (nativeTool() as NSDictionary))
    #expect(try registry.resolveTool("lookup", arguments: ["query": "one"]).toolPath == "Memory.Query.lookup")
    #expect(throws: GenerationError.invalidParameters) {
        try registry.resolveTool("lookup", arguments: ["query": "three"])
    }
    #expect(throws: GenerationError.invalidParameters) { try registry.resolveTool("lookup", arguments: [:]) }
    #expect(
        !registry.permits(
            ToolCall(id: UUID().uuidString, toolPath: "Memory.Query.lookup", arguments: ["query": "three"])))
    let output = try AgentPrompts.capabilityContext()
    #expect(!(try output.build(registry)).contains("lookup"))
}

@Test(
    .actionCatalog,
    arguments: [
        "unknown", "type", "strict", "required", "properties", "additionalProperties", "parameterType",
        "parameterUnknown",
    ])
func malformedNativeToolsFailExplicitly(_ mutation: String) throws {
    var root = document()
    var tool = nativeTool()
    var function = tool["function"] as! [String: Any]
    var schema = function["parameters"] as! [String: Any]
    switch mutation {
    case "unknown": function["path"] = "System.lookup"
    case "type": tool["type"] = "custom"
    case "strict": function["strict"] = 1
    case "required": schema["required"] = ["missing"]
    case "properties": schema["properties"] = []
    case "additionalProperties": schema["additionalProperties"] = true
    case "parameterType": schema["properties"] = ["query": ["type": "number"]]
    case "parameterUnknown": schema["properties"] = ["query": ["type": "string", "unknown": 1]]
    default: break
    }
    function["parameters"] = schema
    tool["function"] = function
    root["tools"] = [["path": ["domain": "Memory", "module": "Query", "function": "lookup"], "definition": tool]]
    #expect(throws: (any Error).self) { try decode(root) }
}

@Test(.actionCatalog) func internalToolsHavePermissionWithoutModelResolution() throws {
    let internalTool = InternalTool(path: "UI.Pose.showPose", required: ["payload"])
    let registry = try CapabilityRegistry(internalTools: [internalTool])
    let call = try internalTool.call(["payload": "{}"])
    #expect(registry.permits(call))
    #expect(throws: GenerationError.unknownCapability) {
        try registry.resolveTool("UI.Pose.showPose", arguments: ["payload": "{}"])
    }
    #expect(!registry.permits(ToolCall(id: UUID().uuidString, toolPath: "UI.Pose.showPose", arguments: [:])))
}

@Test(.actionCatalog) func codeOwnedTextMappingIsBoundedAndOptional() throws {
    let model = try AgentSkillLoader.registry(["basic-interaction"], fixed: CapabilityRegistry())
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
                            actionPath: .init(domain: "UI", module: "Caption", function: "print"),
                            channel: "Caption", parameters: ["text": "Hi"])), count: count)
            })
        #expect(throws: GenerationError.limitExceeded) { try invalid.append("Hi<wait></wait>") }
        #expect(throws: GenerationError.closed) { try invalid.finish() }
    }
    var bounded = AgentGenerator(
        capabilities: model, textMapping: AssistantAgent.mapText, segmentation: try AssistantAgent.textSegmentation)
    for _ in 0..<40 {
        #expect(try bounded.append("Hello<express emotion='smile'/>").count == 3)
    }
    #expect(throws: GenerationError.limitExceeded) { try bounded.append("<express emotion='smile'/>") }
}

@Test(.actionCatalog) func internalPermissionBoundsAndArgumentValidationRemainEnforced() throws {
    let action = InternalAction(
        domain: "UI", module: "Caption", function: "print", channel: "Caption", required: ["text"])
    #expect(throws: GenerationError.invalidParameters) { try action.call() }
    let registry = try CapabilityRegistry(channels: ["Other"], internalActions: [action])
    #expect(registry.permits(try action.call(["text": "Hi"])))
    #expect(!registry.permits(ActionCall(actionPath: action.path, channel: "Other", parameters: ["text": "Hi"])))
    #expect(
        !registry.permits(
            ActionCall(
                actionPath: .init(domain: "UI", module: "Caption", function: "beginReplyTurn"),
                channel: "Caption", parameters: [:])))
    #expect(throws: GenerationError.limitExceeded) {
        try CapabilityRegistry(channels: Set((0..<16).map { "lane\($0)" }), internalActions: [action])
    }
    #expect(throws: GenerationError.limitExceeded) {
        try CapabilityRegistry(internalActions: Array(repeating: action, count: 129))
    }
}

@Test(.actionCatalog) func agentCoreContextContainsNoAutomaticSpeechPolicy() throws {
    let config = try AgentConfigurations.load(named: "Assistant")
    let effective = try AgentSkillLoader.registry(["basic-interaction"], fixed: config.capabilities)
    let output = try AgentPrompts.capabilityContext()
    let generic = try output.build(effective)
    #expect(generic.contains("SCHEDULING: CHANNEL AND EXECUTION CONSTRAINTS"))
    #expect(generic.contains("Action express:"))
    #expect(!generic.contains("is converted to speech and displayed as captions"))
    #expect(!generic.contains("audio playback"))
    #expect(!generic.contains("Speak-then-act"))
    let assistant = try AssistantAgent.systemPrompt(capabilities: config.capabilities)
    #expect(assistant.contains("is converted to speech and displayed as captions"))
    #expect(assistant.contains("put ALL speech inside"))
}

@Test(.actionCatalog, arguments: ["v5", "missingDomain", "dottedModule", "missingBinding", "unknownBinding"])
func threeLevelConfigurationRejectsAmbiguousBindings(_ mutation: String) throws {
    var root = document()
    var action = ((root["actions"] as! [String: [[String: Any]]])["screen"]!)[0]
    var path = action["path"] as! [String: String]
    switch mutation {
    case "v5": root["version"] = 5
    case "missingDomain": path.removeValue(forKey: "domain")
    case "dottedModule": path["module"] = "Caption.Hidden"
    case "missingBinding": root["tools"] = [nativeTool()]
    case "unknownBinding": root["tools"] = [["path": path, "definition": nativeTool(), "extra": true]]
    default: break
    }
    action["path"] = path
    root["actions"] = ["screen": [action], "main": []]
    #expect(throws: (any Error).self) { try decode(root) }
}

@Test(.actionCatalog) func threeLevelDomainsRemainDistinctAtPermissionBoundary() throws {
    let allowed = InternalAction(domain: "One", module: "Shared", function: "run", channel: "main")
    let registry = try CapabilityRegistry(internalActions: [allowed])
    #expect(registry.permits(try allowed.call()))
    let other = ActionCall(actionPath: .init(domain: "Two", module: "Shared", function: "run"), channel: "main")
    #expect(!registry.permits(other))
}

@Test(.actionCatalog) func robotActionsAreOwnedByInteractionSkillRatherThanApplicationControl() throws {
    let assistant = try AgentSkillLoader.registry(["robot-interaction"], fixed: CapabilityRegistry())
    let robot = assistant.actions.filter { $0.path.domain == "NexArm" }
    #expect(
        Set(robot.map(\.alias)) == [
            "shakeBase", "waveWrist", "tiltWrist", "lookAround", "celebrate", "dance", "nodHead", "shakeHead",
            "resetArm", "moveMotor", "resetMotor",
        ])
    #expect(robot.allSatisfy { $0.defaultChannel == "Robot" })
    let settings = try AgentSkillLoader.registry(["application-control"], fixed: CapabilityRegistry())
    let settingsRobot = settings.actions.filter { $0.path.domain == "NexArm" }
    #expect(settingsRobot.isEmpty && !settings.channels.contains("Robot"))
    let composed = try AgentSkillLoader.registry(
        ["robot-interaction", "application-control"], fixed: CapabilityRegistry())
    #expect(composed.actions.filter { $0.path.domain == "NexArm" }.map(\.path) == robot.map(\.path))
    for name in ["VisionPerception"] {
        let other = try AgentConfigurations.load(named: name).capabilities
        #expect(!other.actions.contains { $0.path.domain == "NexArm" })
        for action in robot {
            #expect(throws: GenerationError.unknownCapability) {
                try other.resolveAction(action.alias, parameters: [:])
            }
        }
    }
    #expect(!assistant.actions.contains { $0.path.domain == "Camera" })
    #expect(
        try AgentSkillLoader.registry(["camera-and-vision"], fixed: CapabilityRegistry()).actions.contains {
            $0.alias == "takePhoto"
        })
}

@Test(.actionCatalog) func assistantCameraSkillUsesScheduledActions() throws {
    let capabilities = try AgentSkillLoader.registry(["camera-and-vision"], fixed: CapabilityRegistry())
    #expect(capabilities.tools.isEmpty)
    for alias in ["openCamera", "closeCamera", "flipCamera", "retryCamera", "takePhoto", "savePhoto"] {
        let registration = try #require(capabilities.actions.first { $0.alias == alias })
        #expect(registration.defaultChannel == "Camera")
        #expect(registration.path.domain == "Camera")
    }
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
    let controls = try AgentSkillLoader.registry(["application-control"], fixed: CapabilityRegistry())
    #expect(
        try controls.resolveAction("openPage", parameters: ["destination": "settings"]).actionPath
            .description == "UI.Navigation.open")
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
    let catalog = try AgentSkillLoader.registry(["application-control"], fixed: CapabilityRegistry())
    #expect(
        try catalog.resolveAction("openPage", parameters: ["destination": "settings"]).actionPath.description
            == "UI.Navigation.open")
    #expect(throws: GenerationError.unknownCapability) {
        try catalog.resolveTool("App.openPage", arguments: ["destination": "settings"])
    }
    let runtime = try ApplicationControlAgent(
        sessionID: UUID().uuidString,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "applicationControl"), scope: UUID().uuidString,
            state: ApplicationControlContextState())
    )
    #expect(
        runtime.descriptor.capabilities.permits(
            ToolCall(
                id: UUID().uuidString, toolPath: "UI.Navigation.open", arguments: ["destination": "settings"]
            )))
}

@Test(
    .actionCatalog, arguments: ["missing", "old", "duplicate", "unknown", "wildcard", "malformed", "tooMany", "schema"])
func skillUseStateRejectsInvalidDeclarations(_ mutation: String) throws {
    let skill = try AgentConfigurations.skill("basic-interaction")
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(skill)) as? [String: Any])
    switch mutation {
    case "missing": json.removeValue(forKey: "useStates")
    case "old": json["contextFields"] = ["runtimeFacts"]
    case "duplicate": json["useStates"] = ["camera", "camera"]
    case "unknown": json["useStates"] = ["privateContext"]
    case "wildcard": json["useStates"] = ["*"]
    case "malformed": json["useStates"] = ["camera..running"]
    case "tooMany": json["useStates"] = Array(repeating: "camera", count: 17)
    default: json["version"] = 1
    }
    let data = try JSONSerialization.data(withJSONObject: json)
    #expect(throws: (any Error).self) { try JSONDecoder().decode(AgentConfigurations.Skill.self, from: data) }
}

@Test func agentConfigurationRejectsRetiredDocumentVersion() throws {
    var old = document()
    old["version"] = 6
    #expect(throws: AgentConfigurationError.self) { try decode(old) }
}

@Test(.actionCatalog) func bundledDescriptionsUseTheOwnersLocalizedMarkdown() throws {
    let data = try AgentConfigurations.data("Catalog.json")
    let catalog = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    for group in ["agents", "skills"] {
        let owners = try #require(catalog[group] as? [String: String])
        for (name, path) in owners {
            for language in ["en", "zh-Hans"] {
                let file = language == "en" ? "Description.md" : "Description.zh-Hans.md"
                let sibling = (path as NSString).deletingLastPathComponent + "/" + file
                let expected = try String(decoding: AgentConfigurations.data(sibling), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let text = try AgentPrompts.$language.withValue(language) {
                    try group == "agents"
                        ? AgentConfigurations.publicDescription(named: name)
                        : AgentConfigurations.skillDescription(name)
                }
                #expect(!expected.isEmpty && text == expected)
            }
        }
    }
}

@Test(.actionCatalog) func writerDeclaresOnlyConsumedInputsAndPeerReports() throws {
    let communication = try AgentConfigurations.load(named: "Writer").communication
    #expect(communication.requests == ["agent.task.v1"])
    #expect(communication.feedback.isEmpty)
    #expect(communication.publications == [.init(channel: "agent.task", protocol: "agent.task.events.v1")])
    #expect(communication.subscriptions.isEmpty)
}

@Test(.actionCatalog, arguments: ["inlineDescription", "oldVersion", "unknownField", "wrongID", "feedback"])
func invalidAgentResourceMetadataFailsExplicitly(failure: String) throws {
    let data = try AgentConfigurations.data("Agents/Writer/Agent.json")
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
    let data = try AgentConfigurations.data("Agents/" + name + "/Agent.json")
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let id = try #require(resource["id"] as? String)
    resource["skills"] = ["basic-interaction"]
    #expect(throws: AgentConfigurationError.invalidField("skills: " + id)) {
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
        let data = try AgentConfigurations.data("Agents/" + name + "/Agent.json")
        let resource = try AgentConfigurations.decodeResource(data, expectedID: config.agentID)
        #expect(resource.category == category)
        #expect(config.category == category)
        #expect(try config.restrictingCommunication(to: []).category == category)
    }
}

@Test(.actionCatalog, arguments: [AgentCategory.perception, .cognition])
func agentDescriptorsPreserveConfiguredCategory(category: AgentCategory) throws {
    var json = document()
    json["category"] = category.rawValue
    let assistant = try AssistantAgent(
        stateContext: publicStateFixture(), configuration: decode(json),
        context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    #expect(assistant.descriptor.category == category)
    json["id"] = "memory"
    let memory = try MemoryAgent(
        sessionID: UUID().uuidString, configuration: decode(json),
        context: AgentContextRepository(agent: .memory, scope: UUID().uuidString, state: MemoryContextState()))
    #expect(memory.descriptor.category == category)
}

@Test(.actionCatalog, arguments: ["missing", "null", "unknown", "uppercase", "number", "array", "oldVersion"])
func agentCategoryRejectsInvalidResourceAndCompiledConfiguration(mutation: String) throws {
    let data = try AgentConfigurations.data("Agents/Assistant/Agent.json")
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var compiled = document()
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
    mutate(&compiled, previousVersion: 7)
    #expect(throws: (any Error).self) {
        try AgentConfigurations.decodeResource(JSONSerialization.data(withJSONObject: resource), expectedID: .assistant)
    }
    #expect(throws: AgentConfigurationError.self) { try decode(compiled) }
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
    "tool.call.v1", "tool.call.result.v1", "action.call.result.v1", "agent.task.v1", "agent.task.events.v1",
    "user.input.speech.v1", "runtime.delivery.v1", "action.call.v1", "action.execution.event.v1", "action.control.v1",
])
func missingExecutionChannelRejectsBundledRoleAtLoad(protocolID: String) throws {
    let data = try AgentConfigurations.data("Agents/Assistant/Agent.json")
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

@Test func toolResultCannotUseItsOutgoingRequestChannel() throws {
    let data = try AgentConfigurations.data("Agents/Writer/Agent.json")
    var resource = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var channels = try #require(resource["channels"] as? [String: Any])
    channels["tool.call.result.v1"] = ["type": "send", "name": "tool.call", "receive": true] as [String: Any]
    resource["channels"] = channels
    #expect(throws: AgentConfigurationError.invalidField("channels.execution")) {
        try AgentConfigurations.decodeResource(JSONSerialization.data(withJSONObject: resource), expectedID: .writer)
    }
}
