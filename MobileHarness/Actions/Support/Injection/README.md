# Action dependency injection

Actions owns registration protocols, typed paths and call adapters. The [Shell](../Shell/README.md) associates a snapshot of service references with a live root lease. The owning Agent supplies its own implementations. No provider is stored on a shared Node.

```swift
let channel = try await actions.shell.register(
    owner: owner, dependencies: .init(agent: agent, gateway: gateway))
let round = try await channel.start(roundID: roundID)
try await round.push(System.load(path: "Camera"))
let results = try await round.end().results()
```

[Dependencies](Dependencies.swift) groups AgentDependencies and GatewayDependencies. Each property is a protocol requirement with a default nil implementation. A prompt-only host can pass its PromptTree as the agent provider. Reuse requires identical underlying references. The registered prompt supplies an isolated transaction for load and unload. System set and unset use the installed Node directly and require no prompt dependency. [Private State access](ChannelState.swift) uses the owning Channel for Task and speaking reads, observations and speaking events. Repeated registration of the same bound references reuses the event source. Cancelling active rounds leaves subscriptions attached. Prompt sampling takes a read-only view before the first round. The package-scoped PrivateStateReaders adapter also serves live log inspection. Both callers supply the current session’s task and speaking ports for the sampling pass. Other States use their bound reader. The adapter neither opens a Channel nor retains data between passes.

[Inject](Inject.swift) marks required arguments. The [resolver](DependencyResolver.swift) selects a typed capability by its two-part path. The generated parameter codec and request factory expose only business arguments.

| Path | Interface | Route |
| --- | --- | --- |
| `.agent.prompt` | PromptContext | Synchronous context transaction |
| `.agent.workspace` | WorkspaceAssignment | Explicit direct or scheduled |
| `.agent.tasks` | TaskAccess | Explicit direct or scheduled update, finish and cancel |
| `.agent.speaking` | SpeakingAccess | Explicit direct or scheduled |
| `.gateway.sender` | GatewayAccess | Explicit direct or scheduled |

For example, `@Inject(.gateway.sender) _ gateway: any GatewayAccess` binds the original invocation to the sender. The caller provides only the recipient and message. Missing slots fail that execution before resource use. Direct Tools never inherit the Channel binding. A trusted caller may explicitly supply business ports for one call. The generated InvocationInjection adapter checks the selected source on every operation. Handler return invalidates its adapters. Lease retirement revokes the ports and ends private observations. Container suspension ends the current private subscriptions. After resume the same registered Channel can attach fresh observers.

For example, a native host calls the shared Node with an explicit provider.

```swift
let node = try actions.root.node(TaskActionApp.Requests.self)
let receipt = try await node.call(
    TaskActionApp.Requests.update(text: "Review the project"),
    dependencies: .init(agent: provider))
```

The direct snapshot excludes the prompt and subscription sources. A native call gains no workspace identity. An authenticated Agent call can separately carry its validated editor grant. Neither the provider nor a task ID is an argument in the model schema.

To add a capability, extend the provider protocol with a default nil slot, add its neutral binding and identifier, then define its typed path and adapter. Bind the port in the provider. Existing registration calls and unrelated providers stay unchanged.
