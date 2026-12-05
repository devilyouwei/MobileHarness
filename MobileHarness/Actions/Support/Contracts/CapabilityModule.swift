/// Business functions and optional read-only state share the same runtime owner.
public protocol CapabilityModule: Sendable {
    var definitions: [ActionFunction] { get }
    var appStates: [BoundAppState] { get }
}

extension CapabilityModule {
    public var appStates: [BoundAppState] { [] }
}

/// Freeze intrinsic metadata before a host chooses registration protocols.
public struct CapabilityCatalog: CapabilityModule {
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
        for module in modules {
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
        appStates = states
        definitions = collected
    }
}
