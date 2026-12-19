# Action dependency injection

Actions owns registration protocols, typed paths and call adapters. The [Shell](../Shell/README.md) associates a snapshot of service references with a live root lease. The owning Agent supplies its own implementations. No provider is stored on a shared Node.

```swift
let channel = try await actions.shell.register(
    credential: credential, dependencies: .init(agent: agent, gateway: gateway))
let round = try await channel.start(roundID: roundID)
try await round.push(System.load(path: "Camera"))
let results = try await round.end().results()
```

The host registers its class or actor instance with ActionsContainer once. The optional credential selects the private domain independently of [Dependencies](Dependencies.swift). AgentDependencies and GatewayDependencies supply optional services. One bind() implementation snapshots these references for registration and direct calls. The authenticated Assistant separately attaches its scoped sender when constructing ChannelBindings. Reuse requires identical underlying references, including the sender when supplied.

[ChannelState](ChannelState.swift) verifies the installation, bound prompt handle and credential for `channel.snapshot(prompt)`. A verified host can sample before opening a round. The [Shell](../Contracts/ActionShell.swift) resolves typed reads and observations through the credential. [Managed State](../Contracts/ManagedState.swift) supplies the invocation context to generated handlers. System set and unset use the shared domain. Load and unload use the hidden owner field, including on direct calls with an explicit credential. A live prompt validator can reject a candidate without owning or mutating it.

[Inject](Inject.swift) marks required arguments. The [resolver](DependencyResolver.swift) selects a typed capability by its two-part DependencyPath<Value>. The only resolver lifetime is one invocation. The generated parameter codec and request factory expose only business arguments.

| Path | Interface | Route |
| --- | --- | --- |
| `.agent.workspace` | WorkspaceAssignment | Explicit direct or scheduled |
| `.gateway.sender` | GatewayAccess | Explicit direct or scheduled |

For example, `@Inject(.gateway.sender) _ gateway: any GatewayAccess` binds the original invocation to the sender. The caller provides only the recipient and message. Missing slots fail that execution before resource use. Direct Tools never inherit the Channel binding. A trusted caller may explicitly supply business ports for one call. The generated InvocationInjection adapter checks the selected source on every operation. Handler return invalidates its adapters. Lease retirement revokes the ports and ends private observations. Container suspension ends the current private subscriptions. After resume the same registered Channel can attach fresh observers.

A native direct call accepts an optional owner credential. The trusted Tool dispatcher can carry its verified credential and delegation identity separately from explicit workspace and messaging ports. Generated arguments never carry a provider, credential or task selector.

To add a capability, extend the provider protocol with a default nil slot, add its neutral binding and identifier, then define its typed path and adapter. Bind the port in the provider. Existing registration calls and unrelated providers stay unchanged.
