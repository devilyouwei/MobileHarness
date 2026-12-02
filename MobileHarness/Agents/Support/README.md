# Agents Support — Cognitive adapters and shared mechanisms

Support connects role code to communication, execution, context, chat and configuration. Role-specific policy lives with the Assistant, Writer and deterministic role implementations.

## Ownership and compilation

Support owns reusable cognitive authorization, input/execution correlation, routing, result projection, failures, configuration, Chat, Context and communication. Role-private schemas and business policy stay in the role directory. Core compiles independently as AgentCore with FunctionContracts; other sources compile as Agents and use Gateway public APIs and selected foundations, without Actions, CallRuntime or ExecutionRuntime implementations.

Module-wide [host bindings](../AgentHostBindings.swift) and [Gateway ports](../AgentGatewayPorts.swift) belong to the Agents root. Support implements their reusable adapters. Assistant owns its [conversation orchestration](../Assistant/README.md), history selection, speech port and Decision presentation.

## Root files

| File | Responsibility |
| --- | --- |
| [RuntimeLogProjection.swift](RuntimeLogProjection.swift) | Passive Action execution, Agent control and Agent/Task log projection with localized app-owned copy. |
| [ActionDispatcher.swift](ActionDispatcher.swift) | Submits scheduled Actions and delegates finish and cancellation to the execution engine. |
| [ActionExecutionTransport.swift](ActionExecutionTransport.swift) | Bound Action, Tool and Control request client and per-caller terminal handlers. Connects the Actions endpoint and uses an injected management port for resources and cleanup. |
| [ToolDispatcher.swift](ToolDispatcher.swift) | Direct Tool calls, fresh execution attachments, caller-owned replies and optional addressed feedback. Internal callers can consume resourceBusy directly without publishing a runtime failure. |
| [ExecutionRouter.swift](ExecutionRouter.swift) | OutputValidator permission checks and side-effect-free output classification. |
| [OutputExecutionResult.swift](OutputExecutionResult.swift) | Cognitive execution outcome, direct response and UI transaction result values. |
| [InputGateway.swift](InputGateway.swift) | Bound role endpoints, semantic communication checks, direct replies and result delivery. |
| [OutputGateway.swift](OutputGateway.swift) | Producer identity, frozen capabilities, Task authorization, dispatch, execution scope retirement and failure ownership. |
| [GatewayProjections.swift](GatewayProjections.swift) | Cognitive-to-neutral invocation/envelope and neutral-to-cognitive outcome conversion. |
| [AgentGatewayAssembly.swift](AgentGatewayAssembly.swift) | Gateway assembly, scoped observation lifecycle and Action feedback adapters. |
| [CapabilityCoverage.swift](CapabilityCoverage.swift) | Startup implementation coverage using explicitly supplied local-tool paths. |
| [AgentConfigurations.swift](AgentConfigurations.swift) | Validated packaged role declarations, public descriptions and the immutable external/local function catalog (AgentLocalTool, AgentFunctionCatalog). |
| [AgentSkillLoader.swift](AgentSkillLoader.swift) | Skill dependency expansion, owner checks, function binding and teaching. |
| [AgentContainerLifecycle.swift](AgentContainerLifecycle.swift) | Coalesced startup/transition/cleanup/shutdown, revision fencing and retained failure. |
| [AgentUIRequests.swift](AgentUIRequests.swift) | Long-lived ordinary/control consumers, cancellation/deadlines and original reply completion. |
| [IndependentOutputWorkflow.swift](IndependentOutputWorkflow.swift) | Bounded independent communication/round consumers and shared Island publication transport. |
| [AgentRuntimeLogWorkflow.swift](AgentRuntimeLogWorkflow.swift) | Root-owned Agent/Task observations and bounded failure delivery. |
| [ContainerFailureChannel.swift](ContainerFailureChannel.swift) | Bounded failure journal, classification/suppression and delivery without recursive reporting. |
| [AgentInputMetrics.swift](AgentInputMetrics.swift) | Opt-in content-free timing and rejection diagnostics. |

## Subdirectories

