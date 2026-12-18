# Action dependency injection

Actions owns registration protocols, typed paths and call adapters. The [Shell](../Shell/README.md) associates a snapshot of service references with a live root lease. The owning Agent supplies its own implementations. No provider is stored on a shared Node.

```swift
let channel = try await actions.shell.register(
    credential: credential, dependencies: .init(agent: agent, gateway: gateway))
let round = try await channel.start(roundID: roundID)
try await round.push(System.load(path: "Camera"))
let results = try await round.end().results()
```

The host registers its class or actor instance with ActionsContainer once. The optional credential selects the private State domain and prompt selection independently of provider references. A supplied PromptTree must have the exact Channel credential. An anonymous prompt can bind only to an anonymous Channel. A provider cannot grant access to another owner’s values. [Dependencies](Dependencies.swift) groups AgentDependencies and GatewayDependencies with optional, default-nil services. A prompt-only host can pass its PromptTree as the agent provider. Reuse requires identical underlying references, including the scoped task writer when supplied.

[ChannelState](ChannelState.swift) connects a registered prompt to its lease. The [Shell](../Contracts/ActionShell.swift) resolves typed reads and observations through the credential. Call `channel.snapshot(prompt)` for prompt reflection. A verified host can sample before opening a round. [Managed State](../Contracts/ManagedState.swift) supplies the invocation context to generated handlers without an injection path. System set and unset use the shared domain even without a prompt.

[Inject](Inject.swift) marks required arguments. The [resolver](DependencyResolver.swift) selects a typed capability by its two-part path. The generated parameter codec and request factory expose only business arguments.

| Path | Interface | Route |
| --- | --- | --- |
| `.agent.prompt` | PromptContext | Synchronous context transaction |
| `.agent.workspace` | WorkspaceAssignment | Explicit direct or scheduled |
| `.gateway.sender` | GatewayAccess | Explicit direct or scheduled |

For example, `@Inject(.gateway.sender) _ gateway: any GatewayAccess` binds the original invocation to the sender. The caller provides only the recipient and message. Missing slots fail that execution before resource use. Direct Tools never inherit the Channel binding. A trusted caller may explicitly supply business ports for one call. The generated InvocationInjection adapter checks the selected source on every operation. Handler return invalidates its adapters. Lease retirement revokes the ports and ends private observations. Container suspension ends the current private subscriptions. After resume the same registered Channel can attach fresh observers.

A native direct call accepts an optional owner credential. The trusted Tool dispatcher can carry its verified credential and scoped task operation separately from explicit workspace and messaging ports. Generated arguments never carry a provider, credential or task selector.

To add a capability, extend the provider protocol with a default nil slot, add its neutral binding and identifier, then define its typed path and adapter. Bind the port in the provider. Existing registration calls and unrelated providers stay unchanged.
