import FunctionContracts

/// A source-built app publishes metadata without constructing its runtime services.
protocol CompiledActionApp: Sendable {
    static var id: String { get }
    static var summary: String { get }
    static var returningTools: ReturningTools { get }
    static var requiredModules: Set<String> { get }
    static var nodeDefinition: ActionNodeDefinition { get }
    static var childDefinitions: [ActionNodeDefinition] { get }
}

/// An indexed App with no dedicated host wiring constructs its owners locally.
protocol SelfContainedActionApp: CompiledActionApp, CapabilityModule {
    static func modules() -> [Self]
}

/// Optional long-lived work contributed by the same instance as its Action handlers.
struct ActionAppLifetime: Sendable {
    let worker: (@Sendable () async -> Void)?
    let shutdown: @MainActor @Sendable () async throws -> Void
}

protocol ActionAppLifetimeProviding: CapabilityModule {
    var appLifetime: ActionAppLifetime? { get }
}

/// Each connected factory may bind only instances of its own compiled App.
struct ActionAppBinding {
    let app: any CompiledActionApp.Type
    let modules: [any CapabilityModule]
    #if os(iOS)
        private(set) var surfaceInstaller: (@MainActor (AppSurfaceInstallation) throws -> Void)?

        func installingSurfaces(_ install: @escaping @MainActor (AppSurfaceInstallation) throws -> Void) -> Self {
            guard !modules.isEmpty else { return self }
            var binding = self
            binding.surfaceInstaller = install
            return binding
        }
    #endif

    init<App: CompiledActionApp & CapabilityModule>(_ app: App.Type, _ modules: [App]) {
        self.app = app
        self.modules = modules
    }
}

/// Public catalog information for discovery and scoped instruction lookup.
public struct ActionAppDescription: Sendable {
    public let id: String
    public let summary: String
    public let actions: [ActionDeclaration]
}

public enum CapabilityModules {
    public static let apps = CompiledAppIndex.apps.map {
        ActionAppDescription(id: $0.id, summary: $0.summary, actions: $0.actions)
    }
    public static let declarations = SystemActionApp.commands + apps.flatMap(\.actions)

    /// Exact app or module workflow, falling back to the default language.
    public static func instructions(for path: String, language: String = "en") -> String? {
        let variants = CompiledAppIndex.instructions[path]
        return variants?[language] ?? variants?["en"]
    }

    static func install(
        _ bindings: [ActionAppBinding], apps: [any CompiledActionApp.Type] = CompiledAppIndex.apps
    ) throws -> [any CapabilityModule] {
        var prepared: [ObjectIdentifier: ActionAppBinding] = [:]
        for binding in bindings {
            guard prepared.updateValue(binding, forKey: ObjectIdentifier(binding.app)) == nil else {
                throw ActionCapabilityError.invalidNode(binding.app.id)
            }
        }
        var modules: [any CapabilityModule] = []
        for app in apps {
            if let binding = prepared.removeValue(forKey: ObjectIdentifier(app)) {
                modules += binding.modules
            } else if let local = app as? any SelfContainedActionApp.Type {
                modules += local.modules()
            } else {
                throw ActionCapabilityError.invalidNode(app.id)
            }
        }
        if let unused = prepared.values.first { throw ActionCapabilityError.invalidNode(unused.app.id) }
        return modules
    }
}

extension CompiledActionApp {
    static var returningTools: ReturningTools { .only([]) }
    static var id: String { nodeDefinition.path }
    static var summary: String { nodeDefinition.summaries["en"] ?? id }
    static var actions: [ActionDeclaration] { ([nodeDefinition] + childDefinitions).flatMap { $0.declarations() } }
    static var requiredModules: Set<String> { [] }
}

extension CapabilityModules {
    /// Reflect only public declarations that have a handler in this host.
    public static func tree(for assembly: BehaviorAssembly, requiredApps: Set<String> = []) throws
        -> ActionCapabilityNode
    {
        var identities: Set<String> = [SystemActionApp.id]
        let eventsByApp = Dictionary(grouping: assembly.nodeEvents, by: { $0.path.domain })
        let statesByApp = Dictionary(grouping: assembly.appStates, by: { $0.declaration.path.domain })
        var installedDeclarations: [ActionDeclaration] = []
        let children = try CompiledAppIndex.apps.compactMap { app -> ActionCapabilityNode? in
            let id = app.id
            let root = app.nodeDefinition
            let nodes = [root] + app.childDefinitions
            let declarations = nodes.flatMap { $0.declarations() }
            guard ActionIdentifier.validName(id, allowDots: false), identities.insert(id).inserted,
                declarations.allSatisfy({ $0.path.domain == id })
            else { throw ActionCapabilityError.invalidNode(id) }
            let actions: [ActionDeclaration] = declarations.compactMap { source in
                guard let declaration = assembly.functions.find(source.path)?.declaration else { return nil }
                if case nil = declaration.route {
                    return declaration.routed(.scheduled)
                }
                return declaration
            }
            installedDeclarations.append(contentsOf: actions)
            var docs: [String: [String: String]] = [:]
            var descriptions: [String: [String: String]] = [:]
            for node in nodes {
                guard node.path == id || node.path.hasPrefix(id + "."),
                    docs[node.path] == nil, node.summaries["en"] != nil
                else { throw ActionCapabilityError.invalidNode(node.path) }
                docs[node.path] = node.summaries
                descriptions[node.path] = node.descriptions
            }
            let states = statesByApp[id] ?? []
            let events = eventsByApp[id] ?? []
            for address in actions.map(\.path) + states.map(\.declaration.path) + events.map(\.path) {
                let owner = address.module.isEmpty ? id : id + "." + address.module
                guard docs[owner] != nil else { throw ActionCapabilityError.invalidNode(owner) }
            }
            let modules = try ActionCapabilityNode.modules(
                for: id, actions: actions, states: states, events: events,
                localizedSummaries: docs, descriptions: descriptions, instructions: CompiledAppIndex.instructions)
            guard !modules.isEmpty || !events.isEmpty else { return nil }
            return try ActionCapabilityNode(
                path: id, summary: app.summary, localizedSummaries: root.summaries,
                descriptions: root.descriptions, events: events.filter { $0.path.module.isEmpty },
                instructions: CompiledAppIndex.instructions[id] ?? [:], children: modules,
                requiredChildren: app.requiredModules)
        }
        for domain in eventsByApp.keys where !domain.isEmpty && !identities.contains(domain) {
            throw ActionCapabilityError.invalidNode(domain)
        }
        guard SystemActions.nodeDefinition.summaries["en"] != nil else {
            throw ActionCapabilityError.invalidNode("System")
        }
        let scheduled = SystemActionApp.commands.compactMap { assembly.functions.find($0.path)?.declaration }
        let rootActions = (SystemActionApp.contextCommands + scheduled).sorted {
            $0.path.description < $1.path.description
        }
        let globalStateProjection = SystemActionApp.globalStateProjection
        let rootStates = SystemActions().nodeStates.filter {
            $0.declaration.path != globalStateProjection.declaration.path
        }
        return try ActionCapabilityNode(
            path: "", summary: SystemActionApp.summary, localizedSummaries: SystemActions.nodeDefinition.summaries,
            descriptions: SystemActions.nodeDefinition.descriptions,
            actions: rootActions, states: rootStates, events: eventsByApp[""] ?? [],
            instructions: CompiledAppIndex.instructions[""] ?? [:], children: children,
            requiredChildren: requiredApps, globalStateProjection: globalStateProjection,
            actionTranslations: try ActionLocalization.translations(for: installedDeclarations + rootActions))
    }

}
