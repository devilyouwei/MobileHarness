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
    public var completion: String { function.completion }
    public var resources: Set<ActionResource> { function.resources }
    public var timeout: Duration { function.timeout }
    public var handler: ActionCompletionHandler { function.handler }
    public var dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? {
        function.dynamicTimeout
    }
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
    public init(
        path: ActionIdentifier, displayName: String, kind: Kind, completion: String,
        protocols: Set<CallProtocol> = [.action], executionPolicy: ExecutionPolicy = .scheduled,
        directResultPolicy: DirectResultPolicy = .completionOnly,
        resources: Set<ActionResource> = [], timeout: Duration? = nil,
        resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
        dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil,
        handler: @escaping ActionHandler
    ) {
        self.init(
            path: path, displayName: displayName, kind: kind, completion: completion,
            protocols: protocols, executionPolicy: executionPolicy,
            directResultPolicy: directResultPolicy, resources: resources,
            timeout: timeout,
            resolvingResources: resolvingResources, dynamicTimeout: dynamicTimeout,
            completing: { invocation in
                try await handler(invocation)
                return .completed
            })
    }
    public init(
        path: ActionIdentifier, displayName: String, kind: Kind, completion: String,
        protocols: Set<CallProtocol> = [.action], executionPolicy: ExecutionPolicy = .scheduled,
        directResultPolicy: DirectResultPolicy = .completionOnly,
        resources: Set<ActionResource> = [], timeout: Duration? = nil,
        resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
        dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil,
        completing: @escaping ActionCompletionHandler
    ) {
        self.init(
            function: ActionFunction(
                path: path, displayName: displayName, kind: kind, completion: completion,
                resources: resources, timeout: timeout,
                resolvingResources: resolvingResources, dynamicTimeout: dynamicTimeout, completing: completing),
            protocols: protocols, executionPolicy: executionPolicy, directResultPolicy: directResultPolicy)
    }
    public init(
        path: String, displayName: String? = nil, resources: Set<ActionResource> = [], timeout: Duration? = nil,
        handler: @escaping ActionValueHandler
    ) {
        self.init(
            path: Self.address(path), displayName: displayName ?? path, kind: .finite,
            completion: "Return after joined execution.",
            protocols: [.tool], executionPolicy: .direct, directResultPolicy: .returning,
            resources: resources,
            timeout: timeout, completing: { .value(try await handler($0)) })
    }
    public init(
        path: String, displayName: String? = nil, resources: Set<ActionResource> = [], timeout: Duration? = nil,
        completing: @escaping ActionHandler
    ) {
        self.init(
            path: Self.address(path), displayName: displayName ?? path, kind: .finite,
            completion: "Complete after joined execution.",
            protocols: [.tool], executionPolicy: .direct, resources: resources,
            timeout: timeout, handler: completing)
    }
    private static func address(_ path: String) -> ActionIdentifier {
        ActionIdentifier(path: path) ?? .init(domain: "", module: "", function: path)
    }
}
public protocol ActionModule: Sendable { var definitions: [ActionBinding] { get } }
