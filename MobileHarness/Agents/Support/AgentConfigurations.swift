import AgentCore
import Foundation
import FunctionContracts

/// A native function implemented inside its owning role, outside Gateway execution.
public struct AgentLocalTool: Equatable, Sendable {
    public let owner: AgentID
    public let declaration: ActionDeclaration
    public init(owner: AgentID, declaration: ActionDeclaration) {
        self.owner = owner
        self.declaration = declaration
    }
}

/// Immutable module-level schema contract; local declarations confer no execution permission.
public struct AgentFunctionCatalog: Equatable, Sendable {
    public let declarations: [ActionDeclaration]
    public let localTools: [AgentLocalTool]
    /// Translations by language and function path; absent entries keep the declaration's default-language text.
    public let translations: [String: [String: ActionTranslation]]
    public init(
        declarations: [ActionDeclaration], localTools: [AgentLocalTool] = [],
        translations: [String: [String: ActionTranslation]] = [:]
    ) throws {
        let controls = Set(try AssistantControls.all.map(\.declaration.path))
        guard !declarations.isEmpty, declarations.count <= 256, localTools.count <= 128,
            Set(declarations.map(\.path)).count == declarations.count,
            Set(localTools.map { $0.declaration.path }).count == localTools.count,
            Set(declarations.map(\.path)).isDisjoint(with: localTools.map { $0.declaration.path }),
            controls.isDisjoint(with: declarations.map(\.path)),
            controls.isDisjoint(with: localTools.map { $0.declaration.path }),
            localTools.allSatisfy({ ActionIdentifier.validName($0.owner.rawValue) })
        else { throw AgentConfigurationError.invalidField("function declarations") }
        for declaration in declarations { try declaration.validate() }
        for tool in localTools { try tool.declaration.validate() }
        self.declarations = declarations.sorted { $0.path.description < $1.path.description }
        self.localTools = localTools.sorted { $0.declaration.path.description < $1.declaration.path.description }
        self.translations = translations
    }

    func localized(_ declaration: ActionDeclaration, language: String) -> ActionDeclaration {
        translations[language]?[declaration.path.description].map(declaration.localized) ?? declaration
    }

    func validateLocalTool(path: String, callType: String, owner: AgentID?) throws {
        guard let local = localTools.first(where: { $0.declaration.path.description == path }) else { return }
        guard callType == "tool", local.owner == owner else {
            throw AgentConfigurationError.invalidField("local tool ownership: " + path)
        }
    }

    func declaration(path: String, callType: String, owner: AgentID?) throws -> ActionDeclaration? {
        try validateLocalTool(path: path, callType: callType, owner: owner)
        return declarations.first { $0.path.description == path }
            ?? localTools.first { $0.declaration.path.description == path }?.declaration
    }
}