| Area | Responsibility |
| --- | --- |
| [Chat](Chat/README.md) | Model driving, recording, neutral message/result projection and templates. |
| [Context](Context/README.md) | Private transactional Task/Skill state and read-only container context collection. |
| [Communication](Communication/README.md) | Cross-role business values, typed messages and fixed-task admission. |
| [Core](Core/README.md) | Independent cognitive identity/input/output, parsing and generic runtime contracts. |

The [audit inventory](../../../docs/requirements/technical/Agents-Support-Cleanup.md#source-inventory) records file-level responsibility; the [ownership plan](../../../docs/requirements/technical/Agents-Responsibility-Boundaries.md) records the separation rationale. The current contracts are maintained here and in the owning directory READMEs.

## Interfaces and flow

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
    Input["InputGateway / direct input"] --> Role["Role policy"]
    Role --> Context["Context / Chat"] --> Output["OutputGateway"]
    Output --> Policy["Validation / routing"] --> Dispatch["Action / Tool / communication"]
    Dispatch --> Projection["Neutral execution call"] --> Transport["Gateway"]
    Transport --> Results["Authenticated execution results"]
    Results -->|Action feedback| Input
    Results --> Caller["Waiting Tool caller"]
    Results --> Logs["Passive localized presentation"]
```

Roles produce OutputEnvelope with local processing identity. OutputGateway authenticates producer/incarnation, frozen decision/Skill catalog and Task scope. The producer selects the route with the authorized call type. An ActionCall supplies the Channel name. The Actions Shell accepts the call on the source Agent’s main FIFO. When that FIFO releases it, the call joins the shared business Channel in release order across callers and rounds. The ordered sender can submit the next token after admission, including during a timed wait. Shell retains the queued call and resolves its resources. Scope cancellation revokes outstanding transport admissions before joining Actions cleanup. ToolCall uses DirectExecutionDispatcher and runs independently of other ToolCalls subject to resource admission. A packaged Tool binding rejects the Channel field. Its request and result still use the declared Gateway Signal channels. A producer can await each Tool completion before submitting the next. Gateway does not repeat cognitive authorization. Revocation explicitly cancels the matching execution scope.

InputGateway registers role endpoints. Broadcast requires exact subscription; directed messages and runtime feedback require declared inputs. OutputGateway constructs broadcast metadata from registered contracts. Gateway transports opaque payloads under its own endpoint/envelope/capacity/scope checks. Model context selection is separate.

All roles share the call adapter and receive terminal values from the same authenticated Actions sender over `tool.call.result.v1` or `action.call.result.v1` according to the original call. The result handler bound on the issuing role checks the Actions sender, owner incarnation, session and execution ID. Execution start and control events cross the same endpoints through `action.execution.event.v1`. InputGateway validates an Action result's owner and locally supported input, then delivers the projected input locally to that role. A Tool result resolves the original caller's bounded entry keyed by the execution owner, original input, optional round and execution ID. For perception calls the requesting workflow consumes the value locally. A camera or settings transaction can advance its next step directly from this value. The entry exists for the request lifetime and is released on completion, cancellation or failure. Action/Tool completion values are in-process values retained by the execution or waiting request, with no observation-byte quota.

OutputGateway correlates model-round start and terminal events with the initiating input. It joins session-scoped cancellation with action admission, direct work, scheduled cleanup, and per-round delivery before sending the interruption terminal. Assistant code selects unified local execution feedback. InputGateway preserves the per-call legacy projection for roles declaring it.

The output adapter derives stable, domain-separated execution tokens for rounds, Tasks and inputs. A round opens and seals a batch on each call lane. Agents retains the original round ID in its own feedback correlation. Open rounds, branch settlement handles and failure evidence are keyed by that ID and the original endpoint, incarnation and session. Task grants hold execution groups and the original executor identity through cancellation and completion. A Tool without a model round has its own caller-bound completion. A definite pre-admission rejection carries the original call identity and has no execution ID. A Send timeout records a delivery failure, leaving execution status unconfirmed.

AgentGatewayAssembly receives SignalTransport and GatewayAdmission and prepares cognitive communication. App configures GatewayContainer and supplies the Actions host for ActionExecutionTransport to connect to transport. Observation scopes expose independent Signal ports. Camera/device ports exclude scene, root shutdown and native idle-join controls.

<a id="lifetime-bounds-and-failures"></a>

## Lifetime, capacity and failures

OutputGateway propagates resource cleanup failure to the caller of session cancellation after all scheduled and direct work joins. Endpoint retirement and shutdown publish resource failures through the output failure observer.

AgentContainerLifecycle retains at most one startup, transition, cleanup and shutdown worker. Concurrent calls coalesce; failed/cancelled startup joins cleanup. Admission closes before invalidation transitions, revisions fence stale foreground reopening and transition/cleanup failure remains observable on later stop.

consumeUI defaults to one ordinary worker, supports at most four explicitly selected concurrent workers, and retains one separate control worker/slot. Requests carry cancellation handles and a 120-second deadline. Shutdown cancels/joins every child and closes only the matching consumer token. AgentUIExecution bounds active requests and retained outputs per request to 64 each; outputs belong to their transaction or stream, never both.

IndependentOutputWorkflow submits publications to Gateway in producer order with a 16-item buffer per publication channel. SpeechPerception declares separate channels for voice activity, ASR, keyword matches and sound location. Directed communication, ActionControl and Tool dispatch use concurrent Gateway requests. The producer work pool bounds active requests to 128. Action round and wait boundaries join their own work. Overflow fails explicitly and closure cancels and joins consumers. [Gateway ordering](../../Gateway/README.md#signal-channel-ordering)

ContainerFailureChannel retains 128 records, 64 pending deliveries and eight latest-snapshot observers. Oldest eviction has explicit counters. One worker preserves delivery failure without recursive reporting; stop joins delivery before closing observers. First/latest occurrence and repeat count are historical evidence, not current health authority. NativeFailureClassification handles model/platform lifecycle admission failures; suppression retains evidence and cleanup failures stay publishable. OutputGateway classifies cognitive execution failures; the Actions Shell owns neutral execution and result-ledger evidence. Pure cancellation is distinct from mixed or real failure.

AgentRuntimeLogWorkflow bounds pending failure events to 100 with explicit rejection accounting, and joins observation/delivery workers on shutdown. Role shutdown stops only owned work, never borrowed global scheduling/transport. App retains terminal and cleanup bindings until downstream roots have stopped.

## Task authorization and internal completion

GatewayOutputConsumer.callInternalTool requires the registered role's internalTools and no roundID. Agents checks role permission, Gateway transports the request and Actions owns resource admission and execution. Actual results return to the internal caller. All callers may use `callTool` to receive their own value or completion, including Tools with a completion-only catalog policy. `execute` and `executeReturning` preserve local ToolResult continuations for roles that declare them. These continuations use the original bound owner and require one trip through Gateway for each direction.

Task retirement is bound to the registered executor. OutputGateway closes grant admission, joins or cancels existing work according to terminal status, then revokes the admission generation. InputGateway records successful local retirement for diagnostics. Already missing grants from cleanup/restart can converge without fabricating an active grant.

Writer may request execution authorization after admitting a new ordinary message. The port authenticates message/session/both incarnations; failed business admission rolls back that grant. Progress/terminal events retain the bound scope. Writer owns its report worker and joins it during pause/stop; reports are published once without redelivery, and user notification has an independent worker. OutputGateway depends only on AgentMessageRepository for communication trace records, without Task/workspace ownership APIs.

<a id="agent-owned-island-publication"></a>

## Shared Island transport

IndependentOutputWorkflow owns AgentIslandPublication. Roles provide IslandContent or an end intent. One immutable in-flight command and one replaceable latest pending command use stable activity/session identity and increasing revisions. The role-owned worker starts a fresh request chain even when a request handler submits the display update. Failed publication retains bounded evidence and retries latest state every 500 ms. Stop closes admission, cancels and joins the worker, then joins the final registered end call before producer retirement. Gateway supplies its deadline and cleanup failure remains visible.

Shared permissions/bind helpers own internal-tool declarations, trusted identity and result checking. Content, timing, terminal fences and response handling remain role-owned. SpeechPerception, Assistant, VisionPerception and ApplicationControl do not publish for each other. App-bound audio callbacks report actual audioID start/end facts only. UI owns selection/layout/animation.

## State, configuration and localization

AgentStateBindings projects producer Business for model callers. Loaded Skills select the paths. Shared Context enforces exact-path/session/size contracts and multimodal assembly. App injects complete State inspection and scoped camera preview/reset. AgentBusinessBindings.readWebScreenshot supplies scoped current web images; producers own image lifetimes. Context/Chat select attachments through Skills and do not recover media from Action receipts. There is no generic Actions environment/result reader.

AgentConfigurations validates Catalog-indexed v15 resources (category, identity, communication, states and optional model skills), then projects AgentCore v11 configuration. Public descriptions are loaded from role-owned localized Markdown and limited to 2,048 UTF-8 bytes each; the delegation overview is limited to 8,192 bytes and uses the actual communication adapter and caller permissions. It never loads peer private instructions. Runtime availability comes from State. Category is preserved by effective-capability projection; temporary registry-only configuration explicitly uses perception without registering a role or inventing category policy.

The loader checks the role’s protocol directory before reading a package or using its cache entry. Dependencies resolve within that directory. AgentSkillLoader expands dependencies, binds functions and reads required useInstructions. Root AgentContracts supplies role-owned local native declarations and owner identities to the immutable AgentFunctionCatalog installed in AgentConfigurations. Shared loading checks the declared owner and native protocol before caching or exposing a Skill. Registry construction checks the owner again; absent/wrong owners and Action bindings for local Tools fail. External/local path collisions, duplicate declarations and conflicting reinstallation fail. CapabilityCoverage excludes only exact locally executed paths explicitly supplied by root composition, bounded to 128 paths; the exemption grants no execution permission. Owner-restricted Skills are visible/loadable only under the matching trusted role identity; shared discovery lists ownerless Skills. Writer composes its private Skills locally. Local role tools use the same validated parameter declarations and their explicit local coverage declarations. Task scope execution is required; missing legacy required fields are not fabricated.

RuntimeLogProjection accepts AppLanguage; production App composition supplies the existing selected-language reader. AgentRuntime supplies the same selection to AgentRuntimeLogWorkflow. UI.Shared owns English-keyed translated copy and format strings. Canonical paths, raw business values, protocol strings and producer diagnostics remain unchanged. Projection captures language when the record is created; retained records are evidence, not a live retranslation store.

The default internal-action filter covers transcript/reply captions, reply waiting, voice/listening state and Island presentation. Successful runtime maintenance is hidden unless requested; real failures remain visible under existing diagnostic policy. Presentation filtering never changes authorization or execution.

Signal requests are bound to the live role's registered typed handler. Gateway owns event FIFO tails, per-consumer capacity, retained bytes, optional observer branches and cancellation/join; InputGateway binds explicit static declarations and generic consumer-owned subscription handles, and projects passive diagnostics. It owns no task observation table; publishing never binds, starts or probes a consumer. AgentMessaging.send returns the direct Reply without an inbox receipt. Fixed-task roles bind this port rather than pumping an independent communication stream. Consumer assembly installs the generic stop observer before binding endpoints, so even idle static listeners retire with their role. Startup validates static source/publication pairs and real role handlers without probing online instances. Each role declares its named send and pubSub bindings in channels. The separate feedback list selects local execution callbacks. Public model directories are derived from enabled code adapters.

AgentGatewayAssembly injects the validated production request/event implementation catalogs into InputGateway. Isolated observation sessions use role-supplied receive handlers and independently assembled contracts, so test/observation Agent IDs do not select unrelated production role types. `callTool` returns the authenticated result to the waiting native caller. `executeReturning` preserves paired ToolResult continuation for fixed UI workflows and uses the direct value for UI reply projection only.

InputGateway reports completed publication branches through the assembly-provided settlement callback, including delivered and rejected recipients; publication itself still returns admission only. The runtime uses this fact to retire failed or unobserved speech finals, without forwarding text outside Gateway or changing recipient authorization.

OutputExecutionResult exposes the captured invocation for direct native callers. Output diagnostic retention is bounded by both 256 results and 32 MiB original invocation bytes, evicting oldest evidence with a counter. Durable archive references and business records remain authoritative for replay.

InputGateway binds addressed receivers, publishers and subscribers at role startup. OutputGateway sends business signals on the channel named in the caller’s declaration. [channel declaration contract](../Resources/AgentAuthoring.md#channels--信道声明)
