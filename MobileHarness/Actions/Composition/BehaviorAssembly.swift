import CallRuntime
import ExecutionRuntime
import FunctionContracts

/// Pure behavior assembly. Device creation and runtime lifetime stay with the host.
public struct BehaviorAssembly: Sendable {
    public let bindings: [ActionBinding]
    public let functions: FunctionRegistry
    public let nodeEvents: [BoundNodeEvent]
    public let appStates: [BoundAppState]
    let appLifetimes: [ActionAppLifetime]

    public init(capabilityModules: [any CapabilityModule], rootFunctions: [ActionFunction] = []) throws {
        let catalog = try CapabilityCatalog(modules: capabilityModules, rootFunctions: rootFunctions)
        functions = try FunctionRegistry(definitions: catalog.definitions)
        let routes = try catalog.definitions.map(BehaviorProtocolBindings.bind)
        bindings =
            routes.map {
                ActionBinding(function: $0.function, directResultPolicy: $0.directResultPolicy)
            } + routes.map { $0.exposed(as: [.tool]) }
        appStates = catalog.appStates
        nodeEvents = catalog.nodeEvents
        appLifetimes = capabilityModules.compactMap { ($0 as? any ActionAppLifetimeProviding)?.appLifetime }
    }

    /// Assemblies can be reused. Bind the System writers to the same installation as their reader.
    func installedBindings(system: SystemActions) -> [ActionBinding] {
        let writers = system.nodeFunctions.filter {
            $0.path == SystemActions.setDeclaration.path || $0.path == SystemActions.unsetDeclaration.path
        }
        return bindings.map { binding in
            guard binding.path.domain.isEmpty, let writer = writers.first(where: { $0.path == binding.path }) else {
                return binding
            }
            return ActionBinding(
                function: writer, protocols: binding.protocols, executionPolicy: binding.executionPolicy,
                directResultPolicy: binding.directResultPolicy)
        }
    }

    package init(bindings: [ActionBinding], functions: FunctionRegistry, appStates: [BoundAppState]) throws {
        self.functions = functions
        self.bindings = try bindings.map {
            ActionBinding(
                function: try functions.definition(for: $0.path), protocols: $0.protocols,
                executionPolicy: $0.executionPolicy, directResultPolicy: $0.directResultPolicy)
        }
        _ = try ActionBinding.grouped(self.bindings)
        self.appStates = appStates
        nodeEvents = []
        appLifetimes = []
    }
}

/// Both call routes are available for each installed function. Tool feedback policy is independent of routing.
public struct BehaviorProtocolBindings {
    public static func bind(_ function: ActionFunction) throws -> ActionBinding {
        let binding = ActionBinding(
            function: function, protocols: [.action, .tool], executionPolicy: .direct,
            directResultPolicy: toolResultPolicy(for: function.path))
        try binding.validate()
        return binding
    }

    private static let returningTools = Dictionary(
        CompiledAppIndex.apps.map { ($0.id, $0.returningTools) }, uniquingKeysWith: { first, _ in first })

    private static func toolResultPolicy(for path: ActionIdentifier) -> ActionBinding.DirectResultPolicy {
        returningTools[path.domain]?.contains(path.function) == true
            ? .returning : .completionOnly
    }
}

enum ReturningTools {
    case all
    case only(Set<String>)
    case except(Set<String>)

    func contains(_ member: String) -> Bool {
        switch self {
        case .all: true
        case .only(let members): members.contains(member)
        case .except(let members): !members.contains(member)
        }
    }
}
