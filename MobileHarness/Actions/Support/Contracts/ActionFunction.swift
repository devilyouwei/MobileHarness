import Foundation

/// Opening and closing effects execute in the scheduler's matching lexical frame.
public struct ActionTagPhases: Sendable {
    let start: ActionHandler
    let end: ActionHandler

    public init(
        start: @escaping ActionHandler, end: @escaping ActionHandler
    ) {
        self.start = start
        self.end = end
    }
}

/// Protocol-neutral callable function and intrinsic execution constraints.
public struct ActionFunction: Sendable {
    package private(set) var dependencies: [DependencySlot] = []

    package func requiring(_ slots: [DependencySlot]) -> Self {
        var copy = self
        copy.dependencies = slots
        return copy
    }

    public private(set) var controlCapabilities: Set<String> = []
    public let timeout: Duration
    public private(set) var declaration: ActionDeclaration?
    public enum Kind: String, Sendable {
        case finite, state, activityStart, activityUpdate, activityStop
    }

    public let path: ActionIdentifier
    /// Human-readable operation name; independent of Agent aliases and UI frameworks.
    public let displayName: String
    public let kind: Kind
    public let completion: String
    public let resources: Set<ActionResource>
    public private(set) var handler: ActionCompletionHandler
    private let inputValidator: (@Sendable (any FunctionInput) throws -> Void)?
    public let dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)?
    private let resourceResolver: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)?
    public func requiredResources(for call: FunctionRequest) throws -> Set<ActionResource> {
        let resolved = try resourceResolver?(call) ?? resources
        guard resolved.count <= FunctionContractLimits.resourcesPerInvocation else {
            throw ActionExecutionError.invalidDefinition(path)
        }
        return resolved
    }

    public init(
        path: ActionIdentifier, declaration: ActionDeclaration? = nil, displayName: String, kind: Kind,
        completion: String,
        resources: Set<ActionResource> = [], timeout: Duration? = nil,
        resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
        dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil,
        phases: ActionTagPhases? = nil, validatingInput: (@Sendable (any FunctionInput) throws -> Void)? = nil,
        handler: @escaping ActionHandler
    ) {
        self.init(
            path: path, declaration: declaration, displayName: displayName, kind: kind, completion: completion,
            resources: resources, timeout: timeout,
            resolvingResources: resolvingResources, dynamicTimeout: dynamicTimeout, phases: phases,
            validatingInput: validatingInput,
            completing: { invocation in
                try await handler(invocation)
                return .completed
            })
    }

    public init(
        path: ActionIdentifier, declaration: ActionDeclaration? = nil, displayName: String, kind: Kind,
        completion: String,
        resources: Set<ActionResource> = [], timeout: Duration? = nil,
        resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
        dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil,
        phases: ActionTagPhases? = nil, validatingInput: (@Sendable (any FunctionInput) throws -> Void)? = nil,
        completing handler: @escaping ActionCompletionHandler
    ) {
        self.timeout = timeout ?? ActionExecutionBudget.defaultTimeout
        self.declaration = declaration
        self.dynamicTimeout = dynamicTimeout
        self.path = path
        self.displayName = displayName
        self.kind = kind
        self.completion = completion
        self.resourceResolver = resolvingResources
        self.resources = resources
        if let phases {
            self.handler = { input in
                switch ActionTagRuntime.current.boundary {
                case .start: try await phases.start(input)
                case .end: try await phases.end(input)
                case nil: return try await handler(input)
                }
                return .completed
            }
            self.inputValidator = { input in
                switch ActionTagRuntime.current.boundary {
                case .start: break
                case .end: break
                case nil: try validatingInput?(input)
                }
            }
        } else {
            self.handler = handler
            self.inputValidator = validatingInput
        }
    }
    /// Bind pause/resume to this invocation, using the scheduler's existing registration lifetime.
    public func supportingCallbacks(pause: @escaping ActionHandler, resume: @escaping ActionHandler) -> Self {
        var function = supportingControls([.pause, .resume])
        let run = handler
        function.handler = { input in
            if let register = ActionControlRegistration.register {
                try await register(
                    CallbackControl(input: input, scope: ActionTagRuntime.current, onPause: pause, onResume: resume))
            }
            return try await run(input)
        }
        return function
    }

    private struct CallbackControl: ActionPauseControl {
        let input: any FunctionInput
        let scope: ActionTagRuntime
        let onPause: ActionHandler
        let onResume: ActionHandler
        func pause() async throws {
            try await ActionTagRuntime.$current.withValue(scope) { try await onPause(input) }
        }
        func resume() async throws {
            try await ActionTagRuntime.$current.withValue(scope) { try await onResume(input) }
        }
    }

    public func supportingControls(_ commands: Set<ActionControl.Command>) -> Self {
        var function = self
        function.controlCapabilities = Set(commands.map(\.rawValue))
        function.declaration = declaration?.supportingControls(function.controlCapabilities)
        return function
    }

    /// Canonical wire-level checks. Domain decoders enforce their tighter constraints before effects.
    public func validateInput(_ call: FunctionRequest) throws {
        guard call.actionPath == path else { throw ActionExecutionError.invalidInvocation }
        for (key, value) in call.scalarArguments {
            if case .string = value { continue }
            guard let declaration else { continue }
            guard let parameter = declaration.parameters.first(where: { $0.name == key }),
                value.accepts(parameter.valueType)
            else { throw ActionArguments.ValidationError.invalidValue(key) }
        }
        guard call.scalarArguments.count <= FunctionContractLimits.parameters,
            call.scalarArguments.allSatisfy({ $0.key.utf8.count <= FunctionContractLimits.parameterKeyBytes })
        else { throw ActionArguments.ValidationError.invalidKeys }
    }

    public func validateInput(_ input: any FunctionInput) throws {
        try validateInput(input.call)
        try inputValidator?(input)
    }

    /// Dynamic timeout takes precedence; invalid configuration never falls back.
    public func executionBudget(for call: FunctionRequest) throws -> ActionExecutionBudget {
        try validate()
        return try dynamicTimeout?(call) ?? ActionExecutionBudget(expected: .zero, timeout: timeout)
    }
    public func validate() throws {
        try declaration?.validate()
        guard declaration == nil || declaration?.path == path else {
            throw ActionExecutionError.invalidDefinition(path)
        }
        guard path.isValid,
            !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            displayName.utf8.count <= FunctionContractLimits.displayNameBytes,
            !completion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            completion.utf8.count <= FunctionContractLimits.completionTextBytes,
            resources.count <= FunctionContractLimits.resourcesPerInvocation,
            resources.allSatisfy({ ActionIdentifier.validName($0.rawValue) }),
            timeout > .zero, timeout <= FunctionContractLimits.maximumExecutionTimeout
        else { throw ActionExecutionError.invalidDefinition(path) }
    }

}
