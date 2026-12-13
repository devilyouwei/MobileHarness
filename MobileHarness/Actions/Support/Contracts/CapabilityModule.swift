/// Business functions and optional read-only state share the same runtime owner.
public protocol CapabilityModule: Sendable {
    var definitions: [ActionFunction] { get }
    var appEvents: [BoundNodeEvent] { get }
    var nodeEvents: [BoundNodeEvent] { get }
    var appStates: [BoundAppState] { get }
}

extension CapabilityModule {
    public var appEvents: [BoundNodeEvent] { nodeEvents }
    public var nodeEvents: [BoundNodeEvent] { [] }
    public var appStates: [BoundAppState] { [] }
}

/// Freeze intrinsic metadata before a host chooses registration protocols.
public struct CapabilityCatalog: CapabilityModule {
    public let nodeEvents: [BoundNodeEvent]
    public let appStates: [BoundAppState]
    public let definitions: [ActionFunction]
    public init(modules: [any CapabilityModule], rootFunctions: [ActionFunction] = []) throws {
        guard modules.count <= FunctionContractLimits.catalogModules else {
            throw ActionExecutionError.definitionCapacityExceeded
        }
        guard rootFunctions.count <= FunctionContractLimits.catalogFunctions else {
            throw ActionExecutionError.definitionCapacityExceeded
        }
        var collected = rootFunctions
        var paths: Set<ActionIdentifier> = []
        for function in rootFunctions {
            try function.validate()
            guard paths.insert(function.path).inserted else {
                throw ActionExecutionError.duplicateDefinition(function.path)
            }
        }
        var states: [BoundAppState] = []
        var statePaths: Set<ActionIdentifier> = []
        var events: [BoundNodeEvent] = []
        var eventPaths = Set<ActionIdentifier>()
        for module in modules {
            let sources = module.appEvents
            guard sources.count <= FunctionContractLimits.catalogFunctions - events.count else {
                throw ActionExecutionError.definitionCapacityExceeded
            }
            for source in sources {
                try source.validate()
                guard eventPaths.insert(source.path).inserted else {
                    throw ActionExecutionError.duplicateDefinition(source.path)
                }
            }
            events += sources
            let readers = module.appStates
            guard readers.count <= FunctionContractLimits.catalogFunctions - states.count else {
                throw ActionExecutionError.definitionCapacityExceeded
            }
            for reader in readers {
                let path = reader.declaration.path
                guard path.isValid else { throw ActionExecutionError.invalidDefinition(path) }
                guard statePaths.insert(path).inserted else { throw ActionExecutionError.duplicateDefinition(path) }
            }
            states += readers
            let entries = module.definitions
            guard entries.count <= FunctionContractLimits.catalogFunctions - collected.count else {
                throw ActionExecutionError.definitionCapacityExceeded
            }
            for function in entries {
                try function.validate()
                guard paths.insert(function.path).inserted else {
                    throw ActionExecutionError.duplicateDefinition(function.path)
                }
                collected.append(function)
            }
        }
        nodeEvents = events
        appStates = states
        definitions = collected
    }
}