/// Confined, versioned pure assets. Canonical function schemas come from FunctionContracts.
public enum AgentConfigurations {
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var assets: [String: Data] = [:]
        var functions: AgentFunctionCatalog?
        var agents: [String: AgentConfiguration] = [:]
        var skills: [String: Skill] = [:]
        var toolTranslations: [String: [String: ActionTranslation]] = [:]
    }
    private static let cache = Cache()
    /// Install the production projection before loading any Agent or Skill registry.
    /// Identical reinstallation is harmless; replacement cannot mutate cached/in-flight catalogs.
    public static func installDeclarations(
        _ declarations: [ActionDeclaration], localTools: [AgentLocalTool] = [],
        translations: [String: [String: ActionTranslation]] = [:]
    ) throws {
        let catalog = try AgentFunctionCatalog(
            declarations: declarations, localTools: localTools, translations: translations)
        try cache.lock.withLock {
            if let installed = cache.functions {
                guard installed == catalog else {
                    throw AgentConfigurationError.invalidField("catalog already installed")
                }
            } else {
                cache.functions = catalog
            }
        }
    }
    private static func installedCatalog() throws -> AgentFunctionCatalog {
        guard let catalog = cache.lock.withLock({ cache.functions }) else {
            throw AgentConfigurationError.resourceMissing("injected Action declarations")
        }
        return catalog
    }
    enum SkillRoot: String {
        case action = "ActionCall"
        case tool = "ToolCall"

        static func containing(_ path: String) throws -> Self {
            let parts = path.components(separatedBy: "/")
            guard parts.count == 4, parts[0] == "Skills", parts[3] == "Skill.json",
                ActionIdentifier.validName(parts[2]), let root = Self(rawValue: parts[1])
            else { throw AgentConfigurationError.invalidField(path) }
            return root
        }
    }

    private struct ResourceKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public struct Binding: Codable, Sendable, Equatable {
        public let path: String
        public let alias: String
        public let channel: String?

        init(path: String, alias: String, channel: String? = nil) {
            self.path = path
            self.alias = alias
            let canonical = ActionTagRuntime.canonicalChannel(channel)
            self.channel = canonical.isEmpty ? nil : canonical
        }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let keys = try decoder.container(keyedBy: ResourceKey.self).allKeys.map(\.stringValue)
            let allowed =
                Skill.rootKey.flatMap { decoder.userInfo[$0] as? SkillRoot } == .tool
                ? ["path", "alias"] : ["path", "alias", "channel"]
            guard Set(keys).isSubset(of: allowed) else { throw AgentConfigurationError.invalidFormat }
            try self.init(
                path: fields.decode(String.self, forKey: .path),
                alias: fields.decode(String.self, forKey: .alias),
                channel: fields.decodeIfPresent(String.self, forKey: .channel))
        }
    }
    public struct Skill: Codable, Sendable {
        public let version: Int
        public let id: String
        public let revision: Int
        public let owner: String?
        public let dependencies: [String]
        public let functions: [Binding]
        public let useStates: [String]
        public let useInstructions: [String]
        fileprivate static let rootKey = CodingUserInfoKey(rawValue: "packagedSkillRoot")
        enum CodingKeys: String, CodingKey {
            case version, id, revision, owner, dependencies, useStates, useInstructions
            case functions
        }
        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let all = try decoder.container(keyedBy: ResourceKey.self)
            guard
                Set(all.allKeys.map(\.stringValue))
                    .isSubset(
                        of: Set([
                            "version", "id", "revision", "owner", "dependencies", "functions",
                            "useStates", "useInstructions",
                        ]))
            else {
                throw AgentConfigurationError.invalidFormat
            }
            version = try fields.decode(Int.self, forKey: .version)
            id = try fields.decode(String.self, forKey: .id)
            revision = try fields.decode(Int.self, forKey: .revision)
            owner = try fields.contains(.owner) ? fields.decode(String.self, forKey: .owner) : nil
            dependencies = try fields.decode([String].self, forKey: .dependencies)
            functions = try fields.decode([Binding].self, forKey: .functions)
            useStates = try fields.decode([String].self, forKey: .useStates)
            useInstructions = try fields.decode([String].self, forKey: .useInstructions)
            guard version == 5, revision > 0, owner.map({ ActionIdentifier.validName($0) }) ?? true,
                dependencies.count <= 16,
                functions.count <= 128, Set(functions.map(\.path)).count == functions.count,
                useStates.count <= 16, Set(useStates).count == useStates.count,
                useStates.allSatisfy({
                    !$0.isEmpty && $0.utf8.count <= 256 && $0.split(separator: ".").count >= 2 && !$0.hasPrefix(".")
                        && !$0.hasSuffix(".") && !$0.contains("..")
                        && $0.utf8.allSatisfy {
                            (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
                        }
                }),
                useInstructions.count <= 16, Set(useInstructions).count == useInstructions.count,
                useInstructions.allSatisfy({
                    !$0.isEmpty && $0.hasSuffix(".md") && !$0.hasPrefix("/") && !$0.contains("\\")
                        && $0.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                            !$0.isEmpty && $0 != "." && $0 != ".."
                        }
                })
            else { throw AgentConfigurationError.invalidFormat }
        }
    }
    /// Bundled role metadata is separate from the compiled v11 function/communication contract.
    struct Resource: Decodable {
        let version: Int
        let id: String
        let category: AgentCategory
        let communication: CommunicationDeclaration
        /// Base model Skills declared by Assistant and Writer.
        let baseSkills: [String]
        let states: [AgentStateDeclaration]
        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        private enum CodingKeys: String, CodingKey {
            case version, id, category, channels, skills, states
        }
        init(from decoder: any Decoder) throws {
            let all = try decoder.container(keyedBy: Key.self)
            guard
                Set(all.allKeys.map(\.stringValue)).subtracting(["skills"]) == [
                    "version", "id", "category", "channels", "states",
                ]
            else { throw AgentConfigurationError.invalidFormat }
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            version = try fields.decode(Int.self, forKey: .version)
            guard version == 15 else { throw AgentConfigurationError.unsupportedVersion(version) }
            id = try fields.decode(String.self, forKey: .id)
            category = try fields.decode(AgentCategory.self, forKey: .category)
            let role = AgentID(rawValue: id)
            communication = try .init(
                channels: fields.decode([String: AgentChannelBinding].self, forKey: .channels),
                feedback: AgentContracts.localFeedback(for: role), contracts: AgentContracts.communication)
            var required = [ToolCallSignal.contract, ToolExecutionResult.contract]
            if role == .assistant {
                required += [
                    ActionCallSignal.contract, ExecutionResult.contract, ActionControl.contract,
                    ActionExecutionEventSignal.contract,
                ]
            }
            if role != .speechPerception {
                required += [CommunicationContracts.runtimeDelivery, AgentTaskRequest.contract]
            }
            for protocolID in required where communication.sendChannels[protocolID] == nil {
                throw AgentProtocolStartupError(
                    agentID: role, field: "channels." + protocolID,
                    protocolID: protocolID, reason: .missingRequiredProtocol)
            }
            try AgentContracts.validateBundledPeerChannels(communication, role: role)
            if role == .assistant || role == .writer {
                baseSkills = try fields.decode([String].self, forKey: .skills)
            } else {
                baseSkills = try fields.contains(.skills) ? fields.decode([String].self, forKey: .skills) : []
                guard baseSkills.isEmpty else { throw AgentConfigurationError.invalidField("skills: " + id) }
            }
            states = try fields.decode([AgentStateDeclaration].self, forKey: .states)
            _ = try AgentStateSchema(states)
            guard ActionIdentifier.validName(id),
                baseSkills.count <= 16, Set(baseSkills).count == baseSkills.count,
                baseSkills.allSatisfy({ ActionIdentifier.validName($0) })
            else { throw AgentConfigurationError.invalidFormat }
            try communication.validate(contracts: AgentContracts.communication, agentID: .init(rawValue: id))
        }
    }
    static func decodeResource(_ data: Data, expectedID: AgentID) throws -> Resource {
        guard !data.isEmpty, data.count <= 65_536 else { throw AgentConfigurationError.invalidFormat }
        let value = try JSONDecoder().decode(Resource.self, from: data)
        guard value.id == expectedID.rawValue else { throw AgentConfigurationError.identityMismatch }
        return value
    }
    private static func resource(named name: String) throws -> Resource {
        guard let path = try catalog().agents[name] else { throw AgentConfigurationError.resourceMissing(name) }
        return try decodeResource(
            data(path), expectedID: AgentID(rawValue: name.prefix(1).lowercased() + name.dropFirst()))
    }
    public static func publicDescription(named name: String) throws -> String {
        guard let path = try catalog().agents[name] else { throw AgentConfigurationError.resourceMissing(name) }
        let text = try description(beside: path)
        guard text.utf8.count <= 2048 else { throw AgentConfigurationError.invalidField("Agent public description") }
        return text
    }
    /// Descriptions never add a task adapter or grant. Live availability remains State data.
    public static func delegationOverview(
        requester: AgentID, communication: CommunicationDeclaration
    ) throws -> String {
        let templates = try AgentPrompts.agentCatalog()
        var entries: [String] = []
        for name in try catalog().agents.keys.sorted() {
            let value = try resource(named: name)
            guard
                AgentTaskMessaging.permits(
                    target: AgentID(rawValue: value.id), requester: requester, communication: communication)
            else { continue }
            let target = try load(named: name)
            guard target.communication.requests.contains(AgentTaskRequest.contract) else {
                throw CommunicationError.unsupportedContract
            }
            entries.append(
                try templates.render(
                    "entry",
                    variables: [
                        "id": value.id,
                        "description": publicDescription(named: name),
                    ]))
        }
        let result = entries.joined(separator: "\n")
        guard result.utf8.count <= 8192 else { throw AgentConfigurationError.invalidField("Agent discovery capacity") }
        return result
    }
    private struct Catalog: Decodable {
        let version: Int
        let agents: [String: String]
        let skills: [String: String]
    }
    private static func catalog() throws -> Catalog {
        let value = try JSONDecoder().decode(Catalog.self, from: data("Catalog.json"))
        guard value.version == 1, value.agents.count <= 32, value.skills.count <= 64 else {
            throw AgentConfigurationError.invalidFormat
        }
        return value
    }
    static func resourceRoot(in bundle: Bundle) throws -> URL {
        guard let catalog = bundle.url(forResource: "Catalog", withExtension: "json") else {
            throw AgentConfigurationError.resourceMissing("Catalog.json")
        }
        return catalog.deletingLastPathComponent()
    }
    static func readAsset(_ path: String) throws -> Data {
        guard !path.hasPrefix("/"), !path.contains("\\"),
            path.split(separator: "/").allSatisfy({ $0 != ".." && $0 != "." })
        else { throw AgentConfigurationError.resourceMissing(path) }
        let root = try resourceRoot(in: Bundle.module)
        let file = try FileHandle(forReadingFrom: root.appendingPathComponent(path))
        defer { try? file.close() }
        let data = try file.read(upToCount: 65_537) ?? Data()
        guard data.count <= 65_536 else { throw AgentConfigurationError.invalidFormat }
        return data
    }
    static func data(_ path: String) throws -> Data {
        if let cached = cache.lock.withLock({ cache.assets[path] }) { return cached }
        let data = try readAsset(path)
        try cache.lock.withLock {
            guard cache.assets.count < 256 || cache.assets[path] != nil else {
                throw AgentConfigurationError.invalidFormat
            }
            cache.assets[path] = data
        }
        return data
    }
    public static func all() throws -> [AgentConfiguration] {
        let configurations = try catalog().agents.keys.sorted().map { try load(named: $0) }
        for configuration in configurations { try AgentContracts.validateProtocols(configuration) }
        return configurations
    }
    public static func skill(_ id: String) throws -> Skill {
        guard let path = try catalog().skills[id] else { throw AgentConfigurationError.resourceMissing(id) }
        return try skill(id, from: SkillRoot.containing(path))
    }

    static func skill(_ id: String, from root: SkillRoot) throws -> Skill {
        guard let path = try catalog().skills[id], try SkillRoot.containing(path) == root else {
            throw AgentConfigurationError.resourceMissing(id)
        }
        if let cached = cache.lock.withLock({ cache.skills[id] }) { return cached }
        let value = try decodeSkill(data(path), from: root)
        guard value.id == id, root == .tool ? value.owner == AgentID.writer.rawValue : value.owner == nil else {
            throw AgentConfigurationError.invalidFormat
        }
        let functions = try installedCatalog()
        for binding in value.functions {
            guard binding.channel.map({ ActionIdentifier.validName($0) }) ?? true else {
                throw AgentConfigurationError.invalidField(binding.path)
            }
            try functions.validateLocalTool(
                path: binding.path, callType: root == .action ? "action" : "tool",
                owner: value.owner.map(AgentID.init(rawValue:)))
        }
        cache.lock.withLock { cache.skills[id] = value }
        return value
    }
    static func decodeSkill(_ data: Data, from root: SkillRoot) throws -> Skill {
        guard let key = Skill.rootKey else { throw AgentConfigurationError.invalidFormat }
        let decoder = JSONDecoder()
        decoder.userInfo[key] = root
        return try decoder.decode(Skill.self, from: data)
    }

    /// Independent catalogs for implementation coverage; Skills need not all compose together.
    public static func skillRegistries() throws -> [CapabilityRegistry] {
        try catalog().skills.sorted { $0.key < $1.key }.map { id, path in
            let root = try SkillRoot.containing(path)
            let owner: AgentID? = root == .tool ? .writer : nil
            let expanded = try AgentSkillLoader.expand([id], owner: owner)
            return try registry(AgentSkillLoader.bindings(expanded, owner: owner), root: root, owner: owner)
        }
    }
    public static func baseSkills(named name: String) throws -> [String] {
        try resource(named: name).baseSkills
    }
    /// Declared preset variables of an Agent, validated at load time.
    public static func stateSchema(named name: String) throws -> AgentStateSchema {
        try AgentStateSchema(resource(named: name).states)
    }
    public static func skillInstructions(_ id: String) throws -> String {
        guard let path = try catalog().skills[id] else { throw AgentConfigurationError.resourceMissing(id) }
        let root = String(path.dropLast("Skill.json".count))
        return try skill(id).useInstructions.map { try AgentPrompts.shared.render(root + $0) }.joined(separator: "\n\n")
    }
    public static func skillOverview() throws -> String {
        let templates = try AgentPrompts.skillCatalog()
        let skills = try catalog().skills.filter { try SkillRoot.containing($0.value) == .action }
            .keys.sorted().map { try skill($0, from: .action) }
        let overhead = try skills.reduce(max(0, skills.count - 1)) { bytes, skill in
            try bytes + templates.render("entry", variables: ["id": skill.id, "description": ""]).utf8.count
        }
        guard overhead <= 4096 else { throw AgentConfigurationError.invalidField("Skill discovery capacity") }
        let perDescription = (4096 - overhead) / max(1, skills.count)
        let result = try skills.map { skill in
            var description = ""
            for character in try skillDescription(skill.id) {
                guard description.utf8.count + String(character).utf8.count <= perDescription else { break }
                description.append(character)
            }
            return try templates.render("entry", variables: ["id": skill.id, "description": description])
        }.joined(separator: "\n")
        guard result.utf8.count <= 4096 else { throw AgentConfigurationError.invalidField("Skill discovery capacity") }
        return result
    }
    static func skillDescription(_ id: String) throws -> String {
        guard let path = try catalog().skills[id] else { throw AgentConfigurationError.resourceMissing(id) }
        return try description(beside: path)
    }
    private static func description(beside configuration: String) throws -> String {
        let path = (configuration as NSString).deletingLastPathComponent + "/Description.md"
        let text = try AgentPrompts.shared.render(path).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AgentConfigurationError.invalidField(path) }
        return text
    }
    static func localizedStateMeaning(agent name: String, state: String, default source: String) throws -> String {
        guard let path = try catalog().agents[name] else { return source }
        return try AgentPrompts.shared.translation(of: path, "state." + state) ?? source
    }
    public static func identityInstructions(named name: String, variables: [String: String] = [:]) throws -> String {
        guard let path = try catalog().agents[name] else { throw AgentConfigurationError.resourceMissing(name) }
        return try AgentPrompts.shared.render(
            String(path.dropLast("Agent.json".count)) + "Instructions.md", variables: variables)
    }
    static func promptPath(named name: String) throws -> String {
        guard let path = try catalog().agents[name] else { throw AgentConfigurationError.resourceMissing(name) }
        return String(path.dropLast("Agent.json".count)) + "Prompts.json"
    }
    public static func load(named name: String) throws -> AgentConfiguration {
        if let cached = cache.lock.withLock({ cache.agents[name] }) { return cached }
        guard let path = try catalog().agents[name] else { throw AgentConfigurationError.resourceMissing(name) }
        let metadata = try resource(named: name)
        guard var root = try JSONSerialization.jsonObject(with: data(path)) as? [String: Any] else {
            throw AgentConfigurationError.invalidFormat
        }
        root.removeValue(forKey: "skills")
        root.removeValue(forKey: "states")
        root["version"] = 11
        if metadata.baseSkills.isEmpty {
            root["actions"] = [String: [[String: Any]]]()
            root["tools"] = []
        } else {
            let owner = AgentID(rawValue: metadata.id)
            let expanded = try AgentSkillLoader.expand(metadata.baseSkills, owner: owner)
            let generated = try declaration(
                AgentSkillLoader.bindings(expanded, owner: owner), root: owner == .writer ? .tool : .action,
                owner: owner)
            root["actions"] = generated.actions
            root["tools"] = generated.tools
        }
        let configuration = try AgentConfiguration(
            contracts: AgentContracts.communication,
            localFeedback: AgentContracts.localFeedback(for: .init(rawValue: metadata.id)),
            data: JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]))
        cache.lock.withLock { cache.agents[name] = configuration }
        return configuration
    }
    static func registry(_ bindings: [Binding], root protocolRoot: SkillRoot = .action, owner: AgentID? = nil) throws
        -> CapabilityRegistry
    {
        let d = try declaration(bindings, root: protocolRoot, owner: owner, localize: true)
        let root: [String: Any] = [
            "version": 11, "id": "catalog", "category": "perception", "actions": d.actions, "tools": d.tools,
            "channels": [String: Any](),
        ]
        let configuration = try AgentConfiguration(data: JSONSerialization.data(withJSONObject: root))
        return configuration.capabilities
    }
    private static func declaration(
        _ bindings: [Binding], root: SkillRoot, owner: AgentID? = nil, localize: Bool = false
    ) throws -> (
        actions: [String: [[String: Any]]], tools: [[String: Any]]
    ) {
        guard bindings.count <= 128, Set(bindings.map(\.path)).count == bindings.count else {
            throw GenerationError.duplicateAlias
        }
        let functions = try installedCatalog()
        let language = localize ? AgentPrompts.language : "en"
        func resolve(_ binding: Binding, callType: String) throws -> ActionDeclaration {
            guard let canonical = try functions.declaration(path: binding.path, callType: callType, owner: owner)
            else { throw AgentConfigurationError.invalidField(binding.path) }
            return try localized(canonical, language: language, in: functions)
        }

        switch root {
        case .action:
            // Natural-text playback and captions use these fixed lanes.
            var actions: [String: [[String: Any]]] = bindings.isEmpty ? [:] : ["Speech": [], "Caption": []]
            for binding in bindings {
                let declaration = try resolve(binding, callType: "action")
                let channel = binding.channel ?? ActionTagRuntime.sourceMain
                actions[channel, default: []].append(try declaration.actionObject(alias: binding.alias))
            }
            return (actions, [])
        case .tool:
            let tools: [[String: Any]] = try bindings.map { binding in
                guard binding.channel == nil else { throw AgentConfigurationError.invalidField(binding.path) }
                let declaration = try resolve(binding, callType: "tool")
                let definition = try declaration.actionObject(alias: binding.alias)
                return [
                    "path": definition["path"] ?? [:],
                    "definition": [
                        "type": "function",
                        "function": [
                            "name": binding.alias, "description": definition["doc"] ?? "",
                            "parameters": declaration.nativeSchema,
                        ],
                    ],
                ]
            }
            return ([:], tools)
        }
    }

    /// Action text comes from the injected catalog; Agent-owned local tools carry their translations as resources.
    static func localized(_ declaration: ActionDeclaration, language: String, in catalog: AgentFunctionCatalog) throws
        -> ActionDeclaration
    {
        guard language != "en" else { return declaration }
        if let translated = catalog.translations[language]?[declaration.path.description] {
            return declaration.localized(translated)
        }
        let tools = try toolTranslations(language: language)
        return tools[declaration.path.description].map(declaration.localized) ?? declaration
    }

    private static func toolTranslations(language: String) throws -> [String: ActionTranslation] {
        if let value = cache.lock.withLock({ cache.toolTranslations[language] }) { return value }
        struct File: Decodable { let entries: [String: ActionTranslation] }
        var result: [String: ActionTranslation] = [:]
        do {
            for owner in ["Writer"] {
                let file = try JSONDecoder().decode(
                    File.self, from: data("Agents/\(owner)/Tools.\(language).json"))
                for (title, translation) in file.entries { result["Agent.\(owner).\(title)"] = translation }
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { result = [:] }
        cache.lock.withLock { cache.toolTranslations[language] = result }
        return result
    }
}
