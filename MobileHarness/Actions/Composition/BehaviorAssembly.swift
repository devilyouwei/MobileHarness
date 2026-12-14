import CallRuntime
import ExecutionRuntime
import FunctionContracts

/// Pure behavior assembly. Device creation and runtime lifetime stay with the host.
public struct BehaviorAssembly: Sendable {
    public let bindings: [ActionBinding]
    public let functions: FunctionRegistry
    public private(set) var nodeEvents: [BoundNodeEvent] = []
    public let appStates: [BoundAppState]
    private(set) var appLifetimes: [ActionAppLifetime] = []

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

    package init(bindings: [ActionBinding], functions: FunctionRegistry, appStates: [BoundAppState]) throws {
        self.functions = functions
        self.bindings = try bindings.map {
            ActionBinding(
                function: try functions.definition(for: $0.path), protocols: $0.protocols,
                executionPolicy: $0.executionPolicy, directResultPolicy: $0.directResultPolicy)
        }
        _ = try ActionBinding.grouped(self.bindings)
        self.appStates = appStates
    }
}
