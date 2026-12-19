# Agents Support — Cognitive adapters and shared mechanisms

Support connects role code to communication, execution, context, chat and configuration. Role-specific policy lives with the Assistant, Writer and deterministic role implementations.

## Ownership and compilation

Support owns reusable cognitive authorization, input/execution correlation, routing, result projection, failures, configuration, Chat, Context and communication. Role-private schemas and business policy stay in the role directory. Core compiles independently as AgentCore with FunctionContracts. Agents binds the public ActionsContainer and its execution contract at composition. Gateway public APIs carry peer messages.

Module-wide [host bindings](../AgentHostBindings.swift) and [runtime ports](../AgentRuntimePorts.swift) belong to the Agents root. Support implements their reusable adapters. Assistant owns its [conversation orchestration](../Assistant/README.md), history selection, speech port and Decision presentation.

## Root files

| File | Responsibility |
| --- | --- |
| [RuntimeLogProjection.swift](RuntimeLogProjection.swift) | Passive Action execution, Agent control and Agent/Task log projection with localized app-owned copy. |
| [AgentOutputRouter.swift](AgentOutputRouter.swift) | Shared producer identity, frozen call contracts, ordered model access reports, settlement and cancellation. |
| [AgentRuntimeAssembly.swift](AgentRuntimeAssembly.swift) | Binds peer transport and local execution with one admission authority. Owns isolated observation sessions. |
| [CapabilityCoverage.swift](CapabilityCoverage.swift) | Startup implementation coverage using explicitly supplied local-tool paths. |
| [AgentConfigurations.swift](AgentConfigurations.swift) | Validated packaged role declarations, public descriptions and the immutable installed Actions catalog (AgentFunctionCatalog). |
| [AgentContainerLifecycle.swift](AgentContainerLifecycle.swift) | Coalesced startup/transition/cleanup/shutdown, revision fencing and retained failure. |
| [AgentTriggerRuntime.swift](AgentTriggerRuntime.swift) | Foreground rule lifetimes, State sampling, timed windows and single-candidate retries. |
| [AgentUIRequests.swift](AgentUIRequests.swift) | Long-lived ordinary/control consumers, cancellation/deadlines and original reply completion. |
| [IndependentOutputWorkflow.swift](IndependentOutputWorkflow.swift) | Bounded independent output consumers, structured delivery and ordered publication queues. |
| [AgentIslandPublication.swift](AgentIslandPublication.swift) | Revisioned UI Island publication through internal Tools. |
| [AgentRuntimeLogWorkflow.swift](AgentRuntimeLogWorkflow.swift) | Lifecycle and failure evidence, plus Actions observations for the runtime log. |
| [ContainerFailureChannel.swift](ContainerFailureChannel.swift) | Bounded failure journal, classification/suppression and delivery without recursive reporting. |
| [AgentModelImage.swift](AgentModelImage.swift) | Shared model image limits and PlatformKit JPEG preparation for request attachments. |
| [ContainerInputMetrics.swift](ContainerInputMetrics.swift) | Opt-in content-free timing and rejection diagnostics. |

## Foreground Trigger runtime

The runtime installs up to 32 Swift rules from the owning role. A rule has up to 64 State paths. Observable dependencies use the Actions watch contract; read-only data can join evaluation when another source or a clock wakes it. A rule samples its current dependencies, evaluates the predicate and offers one occurrence to typed role admission. The initial sample of an unscheduled rule establishes its baseline. Foreground entry can evaluate an open time window. A timed rule offers a match once per window, even if the scene leaves and returns during that window.

Busy admission retains one candidate per rule until its original deadline and uses a short timed retry to resample. Invalid predicates, expired time windows and scene invalidation discard that candidate. Admission receives a predicate that checks the foreground generation, current notification revision and deadline just before the workflow starts. The runtime owner invalidates the generation on foreground loss and joins its tasks during cleanup. Role workflows must co-operate with cancellation.

## Subdirectories

