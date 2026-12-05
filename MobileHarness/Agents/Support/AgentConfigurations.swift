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
        guard !declarations.isEmpty, declarations.count <= 256, localTools.count <= 128,
            Set(declarations.map(\.path)).count == declarations.count,
            Set(localTools.map { $0.declaration.path }).count == localTools.count,
            Set(declarations.map(\.path)).isDisjoint(with: localTools.map { $0.declaration.path }),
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
        var toolTranslations: [String: [String: ActionTranslation]] = [:]
    }
    private static let cache = Cache()
    /// Install the production projection before projecting a role's execution registry.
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
    enum InvocationStyle { case action, tool }

    struct Binding: Sendable {
        let path: String
        let alias: String

    }

    struct AppAccess: Decodable, Equatable, Sendable {
        let startup: [String]

        init(startup: [String]) { self.startup = startup }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: Resource.Key.self)
            guard Set(fields.allKeys.map(\.stringValue)) == ["startup"],
                let key = Resource.Key(stringValue: "startup")
            else { throw AgentConfigurationError.invalidField("actions") }
            startup = try fields.decode([String].self, forKey: key)
            guard startup.count <= 128, Set(startup).count == startup.count,
                startup.allSatisfy({ ActionIdentifier(path: $0) != nil })
            else { throw AgentConfigurationError.invalidField("actions.startup") }
        }
    }

    static func appAccess(named role: String) throws -> AppAccess {
        try resource(named: role).actions
    }

    /// Role-owned metadata is validated before registering a communication endpoint.
    struct Resource: Decodable {
        let version: Int
        let id: String
        let category: AgentCategory
        let communication: CommunicationDeclaration
        let actions: AppAccess
        fileprivate struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        private enum CodingKeys: String, CodingKey {
            case version, id, category, channels, actions
        }
        init(from decoder: any Decoder) throws {
            let all = try decoder.container(keyedBy: Key.self)
            guard
                Set(all.allKeys.map(\.stringValue)) == [
                    "version", "id", "category", "channels", "actions",
                ]
            else { throw AgentConfigurationError.invalidFormat }
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            version = try fields.decode(Int.self, forKey: .version)
            guard version == 17 else { throw AgentConfigurationError.unsupportedVersion(version) }
            id = try fields.decode(String.self, forKey: .id)
            category = try fields.decode(AgentCategory.self, forKey: .category)
            let role = AgentID(rawValue: id)
            communication = try .init(
                channels: fields.decode([String: AgentChannelBinding].self, forKey: .channels),
                contracts: AgentContracts.communication)
            try AgentContracts.validateBundledPeerChannels(communication, role: role)
            actions = try fields.decode(AppAccess.self, forKey: .actions)
            guard ActionIdentifier.validName(id) else { throw AgentConfigurationError.invalidFormat }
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
        return try decodeResource(
            data(roleAsset(name, "Agent.json")),
            expectedID: AgentID(rawValue: name.prefix(1).lowercased() + name.dropFirst()))
    }
    public static func publicDescription(named name: String) throws -> String {
        let path = try roleAsset(name, "Description.md")
        let text = try AgentPrompts.shared.render(path).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 2048 else {
            throw AgentConfigurationError.invalidField("Agent public description: " + name)
        }
        return text
    }
    private static let bundledRoleNames = Result { try discoverRoleNames(in: Bundle.module) }

    static func installedRoleNames() throws -> [String] { try bundledRoleNames.get() }

    static func discoverRoleNames(in bundle: Bundle) throws -> [String] {
        let root = try resourceRoot(in: bundle)
        let packages = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "bundle" }
        guard !packages.isEmpty, packages.count <= 32 else {
            throw AgentConfigurationError.invalidField("role packages")
        }
        return try packages.map { package in
            let name = package.deletingPathExtension().lastPathComponent
            var isDirectory: ObjCBool = false
            let configuration = package.appendingPathComponent("Agent.json")
            guard ActionIdentifier.validName(name, allowDots: false),
                FileManager.default.fileExists(atPath: configuration.path, isDirectory: &isDirectory),
                !isDirectory.boolValue
            else { throw AgentConfigurationError.invalidField("role package: " + name) }
            return name
        }.sorted()
    }

    static func roleAsset(_ role: String, _ file: String) throws -> String {
        guard try installedRoleNames().contains(role) else {
            throw AgentConfigurationError.resourceMissing(role)
        }
        return role + ".bundle/" + file
    }

    private static func resourceRoot(in bundle: Bundle) throws -> URL {
        guard let root = bundle.resourceURL else { throw AgentConfigurationError.resourceMissing("role packages") }
        return root
    }
    static func assetURL(_ path: String) throws -> URL {
        guard !path.isEmpty, !path.contains("\\"),
            path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." })
        else { throw AgentConfigurationError.resourceMissing(path) }
        return try resourceRoot(in: Bundle.module).appendingPathComponent(path)
    }
    static func readAsset(_ path: String) throws -> Data {
        let file = try FileHandle(forReadingFrom: assetURL(path))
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
        let configurations = try installedRoleNames().map { try load(named: $0) }
        for configuration in configurations { try AgentContracts.validateProtocols(configuration) }
        return configurations
    }
    public static func identityInstructions(named name: String, variables: [String: String] = [:]) throws -> String {
        try AgentPrompts.shared.render(roleAsset(name, "Instructions.md"), variables: variables)
    }
    public static func load(named name: String) throws -> AgentConfiguration {
        if let cached = cache.lock.withLock({ cache.agents[name] }) { return cached }
        let metadata = try resource(named: name)
        let configuration = try AgentConfiguration(
            version: metadata.version, communication: metadata.communication, agentID: .init(rawValue: metadata.id),
            category: metadata.category, capabilities: CapabilityRegistry(),
            executionFeedback: Set(AgentContracts.localFeedback(for: .init(rawValue: metadata.id))))
        cache.lock.withLock { cache.agents[name] = configuration }
        return configuration
    }
    static func registry(_ bindings: [Binding], root protocolRoot: InvocationStyle = .action, owner: AgentID? = nil)
        throws
        -> CapabilityRegistry
    {
        let catalog = try installedCatalog()
        var actions: [ActionRegistration] = []
        var tools: [ToolRegistration] = []
        for binding in bindings {
            let type = protocolRoot == .action ? "action" : "tool"
            guard let source = try catalog.declaration(path: binding.path, callType: type, owner: owner) else {
                throw AgentConfigurationError.invalidField(binding.path)
            }
            let declaration = try localized(source, language: AgentPrompts.language, in: catalog)
            switch protocolRoot {
            case .action:
                actions.append(
                    ActionRegistration(alias: binding.alias, declaration: declaration))
            case .tool:
                tools.append(ToolRegistration(alias: binding.alias, declaration: declaration))
            }
        }
        return try CapabilityRegistry(actions: actions, tools: tools)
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
                    File.self, from: data(roleAsset(owner, "Tools.\(language).json")))
                for (title, translation) in file.entries { result["Agent.\(owner).\(title)"] = translation }
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { result = [:] }
        cache.lock.withLock { cache.toolTranslations[language] = result }
        return result
    }
}
