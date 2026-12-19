# Actions — Capability, prompt and Channel trees

[Development guide](AGENTS.md)

## Responsibilities and boundaries

Actions organizes business capabilities, reflected model context and scheduled execution around canonical Node paths. The capability tree defines the installed inventory, the prompt tree projects it for each caller, and the Channel tree routes Action calls to their owning Nodes.

[ActionsContainer](ActionsContainer.swift) owns one installation. Callers navigate the shared System Node through `root` and register owner Channels through `shell`. OwnerRegistry keeps the live grant and private State domain under the registered Swift type. The package-only `executionPorts` pair supplies the owner registry and direct executor for authenticated Tool calls. Scheduling hosts also obtain the Shell from that installation.

Actions assembles capability context from bound declarations, Node-owned documentation and State readers. Agents consumes that context and owns model-request assembly, provider encoding and role policy. Domain services use injected foundation capabilities. Actions imports neither AgentCore, Agents, Gateway nor App.

Ordinary Node operations require only the live installation. Native calls bypass Channel scheduling. They can carry an explicit credential and inherit no lease or workspace permission. Provider Tools retain their authenticated execution boundary. A RootChannel binds one owner and an optional set of [service references](Support/Injection/README.md). It captures execution correlation at round start. Suspension revokes existing subscriptions and round admission. Stop invalidates navigation.

~~~swift
let root = try actions.root
let shell = try actions.shell
let credential = try actions.registerOwner(self)
let prompt = try root.makePromptTree(credential: credential)
try prompt.load(Speech.Playback.self)
let playback = try root.node(Speech.Playback.self)
let channel = try await shell.register(credential: credential)
let summary = try await channel.read(System.States.prompt)
try await playback.call(Speech.Playback.setVolume(volume: 0.4))
let volume = try await playback.read(Speech.Playback.States.volume)
let docs = try prompt.docs()
let round = try await channel.start(roundID: roundID)
let report: RoundResult
do {
    try await round.push(Speech.Playback.setVolume(volume: 0.7))
    try await round.push(System.load(path: "Camera"))
    report = try await round.end().results()
} catch {
    try await round.cancel()
    throw error
}
~~~

The container creates its [OwnerRegistry](Support/Contracts/ManagedState.swift) alongside the installed tree, before execution configuration. Register a Swift class or actor instance to obtain an opaque OwnerCredential. The Shell checks the grant by reference. Omit it for shared access. A native call can pass the same grant with `node.call(request, credential: credential)`. For a host with additional services, pass `dependencies: .init(agent: agent, gateway: gateway)`. Registration and explicit direct calls use the same service snapshot builder. The trusted scheduling adapter binds the execution handle and an optional prompt validator. AgentTask checks the registered type and invocation context after the caller validates the workflow. System load and unload resolve the hidden owner field through ActionStateContext. Scheduled and explicitly bound direct handlers request narrow business ports, including `.gateway.sender` and `.agent.workspace`. A plain direct call inherits no services. The generated requests and model schemas contain only business arguments. Missing dependencies fail the affected execution before resource acquisition.

Registering the same instance reuses its credential. The registry keys private memory by the concrete Swift metatype, including module and generic arguments. A second live instance of that type cannot register concurrently. Keep the owner alive and call `try await actions.unregisterOwner(credential)` to revoke its grant and close all its Channels. A replacement after release or explicit revocation obtains a new grant for the same domain. Up to 64 type domains survive until installation shutdown. Closing a Channel ends its observations. Independent operations can use the same credential while retaining separate prompt handles, senders and cancellation scopes. Anonymous snapshots omit private fields. Anonymous private reads, observations and mutations fail.

For a Channel whose prompt includes AgentTask, all three reads use the same owner domain.

~~~swift
let tasks = try await channel.read(System.AgentTask.States.list)
let updates = try await channel.observe(System.AgentTask.States.list)
let current = try await channel.snapshot(prompt)
~~~

Use `round.push(System.AgentTask.update(text: text))` to submit a mutation. The owner comes from the admitted invocation. No provider or model argument can select a different domain. For conversation replacement, the host awaits `tasks.call(AgentTask.cancel(reason: reason), credential: grant)`. The grant selects the current Assistant task across execution sessions.

## Direct relationships

```mermaid
flowchart LR
    App -->|makeBusiness, configureBusiness, start, stop| Root[ActionsContainer]
    Agents -->|directory queries, projection, rendering, State reads and observation| Root
    Agents -->|authorized Node calls, Shell rounds, controls and leases| Engine[Actions execution engine]
    Root -->|owns| Engine
    Engine -->|start, control and terminal feedback or direct completion| Agents
    Root -->|bound business services| Ports[UI, PlatformKit, ModelKit and Storage capabilities]
```

