import FunctionContracts

/// One metadata declaration and one invocation contract, independent of model call protocol.
/// Lifecycle arguments are method references; expansion enforces ActionHandler signatures.
/// Instance references use Self.method and bind through the owning Node.
@attached(peer, names: suffixed(Definition), suffixed(Declaration), suffixed(FromArguments))
public macro Action(
    name: String, doc: ActionDocTable? = nil, parameters: [ActionParameter] = [],
    start: Any? = nil, end: Any? = nil,
    pause: Any? = nil, resume: Any? = nil,
    kind: ActionFunction.Kind = .finite,
    resources: Set<ActionResource> = [], timeout: Duration? = nil,
    resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
    dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil
) = #externalMacro(module: "BehaviorDefinitions", type: "BehaviorDefinitionMacro")

/// Publish a typed, read-only state reader under its owning App.
@attached(peer, names: suffixed(State))
public macro State(
    name: String, type: ActionStateSchema? = nil
) =
    #externalMacro(module: "BehaviorDefinitions", type: "StateReaderMacro")

/// The path and documentation of a discoverable business owner.
@attached(member, names: named(nodeDefinition), named(childDefinitions), named(nodeFunctions), named(nodeStates))
public macro Node(path: String, doc: ActionDocTable) =
    #externalMacro(module: "BehaviorDefinitions", type: "NodeMacro")

/// Reflect stored field names, types and limits. The reader’s doc table supplies localized field prose.
@attached(member, names: named(stateSchema))
public macro State(fields: AppStateFields, limits: [String: ActionStateSchema.Limits] = [:]) =
    #externalMacro(module: "BehaviorDefinitions", type: "StateObjectMacro")