| Area | Responsibility |
| --- | --- |
| [Chat](Chat/README.md) | Model driving, recording, neutral message/result projection and templates. |
| [Context](Context/README.md) | Private transactional task state and read-only container context collection. |
| [Communication](Communication/README.md) | Peer ports, cross-role business values, typed messages and fixed-task admission. |
| [Execution](Execution/README.md) | In-process Actions and Tool dispatch, projections and execution feedback. |
| [Core](Core/README.md) | Independent cognitive identity/input/output, parsing and generic runtime contracts. |

The [audit inventory](../../../docs/requirements/technical/Agents-Support-Cleanup.md#source-inventory) records file-level responsibility; the [ownership plan](../../../docs/requirements/technical/Agents-Responsibility-Boundaries.md) records the separation rationale. The current contracts are maintained here and in the owning directory READMEs.

## Interfaces and flow

AgentActionPorts provides an owner registry, catalog and direct executor. Scheduling hosts also supply the Shell. The router registers a verified State consumer at binding and passes the same credential to model Tools and scheduled Channels across sessions. AgentManager maps an incarnation and interaction to a fresh execution handle. The router uses that handle for scheduled work, direct Tools and resource control. Feedback verifies the exact registered route before delivery. Closing one session retires its handles, Channels, pending rounds and resources without selecting a sibling interaction. After role and transport cleanup join, the router revokes the live grant. The type domain survives in Actions. AgentOutputRouter reserves a round key before asynchronous start. RootChannel binds the credential and the optional service references supplied by ChannelDependenciesProviding. Context commands require an effective role catalog, a matching active round and a live owner grant. Service providers confer no authority. A missing service is reported by the admitted Action. The trusted adapter supplies original input metadata at start. The router installs the manager-checked lease in the shared Shell and passes the correlated batch to RootChannel.start. Round owns ordered admission and scheduled results. AgentOutputRouter calls Round.end on actionsSubmitted and reuses its settlement when Assistant reports roundFinished after joining its Tools. A matching Assistant roundAborted control cancels that handle and joins cleanup before terminal feedback. The router checks effective capabilities and input identity, retains role correlation and publishes one terminal outcome with the scheduled Action results.

```mermaid
flowchart LR
    Roles["Role-owned consumers"] --> Support
    App["App-bound host ports"] --> Support
    Support --> Gateway["Gateway public capabilities"]
    Support --> Foundations["Model / storage / UI capabilities"]
    Support --> Core["AgentCore"]
```

```mermaid
flowchart LR
    Input["Peer messages / direct input"] --> Role["Role policy"]
    Role --> Context["Context / Chat"] --> Output["AgentOutputRouter"]
    Output --> Peer["AgentPeerOutputPort"] -->|peer messages| Gateway
    Output --> Local["AgentExecutionPort"] -->|Action / Tool / Control| Actions["ActionsContainer"]
    Actions --> Results["Correlated execution results"]
    Results -->|in-process Action feedback| Role
    Results --> Caller["Waiting Tool caller"]
    Results --> Logs["Passive localized presentation"]
```

Roles produce OutputEnvelope with the original processing identity. AgentOutputRouter checks producer incarnation and the frozen model call schema. Action calls enter the live Shell round. The Shell dispatches System.prompt edits at admission and routes business work to its scheduler. Tool calls run through the direct execution interface and return completion to the caller. Inputs, ongoing work and receipt delivery retain the original owner and batch IDs. Explicit cancellation joins the matching work.

AgentRuntimeAssembly captures AgentActionPorts with the catalog and both ActionsContainer.executionPorts from the same installation. Only the Shell holds scheduling authority in that pair. Rejecting a Tool request leaves the scheduled scope intact. AgentRuntimeAssembly binds scheduled start, control and terminal callbacks from ActionsContainer to AgentExecutionFeedbackDelivery. The result path checks the original role incarnation and session. Transient delivery backpressure asks Actions to retry the terminal through its result ledger. A closed role discards further feedback for that incarnation.

AgentPeerTransport registers peer endpoints and Gateway carries addressed messages and publications from AgentPeerOutputPort. AgentExecutionPort handles local dispatch and round settlement. Mixed role streams use AgentOutputBinding to route each envelope to its owning port. Isolated observation scopes receive no AgentActionPorts. They keep the peer transport and lifecycle sink. Execution requests and lease access throw ActionSchedulingError.unavailable before acquiring a Channel or retaining invocation evidence. Their execution snapshot contains local outputs and no scheduled records.

<a id="lifetime-bounds-and-failures"></a>

## Lifetime, capacity and failures

Suspension and shutdown retire the active Channels of registered owners. Shutdown also closes owner resources. When an owner retires during lease acquisition, the router tries to release the new lease. If release fails, NativeCleanupFailure preserves the original validation or cancellation error followed by the release error.

A structural admission failure fences the affected round before AgentOutputRouter cancels its scheduled scope. Later Actions receive unstarted cancellation outcomes with the original cause. The submission marker skips sealing and the final marker joins cancellation and reports the original failure with any cleanup error. Tools and unrelated rounds keep their own admission paths.

AgentOutputRouter propagates resource cleanup failure to the caller of session cancellation after all scheduled and direct work joins. Endpoint retirement and shutdown publish resource failures through the output failure observer.

AgentContainerLifecycle retains at most one startup, transition, cleanup and shutdown worker. Concurrent calls coalesce; failed/cancelled startup joins cleanup. Admission closes before invalidation transitions, revisions fence stale foreground reopening and transition/cleanup failure remains observable on later stop.

consumeUI defaults to one ordinary worker, supports at most four explicitly selected concurrent workers, and retains one separate control worker/slot. Requests carry cancellation handles and a 120-second deadline. Shutdown cancels/joins every child and closes only the matching consumer token. AgentUIExecution bounds active requests and retained outputs per request to 64 each; outputs belong to their transaction or stream, never both.

The shared output dispatcher accepts up to 512 envelopes per lane. IndependentOutputWorkflow requests 256 slots for scheduled work and submits publications to Gateway in producer order with a 16-item buffer per publication channel. SpeechPerception declares separate channels for voice activity, ASR, keyword matches and sound location. Directed communication uses Gateway requests. Action Control and Tool dispatch call Actions directly. One structured task group bounds independent deliveries to 128 per stream. AssistantGenerationTransport owns model round boundaries. Overflow fails explicitly and closure cancels and joins consumers. [Gateway ordering](../../Gateway/README.md#signal-channel-ordering)

ContainerFailureChannel retains 128 records, 64 pending deliveries and eight latest-snapshot observers. Oldest eviction has explicit counters. One worker preserves delivery failure without recursive reporting; stop joins delivery before closing observers. First/latest occurrence and repeat count are historical evidence, not current health authority. NativeFailureClassification handles model/platform lifecycle admission failures; suppression retains evidence and cleanup failures stay publishable. AgentOutputRouter classifies cognitive execution failures; the Actions Shell owns neutral execution and result-ledger evidence. Pure cancellation is distinct from mixed or real failure.

AgentRuntimeLogWorkflow bounds pending failure events to 100 with explicit rejection accounting, and joins observation/delivery workers on shutdown. Role shutdown stops only owned work, never borrowed global scheduling/transport. App retains terminal and cleanup bindings until downstream roots have stopped.

## Task authorization and internal completion

AgentExecutionPort.call with internal delivery checks the declared private grant and requires no roundID. Actions owns resource admission and business execution. AgentExecutionPort.call returns completion to its caller. execute uses the registered protocol feedback policy. Both preserve the original owner.

Task retirement is bound to the registered executor. AgentOutputRouter closes grant admission, joins or cancels existing work according to terminal status, then revokes the admission generation. AgentPeerTransport records successful local retirement for diagnostics. Already missing grants from cleanup/restart can converge without fabricating an active grant.

Writer reserves execution authorization as it admits a new root message. The port authenticates message/session/both incarnations; failed business admission rolls back that grant. Progress/terminal events retain the bound scope. Writer owns its report worker and joins it during pause/stop; reports are published once without redelivery, and user notification has an independent worker. AgentOutputRouter depends only on AgentMessageRepository for communication trace records, without Task/workspace ownership APIs.

<a id="agent-owned-island-publication"></a>

## Shared Island transport

Each publishing role owns an AgentIslandPublication worker. Roles provide IslandContent or an end intent. The fixed tools UI.Island.present and UI.Island.end run independently of the model’s mounted UI nodes. One immutable in-flight command and one replaceable latest pending command use stable activity/session identity and increasing revisions. The role-owned worker starts a fresh request chain even when a request handler submits the display update. Failed publication retains bounded evidence and retries latest state every 500 ms. Stop closes admission, cancels and joins the worker, then joins the final registered end call before producer retirement. Actions supplies its execution deadline and cleanup failure remains visible.

Shared permissions/bind helpers own internal-tool declarations, trusted identity and result checking. Content, timing, terminal fences and response handling remain role-owned. SpeechPerception, Assistant, VisionPerception and ApplicationControl do not publish for each other. App-bound audio callbacks report actual audioID start/end facts only. UI owns selection/layout/animation.

## State, configuration and localization

AgentPromptRegistry closes session handles while Actions retains the owner’s selection. Diagnostics uses the handle’s credential. AgentRuntimeLogWorkflow samples the [visible role tree](Context/README.md#request-flow) once per refresh. It passes bounded display text and ordered image bytes from each sample to UI. JSON fragments and empty collections remain explicit. A read or formatting failure yields a failed row with the bounded Action report description and leaves sibling rows readable. Private workflow data stays with the role. See [Actions context consumption](../README.md).

AgentConfigurations validates role-owned v17 resources (category, identity, peer channels and Actions startup paths), then projects an AgentCore configuration. Public descriptions are loaded from role-owned localized Markdown and limited to 2,048 UTF-8 bytes each; the delegation overview is limited to 8,192 bytes and uses the actual communication adapter and caller permissions. It never loads peer private instructions. Runtime availability comes from State. Category is preserved by effective-capability projection; temporary registry-only configuration explicitly uses perception without registering a role or inventing category policy.

The loader validates the role descriptor, communication contracts and startup Action paths. Role-owned native tools check the calling role. App workflow instructions come from the loaded tree.

RuntimeLogProjection accepts AppLanguage; production App composition supplies the existing selected-language reader. AgentRuntime supplies the same selection to AgentRuntimeLogWorkflow. UI.Shared owns English-keyed translated copy and format strings. Canonical paths, raw business values, protocol strings and producer diagnostics remain unchanged. Projection captures language when the record is created; retained records are evidence, not a live retranslation store.

The default internal-action filter covers transcript/reply captions, voice/listening state and Island presentation. Successful runtime maintenance is hidden unless requested; real failures remain visible under existing diagnostic policy. Presentation filtering never changes authorization or execution.

Signal requests are bound to the live role's registered typed handler. Gateway owns event FIFO tails, per-consumer capacity, retained bytes, optional observer branches and cancellation/join; AgentPeerTransport binds explicit static declarations and generic consumer-owned subscription handles, and projects passive diagnostics. It owns no task observation table; publishing never binds, starts or probes a consumer. AgentMessaging.send returns the direct Reply without an inbox receipt. Fixed-task roles bind this port rather than pumping an independent communication stream. Consumer assembly installs the generic stop observer before binding endpoints, so even idle static listeners retire with their role. Startup validates static source/publication pairs and real role handlers without probing online instances. Each role declares its named send and pubSub bindings in channels. The separate feedback list selects local execution callbacks. Public model directories are derived from enabled code adapters.

AgentRuntimeAssembly injects the validated production request/event implementation catalogs into AgentPeerTransport. Isolated observation sessions use role-supplied receive handlers and independently assembled contracts, so test/observation Agent IDs do not select unrelated production role types. `call` returns the authenticated result to the waiting native caller. `execute` routes ordinary Tool feedback to the registered continuation when the declaration requires it.

AgentPeerTransport reports completed publication branches through the assembly-provided settlement callback, including delivered and rejected recipients; publication itself still returns admission only. The runtime uses this fact to retire failed or unobserved speech finals, without forwarding text outside Gateway or changing recipient authorization.

OutputExecutionResult exposes the captured invocation for direct native callers. Output diagnostic retention is bounded by both 256 results and 32 MiB original invocation bytes, evicting oldest evidence with a counter. Durable archive references and business records remain authoritative for replay.

AgentPeerTransport binds addressed receivers, publishers and subscribers at role startup. AgentOutputRouter sends business signals on the channel named in the caller’s declaration. [channel declaration contract](../README.md#channels)