| Interface | Consumer and contract |
| --- | --- |
| [Business assembly](Composition/ActionsBusinessAssembly.swift) | App calls `makeBusiness` to obtain the root and native host capabilities. After foundation startup, `configureBusiness` returns [business bindings](Composition/ActionsBusinessBindings.swift) for the host, including settings, voice, artifacts and presentation. |
| [Installed execution catalog](ActionsContainer.swift) | `catalog()` describes the functions registered in this host, including native-only handlers. Callers receive descriptors. |
| [Capability directory](Support/Contracts/CapabilityTree/README.md) | Package adapters use `installedTree().directory` for the stateless `ActionCapabilityDirectory` over the installed Actions, State readers and System commands, assembled by [CapabilityModules](Composition/CapabilityModules.swift). See the [App capability tree](Tree/README.md#app-capability-tree) and [System root](Tree/README.md#root-capability-tree) for canonical addresses. |
| [State observation](ActionsContainer.swift) | Package inspection through `observeState` reports committed changes of installed State paths. The directory reads any installed State with `readState(path:)`. A caller retains a PromptTree handle. The shared directory stores no selection or usage history. |
| [Model-facing prompts](Support/ActionShellPrompt.swift) | Two independent parts that the caller places: `ActionShellPrompt` (call forms, Channel scheduling, wait, failures and limits) and `ActionTreePrompt` (the sampled collapsible tree with State media). The Shell text describes the tree that follows it. `ActionCallLimits.callsPerScope` is the call bound shared with callers. |
| [Execution engine](Support/Contracts/ActionExecutionEngine.swift) | Agents binds feedback and uses the engine for scheduled calls, direct calls, controls, batch settlement, cancellation and resource leases. |
| [Preparation port](Support/Contracts/ActionsExecutionPort.swift) | Each path calls `prepare`, consumes the single-use credential with `execute`, or releases it with `discard`. |

Scheduled calls return an execution ID at admission. Bind execution feedback before submitting scheduled work to receive starts, control updates and terminal results. Tools return their ActionCompletion directly. The Shell tracks batches and retries result delivery without repeating effects. Both paths use the same resource arbiter. A scheduled call derives its Channel from its owning Node path. The Shell dispatches `.context` commands to System.prompt in round admission order and records their results without entering a business queue.

## Three trees

All three structures use the same canonical addresses. For `Speech.Playback.speak`, the capability owner is `Speech.Playback`, the prompt places the Action inside that Node's section, and a scheduled call travels through `Speech` to `Speech.Playback`.

| Tree | Owning implementation | State and lifetime |
| --- | --- | --- |
| Capability tree | `CapabilityModules.tree` and `ActionCapabilityNode` | Immutable inventory of bound Actions, State readers, Node metadata and Instructions retained by ActionsContainer. |
| Prompt tree | `ActionCapabilityDirectory`, `ActionTreePrompt`, `ActionCallManifest` and `ActionCapabilitySnapshot` | A caller-supplied selection projected into a localized view, sampled request snapshot and manifest. OwnerRegistry retains the selection across sessions and instance replacement. |
| Channel scheduling tree | `ChannelScheduler` and `ChannelTree` | Live phase queues, running slots and forwarded-phase tracking owned by the Shell actor. Business Channels are shared across sources. |

### Capability tree

The Swift root is `Node<System>`. Use `root.node(System.Speech.self)` or `root.node(Speech.self)` to retrieve the same installed Node. The [namespace rules](Tree/README.md#app-capability-tree) keep the root implicit in model addresses. The directory indexes installation-scoped Node and Action references and State bindings once. The [typed client](Support/Contracts/NodeClient.swift) binds a namespace to permitted direct work and observations. [ActionShell](Support/Contracts/ActionShell.swift) owns Channel registration. Each [Round](Support/Contracts/Round.swift) owns admission and joins its scheduled work. The [round result](Support/Contracts/RoundResult.swift) preserves logical admission order across Channels. The live stream follows execution order. Direct Tools keep their own return path. Before preparation ActionsContainer checks a published member against the current directory and its canonical address. Suspension and shutdown revoke container clients. A resumed installation issues fresh bindings. Native command grants remain distinct from model discovery.

Each shipped App publishes a root `@Node(path:doc:)`, explicit child definitions and module factories. `@Action` and `@State` generate the declarations, bound methods and readers collected by the Node. The @Event macro provides typed subscription keys and private emitters. A host subscribes through the installed [Node](Support/Contracts/README.md#node-events). A Node path establishes capability ownership. `Editor` owns workspace operations, `Editor.Files` owns file operations, and `Speech.Playback` owns audio playback. The source layout under `Tree/` follows that ownership. Ordinary command, observation and service classes implement the Node's behavior, while the App composes their definitions and retains their services. See the [instance authoring pattern](Tree/README.md#instance-authoring-pattern) and [Node template](AGENTS.md#node-template).

ActionsBusinessAssembly binds compiled definitions to the host’s services. CapabilityModules.install validates the complete binding set against the compiled index before BehaviorAssembly creates the registry. Missing connected Apps, duplicate bindings and unused bindings fail installation. Self-contained Apps construct their own modules. `CapabilityModules.tree` selects discoverable bound members and constructs an immutable `ActionCapabilityNode` hierarchy. System has the empty root path and directly owns bare commands such as `wait` and the `GlobalState` reader. Business Nodes attach beneath it. The builder groups members by the complete owning path and stores each Action or State as a terminal directory entry. Explicitly declared child Nodes can extend this hierarchy through further path components. The diagram shows a subset of the installed directory. See the [tree builder](Composition/CapabilityModules.swift) and [tree representation](Support/Contracts/CapabilityTree/ActionCapabilityNode.swift).

```mermaid
flowchart TB
    System["System · empty root path"]
    System --> RootMembers["Root Actions and State<br/>wait · load · unload · set · unset · GlobalState"]
    System --> Speech["Speech · Node"]
    Speech --> Policy["Direct members<br/>setSpeaking · listening"]
    Speech --> Playback["Speech.Playback · Node"]
    Playback --> Speak["Speech.Playback.speak · Action"]
    Playback --> Volume["Speech.Playback.setVolume · Action"]
    Speech --> Detection["Speech.Detection · Node"]
    Detection --> Status["Speech.Detection.status · State"]
    Speech --> Recognition["Speech.Recognition · Native Actions, State and Events"]
    Speech --> Synthesis["Speech.Synthesis · Native Actions, State and Events"]
    System --> Editor["Editor · Node"]
    Editor --> Files["Editor.Files · Node"]
    Files --> Read["Editor.Files.viewLines · Action"]
```

Each Node owns its string catalog and optional bilingual Instructions in its Resources. Declarations supply the Action signatures and State schemas. Bound readers supply live observations. Guides teach workflows at their owning paths. State-only branches participate in the same hierarchy. Action and State counts are computed over the whole subtree from declarations. See the [resource layout](Tree/README.md#node-owned-resources) and [complete App inventory](Tree/README.md#app-capability-tree).

BehaviorAssembly builds a single FunctionRegistry from the installed catalog. Production assembly indexes canonical function paths and projects each installed function into Action and Tool bindings over the same handler. The descriptor index stores a separate Tool position for each path. Native-only functions have generated request factories and private member metadata. The model projection omits them. ActionsContainer and its domain services own execution lifetime and cleanup. Prompt selections independently determine the reflected inventory. See [registration and validation](#registration-and-validation).

### Prompt tree

[PromptTree](PromptTree.swift) projects the capabilities selected by one owner. The hidden owner field `System.States.prompt` exposes an immutable PromptSummary through Channel read and observe. It contains startup paths, sorted dynamic loads, capacity, configuration status and revision. Reading the summary never publishes a request. The field stores the paging runtime in the same StateDomain as other private fields. A caller opens a handle with its current credential. The tree holds no caller session or role. Omitting configuration reuses the owner’s configuration or starts empty on first use. An explicit change restores surviving loads under the new policy and retires old handles. A failed configuration leaves the live selection intact.

Each frozen publication holds a weak reference to its issuing handle. Sampling and crediting require that exact live handle. Reusing a session name cannot restore a publication. Closing a handle ends its access. Revoking the credential retires all its handles. Both operations preserve the type’s in-memory selection and paging history until installation shutdown. Reset restores startup residency for all handles. Without a credential, a handle owns an independent selection and samples only shared State.

The projection is independent of execution. The caller passes an explicit `ActionCapabilitySelection`; the root is always presented, and required children follow their selected parent. The directory keeps no selection, load history or usage count between calls. The System Node owns the shared GlobalState. Agents supplies role configuration, ordered model references and verified usage. System owns transactional load and unload commands. PromptTree delegates automatic loading, residency, usage counts and eviction to [PromptSelection](Support/Contracts/CapabilityTree/PromptSelection/README.md). See the [directory design](Support/Contracts/CapabilityTree/README.md) and [Agent context](../Agents/Support/Context/README.md).

Both `@Action` and `@State` accept `hidden: true` (default false). The directory filters these members before expansion, sampling, Markdown, manifests and Tool schemas. Hidden members retain their typed native interfaces and authorization requirements. Model resolution rejects guessed hidden paths. Visible unloaded Actions remain callable.

Selecting a Node exposes its model-visible Actions, States and Instructions and lists its child summaries. Selecting `Web`, for example, exposes its operations and screenshot State. An exact member or deep Node path includes its ancestors as navigation context. Overlapping paths merge once, so removing one path keeps members another path still presents. Selection changes prompt visibility only. Business services follow the execution root's lifetime, and installed functions remain independently callable.

The diagram shows part of a view for a selection of `Speech` and `Speech.Playback`. Member leaves become content inside their owning Node's chapter. Child Nodes retain their own headings and expansion state.

```mermaid
flowchart TB
    System["System · expanded<br/>root Actions · GlobalState · Instructions"]
    System --> Speech["Speech · expanded<br/>direct Actions · States · Instructions"]
    Speech --> Playback["Speech.Playback · expanded<br/>Actions · speak and setVolume signatures"]
    Speech --> Detection["Speech.Detection · unexpanded<br/>summary · Action and State counts"]
    System --> Editor["Editor · unexpanded<br/>summary · Action and State counts"]
```

`ActionTreePrompt` walks the projected view in deterministic depth-first order. Each Node's section groups its selected Actions, States and workflow sections whose referenced Actions are available and then recurses into child headings. Empty groups and missing or blank guides are omitted. Action entries include canonical XML signatures, supported single/paired forms, parameter requiredness and constraints, documented results and controls. State entries include schemas, field meanings, hints for missing sampled keys and sampled values. An unexpanded heading shows its summary, expansion status and recursive member counts. Localization selects the request language with English fallback. `ActionTreePrompt.Options` controls the included content, and an explicit UTF-8 byte budget rejects overflow. See the [prompt renderer](Support/Contracts/CapabilityTree/ActionTreePrompt.swift).

`ActionCapabilityDirectory.snapshot(_:)` projects a selection, reads each presented State once and renders it. The resulting `ActionCapabilitySnapshot` carries the view, the sampled `ActionTreePrompt` and its `ActionCallManifest`. `markdown` carries the tree text, and `media` carries described raw image/audio attachments associated with State paths. A failed State read appears as a JSON string in that State's Value and sampling continues. Request cancellation propagates. App-owned readers observe shared service facts. System’s `GlobalState` samples the installed dictionary, initially empty and shared by all roles and sessions. Read shared State such as Speech.speaking and Speech.listening through the Node or Channel. Use `channel.read` for private AgentTask.list or `channel.snapshot(prompt)` to sample both scopes before opening a round. See the [System root](Tree/README.md#root-capability-tree).

The same frozen snapshot exposes structured declarations, `view.toolContexts(under:)`, scoped Instructions and Markdown subtree, alternative-selection and size queries. Tool contexts contain canonical paths, localized descriptions and scalar parameter schemas. Actions therefore supports both Action call text and native Tool definitions from one projection, and the caller chooses which to present. Agents selects provider names, assembles its request and encodes media. Actions supplies a separate `ActionShellPrompt` describing call forms, ordering, wait and failures for the tree that follows. See the [prompt interfaces](Support/ActionShellPrompt.swift).

The manifest lists the Nodes, Actions and States a rendering presented with their UTF-8 cost. `verify(_:scope:)` checks the model-visible installed Action schema, including form and arguments, regardless of prompt selection. Agents uses the separate presented inventory to budget selections and credit verified use to the originating PromptTree. See [manifest and verification](Support/Contracts/CapabilityTree/README.md#manifest-and-verification).

### Channel scheduling tree

For a scheduled ActionCall, `ScheduledAction.channel` is the owning `ActionIdentifier.nodePath`. The Shell appends each executable phase to its source root and forwards it through every dotted business prefix to the destination. `Speech.Playback.speak` therefore follows source root → `Speech` → `Speech.Playback` and executes in the same destination FIFO as `Speech.Playback.setVolume`. The host registers fixed sources at assembly. Agents maps a validated interaction to an ExecutionOwner and acquires its root lease. Each new ExecutionOwner has a fresh opaque operation ID, even for the same endpoint and incarnation. The Shell admits calls with the matching lease generation. Interruption selects one operation and retains its settlement boundary. Full retirement targets an explicit set of handles. Producer shutdown joins all work belonging to the endpoint incarnation. Business Channels are keyed by Node path and shared across sources, sessions and inputs. Root Actions such as `wait` execute at the source root. See [ScheduledAction](Support/Contracts/ScheduledAction.swift) and [Channel routing](Support/Shell/Scheduling/ChannelTree.swift).

```mermaid
flowchart TB
    Assistant["Assistant source root<br/>root Actions execute here"]
    Writer["Writer source root<br/>root Actions execute here"]
    subgraph Business["Shared business Channels · allocated on demand"]
        Speech["Speech FIFO<br/>direct Speech Actions"]
        Playback["Speech.Playback FIFO<br/>speak · setVolume"]
        Camera["Camera FIFO<br/>Camera Actions"]
        Speech --> Playback
    end
    Assistant --> Speech
    Writer --> Speech
    Assistant --> Camera
    Writer --> Camera
```

A phase is a single call, a paired opening or a paired close. Each Channel has a queue, at most one running local phase, and a set of phases forwarded to descendants that have yet to finish. When the Channel is idle, the scheduler applies these rules.

| Phase at the Channel | Scheduling rule |
| --- | --- |
| Destination is a descendant | Forward to the next child and track the phase until completion. Previously forwarded work can continue while another child receives work. |
| Self-closing call at its destination | Execute when lexically ready. Its running slot holds later dispatch through that Channel until the phase finishes. |
| Opening at its destination | Once lexically ready, wait for the Channel's earlier forwarded phases to finish, then execute. This forwarded-phase barrier holds the FIFO. |
| Close at the opening's destination | Execute once the opening has finished and every lexical body unit has settled. |

Lexical readiness is checked at the destination. Body phases can reach their queues before the enclosing opening succeeds. They become executable after that success. A lexical wait holds later phases of its own source at that Channel and lets other sources pass. Shared business Channels include forwarded work from every source, while each root's opening barrier covers its own source. These rules are applied at every level. See the [Shell scheduling algorithm](Support/Shell/README.md#scheduling).

The scheduler's `PairFrame` records the opening state, reserved close and unfinished body count for each pair. A nested pair remains one unit of its parent's body until its close finishes. The lexical body may span sibling branches such as Expression, Speech.Playback and Avatar. Its close joins all of those body units. The completed opening frees its local Channel slot while the pair frame remains active. The frame stack matches closing tags to the innermost open call. See the [scope representation](Support/Shell/Scheduling/SchedulingScope.swift).

Phase completion clears forwarded marks along its route and triggers another drain. Failed openings discard their queued body and release cleanup. Cancellation joins running work and the required closes, retaining execution and cleanup failures. Channels are pruned after their queue, running slot and forwarded set are empty. Admission bounds live Channels and pending work and reports overflow explicitly. The Shell owns the scheduled result ledger. [Shared execution](Support/Execution/README.md) arbitrates resource permits for both routes. NodeClient.call uses the direct dispatcher with the same preparation, resource and cleanup contracts. See [phase execution](Support/Shell/Scheduling/PhaseExecution.swift) and [Shell lifecycle and bounds](Support/Shell/README.md).

## Directory layout

The root contains the authoring and runtime interfaces.

| Source | Responsibility |
| --- | --- |
| [ActionsContainer](ActionsContainer.swift) | Installs one shared root and Shell, controls execution admission, and joins shutdown. |
| [CapabilityTree](CapabilityTree.swift) | Resolves paths and caches one Node per installed path. |
| [PromptTree](PromptTree.swift) | Projects a caller’s selected Nodes, stages selection edits and samples publications. |
| [ActionMacros](ActionMacros.swift) | Declares Node, Action, State and Event authoring APIs. |
| [ActionsFailure](ActionsFailure.swift) | Exposes lifecycle failures and cleanup evidence. |
| [Config](Config.swift) | Bounds container-owned work and preparation. |

[System](Tree/README.md#root-capability-tree) declares the permanent root Node and its resources. [Composition](Composition/README.md) assembles the compiled app catalog and host services. [Tree](Tree/README.md) groups Action declarations and State readers by their owning App or explicit child Node. Directory names carry no runtime identity. [Support](Support/README.md) owns shared mechanisms and contracts. Each app owns its static resources.

## Source and target ownership

[Tree](Tree/README.md) owns the business packages. Each root entry publishes an app identity and summary, its declarations and its runtime module factories. CapabilityModules reads the generated index for discovery, exact-scope workflow lookup and host binding.

| Owner | Responsibility |
| --- | --- |
| ActionsContainer / ActionsFailure | Unique root, admission state, preparation credentials, execution workers, execution Shell and structured lifecycle errors. |
| [ActionsBusinessAssembly](Composition/ActionsBusinessAssembly.swift) and [ActionsBusinessBindings](Composition/ActionsBusinessBindings.swift) | The factory takes typed host dependencies and creates controls with their cleanup operations. The assembly connects App services and exports narrow host ports. |
| [CapabilityModules](Composition/CapabilityModules.swift) and [BehaviorAssembly](Composition/BehaviorAssembly.swift) | Match compiled Apps, project bound Nodes and derive both call routes and Tool receipt policy from one catalog. |
| [AppSurfaceInstallation](Composition/AppSurfaceInstallation.swift) | Registers iOS pages and windows in contributor order and rolls back failed installations. |
| [ActionShellPrompt](Support/ActionShellPrompt.swift) | Resolves the compiled Shell guide and its runtime limits in Actions. |
| [ActionLocalization](Support/ActionLocalization.swift) | Loads and validates per-language translations of declared function prose from the app-owned [string catalogs](Tree/README.md#static-resources). The build plugin packages native strings tables in the Actions target. State schemas and presentation text select the caller’s language from the same package. |
| [ActionEndpoints](Composition/ActionEndpoints.swift) and [RuntimePresentation](Composition/RuntimePresentation.swift) | Bind installation endpoints for Speech, Camera and presentation. ActionsBusinessAssembly connects task presentation separately. |
| [Album](Tree/Album/README.md) | Collected media lookup, photo presentation and video playback in a Home window. |
| [Camera](Tree/Camera/README.md) | Capture, camera control and the attachment-based settings album operation. |
| [History](Tree/History/README.md) | Record queries, full reads, mutations, title jobs and archive change notifications. |
| [Vision](Tree/Vision/README.md) | Native frame admission, single-flight pose inference, gaze, typed observations and joined session cleanup. |
| [NexArm](Tree/NexArm/README.md) | Connection recovery, finite motion, manual control, person following from published pose observations, motor arbitration and actual feedback. |
| [System root app](Tree/README.md) | Owns the shared GlobalState dictionary, its observable reader and its set/unset Actions. Load and unload edit the hidden owner State through the invocation credential. Wait runs on the source root Channel. `send` delivers peer messages through an injected port. The [execution Shell](Support/Shell/README.md) owns ordering, cancellation and settlement for scheduled Actions. |
| [Speech](Tree/Speech/README.md) | Speaking policy, playback, listening, detection and native voice sessions. |
| [AgentTask](Tree/AgentTask/README.md) | Type-owned active lists, storage, recovery and Island progress |
| [UI](Tree/UI/README.md) | Callable presentation and interaction facades using UI-owned protocols. Generic GUI observations remain app-owned; feature observations live with their feature Apps. |
| [Web](Tree/Web/README.md) | Remote navigation, observation and screenshot execution. |
| [Editor](Tree/Editor/README.md) | Workspace catalog, open editing sessions and selection, files, streaming edits and source windows. |
| [Vim](Tree/Vim/README.md) | Vim keys, Ex commands, buffers, windows, tabs and the workspace file tree over Editor's shared workspace session, with its own native window. |
| [Device](Tree/Device/README.md) | Read-only typed native host facts. |
| [Diagnostics](Tree/Diagnostics/README.md) | Read-only model, storage, transport, application and role runtime observations. |
| [Expression](Tree/Expression/README.md) / [Avatar](Tree/Avatar/README.md) | Independent expression effects and conversational presentation, with app-owned States. |
| [Settings](Tree/Settings/README.md) | Configuration Actions and read-only draft and diagnostic observations. |
| [Support](Support/README.md) | FunctionContracts plus explicitly compiled ExecutionRuntime and CallRuntime mechanisms. |

FunctionContracts compiles the shared execution interfaces in Support/Contracts and the Node-owned contract files selected from Tree in Package.swift. This preserves the public import used by host and execution clients. The target has no project dependencies. ExecutionRuntime and CallRuntime retain existing target identities with explicit source lists under Support. Actions imports them and selected foundation SDKs; directory placement alone grants no dependency.

## Internal flow

```mermaid
flowchart TB
    Declarations["Node declarations and bound services"] --> Assembly["BehaviorAssembly · Action / Tool bindings"]
    Assembly --> Catalog["Installed execution catalog"]
    Assembly --> Tree["CapabilityModules.tree · capability tree"]
    Tree --> Directory["ActionCapabilityDirectory · stateless projection"]
    Directory --> Root["Canonical System root and Nodes"]
    Caller["Caller"] -->|opens| Prompt["PromptTree handle"]
    Prompt -->|explicit selection| Directory
    Caller -->|navigate| Root
    Directory --> Context["Snapshot · sampled ActionTreePrompt, manifest and Tool contexts"]
    Context --> Caller
    Tree -->|one per installation| Registry["OwnerRegistry"]
    Caller -->|class or actor instance| Registry
    Registry -->|credential| Caller
    Registry -->|by Swift type| Domain["StateDomain including System.prompt"]
    Prompt -->|same grant| Domain
    Caller -->|optional credential and providers| Shell["Shared ActionShell"]
    Caller -->|authenticated Tool call| Direct
    Shell --> Channel["RootChannel"]
    Direct -->|credentialed command| Domain
    Channel -->|optional workspace and peer ports| Services["Owner services"]
    Channel -->|start| Round["Round"]
    Round -->|ordered context command| Domain
    Round -->|scheduled push| Scheduler["Shell admission"]
    Root -->|direct call| Direct["Direct Tool dispatcher"]
    Scheduler --> Prepare["ActionsContainer.prepare"]
    Direct --> Prepare
    Catalog --> Prepare
    Prepare -->|scheduled credential| Channels["ChannelTree · route and wait for readiness"]
    Channels -->|check Channel dependencies| Permit["Shared resource admission"]
    Prepare -->|direct credential · explicit ports only| Permit
    Permit --> Execute["FunctionExecutor · validate and invoke domain handler"]
    Execute -->|value, completion, or structured failure| Receipt["Execution outcome"]
    Receipt -->|settle scheduled phase and clear forwarding| Channels
    Receipt -->|scheduled feedback or direct completion| Caller
    Prepare -->|discard or invalidation| Release["Release preparation"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Registration and validation

The [UI app entry](Tree/UI/UIActionApp.swift) publishes its identity, bundled instructions, Actions and read-only State declarations. The business assembly binds those readers to its live scene. Window capture exposes shared original media through the presentation State.

The [capability tree](#capability-tree) records the functions installed by the host. Configuration rejects missing required App bindings, duplicate definitions, invalid metadata and catalog overflow. Optional installation capabilities appear only when connected. Missing caller services leave the installed declarations intact. Catalog readers receive immutable descriptors. See the [lifecycle matrix](../README.md#action-lifecycle-responsibilities).

`prepare` resolves the call view, validates envelope shape and any explicitly supplied pure validator, resolves dynamic resources and budget, and retains the invocation behind a single-use PreparedAction. The credential is bound to the root's catalog revision. The [execution Shell](Support/Shell/README.md) owns Channel ordering and paired-phase dependencies. Shared Execution arbitrates resources and supplies the resource execution context. `execute` consumes the credential, verifies a live permit for declared resources and rechecks current business conditions through the actual handler. The same FunctionExecutor validates inputs, deadlines, completion/report/value output and cancellation for both call protocols.

Actions checks service availability, execution handles and live generations, native ownership, business preconditions and permits; it does not authorize role names. Shared App media has no per-role grant filter. [Managed State](Support/Contracts/ManagedState.swift) resolves shared values by installation and private values by OwnerCredential. Speech shares its speaking and listening controls across all callers. AgentTask.list is private. Both scopes support typed Channel read, observe and prompt sampling. Only a live Action can mutate its Node’s managed fields.

Direct consumers can observe installed App State paths through [State observation](Support/Contracts/README.md#observing-installed-state). An App can bind its committed changes to the same reader used by prompts. Prompt selections affect reflection only.

## Lifecycle, bounds and failures

Construction is inert. On iOS, `makeBusiness` creates the Bluetooth workflow and photo store, installs a typed preparation callback and assumes cleanup ownership even before catalog configuration. `configureBusiness` consumes the callback once. The assembly retains native surface registrations locally during installation so failures can roll them back in reverse order. Successful registrations live with navigation and window services.

App configures after foundations and starts Actions before Gateway/Agents. States are cold, configured, running, suspended, stopping, stopped and failed. Reconfiguration fails. The configured catalog may be read before start, but execution requires running state.

The root uses the canonical catalog cap of 256 registered addresses and enforces the following per-container limits. A full capacity check reports `ActionsContainerError.capacityExceeded`.

| Root limit | Capacity | What counts |
| --- | --- | --- |
| Prepared invocations | 4,096 | Credentials retained by the execution port, including reserved closing phases. Execution consumes each credential once, including when execution capacity or permit checks reject the call. Discard releases its slot. Invalidation and stop discard ordinary preparations while allowing reserved closing phases. |
| Active executions | 256 | In-flight tasks for both Action and Tool calls once they reach the shared execution port. The slot remains occupied until the task returns, including joined cancellation cleanup. |
| Long-lived workers | 8 | Workers registered at configuration and started with the root, such as camera event observation. |
| Cleanup callbacks | 32 | Shutdown callbacks registered at configuration or added through `addCleanup`. Stop runs them in reverse registration order. |

The [Execution Shell](Support/Shell/README.md) bounds concurrent admission tasks, including preparation, and applies independent capacity to queued phases and direct dispatch. Pure preparation never operates a device.

Suspension and stop close admission, cancel active calls and preserve the closing phases required for cleanup. Suspension joins the execution engine before deactivating native services. A single failure propagates unchanged. When both fail, `ActionsFailure` with code `.cleanupFailed` preserves the engine error as the underlying failure and the native error in `cleanupErrors`. A failed suspension prevents reopening. The revision check prevents a delayed resume from reopening a stopped installation.

App stops Agents and Gateway before Actions. Concurrent stop requests join one task. It waits for suspension, stops vision, shuts down the Shell and execution engine, joins selected calls, runs cleanup callbacks in reverse order and joins workers. The container releases the installed handlers, workers and native callbacks even after a cleanup failure. Repeated stops replay the same outcome.

State acceptance, animation restoration, audio drain, download admission and motor arrival have distinct completion contracts. Committed effects are not undone by later cancellation/delivery failure. See the owning domain READMEs for native bounds and [overall design](../README.md) for cross-module flows.

Effect-only handlers return Void and the execution layer emits a typed `.completed` receipt. Handlers return values for observations consumed by the model or another workflow, such as captured media identity, confirmed settings and query data. Scheduled execution records the terminal outcome before the Shell delivers it. Direct execution returns its completion to the waiting caller. Exceptions and failure reports retain their execution details.

## Limits and defaults

[Root configuration](Config.swift) owns the per-container lifecycle limits above. [FunctionContracts configuration](Support/Contracts/Config.swift) owns the shared name, argument, snapshot, catalog and execution budget limits. [Execution configuration](Support/Execution/Config.swift) owns direct call and scheduling capacity, resource budgets, result retention and observation defaults. Domain argument ranges and deadlines are defined by their capability declarations and validators, including the [Camera argument ranges](Tree/Camera/README.md#capture-settings-and-recording).

## State summaries and detail queries

Business snapshot readers and explicit detail queries share their owning services. Specific device/resource/provider/history queries retain declared parameters, bounds and real outcomes; no generic environment query or Agent-result lookup is bound into Actions. A query does not grant readiness or initiate an unspecified probe. Application summaries belong to Agents, native summaries to PlatformKit, presentation summaries to UI, and actual execution validation remains here.

NexArm action validation and planners reference PlatformKit device ranges, motion-parameter envelopes and update cadence. Actions owns gesture geometry, resource lifetime and execution-result interpretation; the native SDK owns generic position observation, packet validation and connection-wide pacing/backpressure.

PlatformKit owns NexArm device parameters, tolerances, position observations, travel estimates and native recovery classification and budgets. Actions owns effect targets, resources, execution reporting, device selection and business lifecycle. SDK hardware errors keep their native types for presentation and Action results.

## Reflexive state reads

ActionsContainer.statistics exposes native execution accounting for host diagnostics. Public State declarations live exclusively in Tree. `Diagnostics.application` projects execution counts; feature Nodes own their observations. No module-wide State registry or second snapshot tree is maintained.

State follows the existing execution-service lifetime. Camera owns capture activity and projects each transition into its presentation State and Island slot. Window visibility comes from UI; hardware telemetry comes from PlatformKit. Camera running facts are initially unknown and seeded by its owned observation worker, then maintained at native events and operation completion. Robot facts remain in the service’s latest link observation and motion owner’s memory; reading State does not initialize devices, issue feedback commands or start workers.

App supplies installation services without a caller session. Actions configures its business assembly and execution Shell and starts before Gateway and Agents. The caller receives the running ActionsContainer and separate Gateway capabilities for peer endpoints. Agents binds callbacks to the original role incarnation. The executionBindings lifecycle node retains cleanup ports through shutdown and partial-start rollback.

ActionsContainer owns camera/device scene invalidation and joined native suspension through its configured nativeForeground callback. Suspension joins executing work and native cleanup before resume; failures prevent reopening admission. Camera presentation visibility is a separate App-supplied input combined with scene admission. Agents never shuts down these execution owners.

The caller invokes listening Actions through the container. Speech commits shared intent and revision, publishes the snapshot and joins native cleanup. The perception port only manages input lifetime. A listening stop Action can finish within its own reply. Gesture and lifecycle stops use reply cancellation. [Listening design](Tree/Speech/README.md)

The UI Node binds generic window controls in the standard catalog with scheduled Actions and direct/returning Tools. WindowExecutionService delegates business lifecycle through WindowContentLifecycle; CameraCoordinator supplies the first implementation. The same UI state and finite receipts are used for model and button requests.

Camera coordinates independent photo and background visual demand over one PlatformKit capture capability. CameraActionApp binds capture and perception services explicitly; Perception uses openVision/closeVision/retryVision/flipVision in the Camera Node. Both groups use scheduled Action and direct/returning Tool policies. Business lens admission reads UI presentation ordering, then invokes the same native switch; device running/facing State belongs solely to Camera.hardware.

## Photo/video and listening coordination

ActionsBusinessAssembly connects CameraCoordinator's recording audio hold to the active VoiceSessionCoordinator and injects joined image/video export through PlatformKit.Vision. CameraRecordingSession owns recording completion and pending media independently of window mounting; speech owns listening generation/restoration. Camera, UI, PlatformKit and Storage keep separate facts and completion contracts. The fixed Capture/Video/Perception entry points remain domain-owned @Actions; scheduled Action and direct Tool projections are shared by the Camera operations. See [Camera](Tree/Camera/README.md) and [Listening](Tree/Speech/README.md).

IslandActivities provides direct Tools for publishing, updating and ending activities and requesting compact or expanded presentation. UI owns identities, layout, animation and system submission. ActionsBusinessAssembly builds a single service. Roles call with their own identity and clean up their own activities and tasks. Playback spectrum follows the actual player through a dedicated UI port.

setSceneActive joins native scene service invalidation. The Actions root and unrelated accepted work remain active. Camera and Bluetooth enforce their own foreground requirements. `setForeground(false)`, `invalidate` and `stop` close ordinary admission and cancel active non-closing work. Reserved closing phases can finish cleanup. The Speech App owns half-duplex admission and continuous capture.

## Business workflows and execution bindings

[Web](Tree/Web/README.md) owns remote browsing, inspection, navigation and screenshot execution, and the workspace render windows with their render evidence. [Editor](Tree/Editor/README.md) owns the workspace catalog page, each caller's focused workspace, current workspace files, streaming edit transactions and source windows. [Vim](Tree/Vim/README.md) edits the same caller sessions through the FunctionContracts `WorkspaceDraftAccess` port that ArtifactService implements; it owns buffers, commands, references and its window, and commits whole text-file sets at the draft generation it read. ActionsBusinessAssembly injects foundation ports and returns a task-bound streaming continuation; short literal patches validate fresh read ownership and unique matches before atomic replacement; no development model runs inside Actions. The [Workspace Node](Tree/Workspace/README.md) coordinates editor selection and Web operations through their existing services. The [AgentTask Node](Tree/AgentTask/README.md) records requirements and completion. Writer reads live States and owns model decisions and task settlement. Assistant delegates the goal. Workspace focuses the caller’s editor before opening its companion Web window. Web renders the current source through a host-injected `WorkspaceRendering` port and reports the rendered fingerprint, while Writer selects explicit rendering or per-edit streaming previews. Actions owns and joins scene preview restoration separately from scene admission, and a failed restoration is reported at its window.

Camera and Web provide their icons when creating UI windows. The foundation UI Window component owns icon admission, minimized size and native rendering.

The UI activity Tools execute producer-supplied content. AgentTask presents committed work for both owners. Assistant presents inference, synthesis and playback activity. SpeechPerception presents listening and recognition activity. Speech owns the synthesis queue, playback streams and capture-scoped recognition pipeline. VisionPerception and ApplicationControl manage photography and connection presentation.

Writer workspace commands enter through direct tools. The admitted edit returns a stream identity and structured file facts for Writer's content request. Source append/complete/abort use the host-bound ArtifactStreaming continuation with editor/stream validation and caller backpressure. Revoke closes ordinary continuation admission. Release joins actual work before retiring the editor, and Actions root shutdown provides final cleanup. Tool completion, file completion and Writer task completion are separate boundaries. Source intake checkpoints the draft independently of safe previews. Web's explicit render joins pending previews and executes complete scripts. Writer's finish requires Web render evidence for the current source and publishes once. See [Editor](Tree/Editor/README.md#editing-lifecycle).

Web can select an existing Writer session by windowID for reads, screenshots and navigation through business and native validation. Writer retains edit authorization. Composition supplies UI's root session lookup.

Writer model selection reads writerThinking, defaulting to minimum. An explicit enable selects enabled. Running executions retain their configuration snapshot. Assistant owns its separate policy.

Island business execution has one typed entry, IslandActivities.execute. Each role calls registered internal tools with its execution owner. The shared execution service validates commands and returns actual receipts; it owns no business-phase observer. Playback spectra and UI gestures/layout/lifecycle retain their specialized interfaces. See [Runtime](Tree/UI/README.md).

Caption execution gives recognition and replies independent slots. SpeechPerception opens and closes the recognition slot with setTranscript/finishTranscript. A reply owner replaces the reply slot at beginReplyTurn. Presentation guards reject stale updates, and UI retains text through playback and listening transitions. See [Conversation execution](Tree/Avatar/README.md).

Editor owns source window titles and action subtitles; Web owns render windows, the latest snapshot per workspace and their scene restoration. Writer submits names and steps through the container. Actions updates UI locally. Scene hiding preserves files and business execution and defers rendering. Restoration respects closed or minimized windows. [Editor](Tree/Editor/README.md)

Editor receives a neutral WorkspaceRepository through ActionsDependencies. StorageDatabase.WorkspaceStore coordinates current file publication and its SQL index. Actions owns editing and format validation in Editor and rendering in Web.

Camera owns memory-only photo capture, automatic latest and explicit image selections, and saving by previewID. Opening the camera and taking a photo are independent Actions ordered by the Actions Shell on the Camera Channel; takePhoto accepts a single-shot countdown without changing capture preferences. Its shared State reader supplies immutable image attachments; ordinary inspection remains metadata-only. Camera owns preview bytes, Storage owns explicit persistence, and App binds the interfaces.

History validates recorded attachment identity and reads logged request bytes only. Clearing logs removes their images and generation metadata. No history read loads State or triggers model feedback.

Camera uses memory-only preview_N references independently of saved media_N. IDs remain monotonic across reopening. Saving marks the retained original as saved; window close joins pending saves and clears originals, catalog and exposed images. Minimization and scene suspension keep the domain-owned preview state.

History.clearLogs physically deletes optional logs for one request_N or the shared database. Memory invokes the function and handles its result. Storage retains conversations, messages and business request records. UI refreshes prompt availability.

[AgentTask](Tree/AgentTask/README.md) exposes update, finish, cancel and the authenticated owner’s active tasks. Actions scopes every read and mutation. The Node commits changes through StorageTasks before publishing its private State and aggregates both owners for Island presentation. Startup seeds the Assistant list from its running row. Completion records a summary. Cancellation records a reason. Only runtime code can report failure. No task mutation changes conversation history, workspaces or message delivery. A sender uses the root send Action. The recipient admits new work, amendments and cancellation. Writer uses send for questions and verified reports. Its next empty tool turn after a question yields until a follow-up arrives. The successful retirement signal closes tracking without a second announcement.

The history UI facade receives read, pagination, summary, deletion and log-cleanup ports. Archived replies are displayed from recorded evidence.

The Speech App retires failed native capture locally and bounds recovery. Explicit user stop and lifecycle shutdown cancel the session. Failures and cleanup evidence use existing result and container interfaces. A business Action failure leaves listening active.

ActionsBusinessBindings supplies committed configuration for each Decision classification, including the local mode and optional cloud factory. The factory uses the snapshot's provider ID, model and shared credentials. UI receives read-only classification path and queue counts. Agents owns classification and cancellation policy.

Assistant publishes transient Decision feedback through the UI activity Tools. Actions executes activity publication and completion.

WebExecutionService retains the current viewport screenshot. WebActionApp exposes the retained image through its Web.screenshot State reader. ActionTreePrompt carries the description and original bytes separately from Markdown. Native inspection retains metadata only; the image stays outside MediaStore. [Web](Tree/Web/README.md)

Provider settings validate new local selections by artifact identity and store Writer's local mode separately from Decision's exclusive selection. Composition exposes the selected Decision factory. A local failure is returned to the caller. [Provider](Tree/Settings/README.md)

Speech binds [wake-name settings](Tree/Speech/Detection/README.md) in a private host directory. This keeps enrollment commands, user settings and audio references out of model discovery.

Speech detection preferences are persisted by the native settings resource service and exposed through an injected read-only composition port. Speech.Detection owns VAD segmentation. See [ModelResources](Tree/Settings/README.md).

Model resource preferences include independent speech denoising enablement. Actions owns installed-resource validation, persistence and settings transactions, and exposes a read-only preference to Agents through App. Speech.Detection prepares admitted PCM for ModelKit.

Speech registers audioID with the host through ActionsBusinessBindings before scheduling PCM and reports native playback status and monotonic timestamps. Actions joins native completion into cleanup. Agents applies actual playback intervals to speech onset criteria and uses round and interruption settlements to retire old executions.

The execution Shell exposes separate start and terminal facts for feedback-enabled calls. The terminal retains the result, effect and failure evidence. Operation interruption closes matching admissions, joins selected work and reports whether native cleanup was confirmed. Retiring operations also closes pending delivery slots. Agents owns model-round and interruption-scope feedback. Actions joins an opaque batch for its exact execution owner. See [execution feedback](Support/Shell/README.md#results-and-feedback).

Agent–Action feedback retains [ActionInvocationSnapshot](Support/Contracts/README.md): Agents captures the function/arguments before dispatch, Storage archives large snapshots, and the terminal result carries the value through success/failure. Actions continues to own business execution and real completion. Camera and NexArm external facts use producer-owned media/state listeners injected through existing ports.

Binding indexing and execution descriptor projection belong to Support/Call/ActionBinding.swift. The root delegates those pure algorithms while retaining capacity limits and ownership of prepared credentials and running tasks. Only the container mutates the cleanup list. Public callers register additional operations through `addCleanup`.

## Shared app-owned media State

Multimodal State belongs to its app and is shared by all consumers that load its node. Bound State reads take no scope, session or Agent identity. A snapshot assembles current text and all available raw attachments without requiring a context binding or per-State grant. Model-request filtering belongs to the consumer. CameraPreviewStore holds photos in memory. CameraRecordingSession owns one temporary movie and publishes whole-clip facts with time-labelled sampled stills. Closing Camera joins pending work and clears both preview States. Explicit save publishes originals to the App album through MediaStore. Existing resource leases, hardware execution ownership, generation checks and native rendering validity remain execution/lifecycle mechanisms rather than media ownership.


## Business presentation ownership

Built-in camera, device, voice and settings notices carry English source copy through their existing presentation ports. UI resolves the notices for the selected application language. Bluetooth transport evidence, audio recovery errors, and MOSS validation reports use English. Execution identifiers, structured results and cancellation retain their existing meanings.

UI exposes window operations and capture at its root. UI.Toast, UI.Island and UI.Navigation load their own actions and observations on demand. Expression is an independent root with direct Actions; Avatar owns caption, gaze, voice indicators and feedback. Settings owns provider and model workflows. History supplies record data to its caller. Settings.Bluetooth owns the Home connection indicator, and Camera owns pose output. Native page navigation, forms and rendering belong to UI. RuntimePresentation lives in Composition and coordinates weak attachment lifetime and forwarding to these app-owned presenters. It contains no expression-wait, Bluetooth revision or pose-validation business logic.

Device exposes clock, locale, power, network, permission, audio and accessibility facts as direct State members using PlatformKit.NativeDeviceCapabilities. Composition injects the existing typed native operations and selected application language. System locale and application language remain separate. Unknown facts remain unknown. Prompt sampling renders a reader failure at its State path and continues with the other States. Device's State-only branches use the same load/unload and final context protocol as other apps. Expression and Device declare no startup paths, required modules or residency policy; Agents selects initial loading in its own configuration.
