import ExecutionRuntime
import Foundation
import FunctionContracts

/// Registration/runtime policy wraps a callable function; it is never business implementation metadata.
public struct ActionBinding: Sendable {
    public typealias ExecutionPolicy = ActionExecutionDescriptor.ExecutionPolicy
    public typealias CallProtocol = ActionExecutionDescriptor.CallProtocol
    public typealias DirectResultPolicy = ActionExecutionDescriptor.DirectResultPolicy
    public typealias Kind = ActionFunction.Kind
    public let function: ActionFunction
    public let protocols: Set<CallProtocol>
    public let executionPolicy: ExecutionPolicy
    public let directResultPolicy: DirectResultPolicy
    public var path: ActionIdentifier { function.path }
    public var displayName: String { function.displayName }
    public var kind: Kind { function.kind }
    public func requiredResources(for call: FunctionRequest) throws -> Set<ActionResource> {
        try function.requiredResources(for: call)
    }
    public init(
        function: ActionFunction, protocols: Set<CallProtocol> = [.action],
        executionPolicy: ExecutionPolicy = .scheduled,
        directResultPolicy: DirectResultPolicy = .completionOnly
    ) {
        self.function = function
        self.protocols = protocols
        self.executionPolicy = executionPolicy
        self.directResultPolicy = directResultPolicy
    }
    /// Group protocol-disjoint bindings without applying business routing policy.
    public static func grouped(_ bindings: [Self]) throws -> [ActionIdentifier: [Self]] {
        var grouped: [ActionIdentifier: [Self]] = [:]
        for binding in bindings {
            try binding.validate()
            guard
                grouped[binding.path, default: []].allSatisfy({
                    $0.protocols.isDisjoint(with: binding.protocols)
                })
            else { throw ActionExecutionError.duplicateDefinition(binding.path) }
            grouped[binding.path, default: []].append(binding)
        }
        return grouped
    }

    public var descriptor: ActionExecutionDescriptor {
        .init(
            path: path, declaration: function.declaration,
            displayName: displayName, kind: kind, protocols: protocols,
            executionPolicy: executionPolicy, directResultPolicy: directResultPolicy,
            controlCapabilities: function.controlCapabilities)
    }

    public func validate() throws {
        try function.validate()
        guard !protocols.isEmpty else { throw ActionExecutionError.invalidDefinition(path) }
    }
    public func exposed(as protocols: Set<CallProtocol>, resultPolicy: DirectResultPolicy? = nil) -> Self {
        .init(
            function: function, protocols: protocols, executionPolicy: executionPolicy,
            directResultPolicy: resultPolicy ?? directResultPolicy)
    }
}
