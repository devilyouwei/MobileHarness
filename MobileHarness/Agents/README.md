# Agents — Cognition, authorization and role coordination

[Development guide](AGENTS.md)

## Responsibilities and boundaries

AgentContainer is the App-scoped cognitive root. It owns AgentManager, role lifecycle, private context, Skills, Tasks, decision snapshots, Action availability, communication permissions and explicit authorization revocation. App injects Gateway communication and Actions execution capabilities and narrow host ports. Agents imports AgentCore, FunctionContracts, Gateway and selected foundation SDKs; it does not import Actions, CallRuntime or ExecutionRuntime. Agents translates private Task, round and input identities into opaque execution groups. It retains the original round in feedback correlation and binds Writer edits to an independent editor credential.

UI requests and native observations reach their responsible roles directly. Roles subscribe and process typed input; foundations never call a role or construct business Signals. Each role receives only required capabilities, without requiring every foundation root. Models support cognition; deterministic input processing does not create inference unnecessarily. Business effects use the registered execution chain rather than direct native calls.

## Direct relationships

```mermaid
flowchart LR
    App["App"] -.->|lifecycle and injected host ports| Agents["Agents"]
    UI["UI"] -->|typed requests| Agents
    Platform["PlatformKit"] -->|native observations| Agents
    Resources["Agents/Resources · packaged Agent / Skill declarations"] -->|Bundle.module| Agents
    Agents -->|inference requests| Model["ModelKit"]
    Model -->|events / failures| Agents
    Agents <-->|repositories / cache| Storage["Storage"]
    Agents <-->|bound calls, Signals and feedback| Gateway["Gateway"]
    Catalog["Actions catalog via FunctionContracts"] -->|immutable metadata| Agents
    Agents -->|diagnostics and scoped presentation values| UI
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

App binds camera/device/voice and maintenance collaboration through neutral ports. No adapter retains or searches an Actions/Gateway upstream container. The complete execution path is in the [overall design](../README.md); this diagram shows only direct neighbors.

## Agent categories

Each role declares its category in `Agent.json.category`. The loader validates it and passes it through AgentConfiguration into the immutable `AgentDescriptor.category`. [AgentCategory](Support/Core/AgentDescriptor.swift) accepts perception or cognition and requires an explicit value.

| Category | Roles |
| --- | --- |
| cognition | Assistant, Writer, Memory |
| perception | SpeechPerception, VisionPerception, ApplicationControl |

Cognition covers cognitive responsibilities. Perception includes sensory preprocessing, fast responses and deterministic execution. Model use, permissions, scheduling, queues and persistence have their own policies. Communication restrictions and per-round capability projections preserve the role category.

## Root source ownership

| File | Module-level responsibility |
| --- | --- |
| [AgentContainer.swift](AgentContainer.swift) | Public module root, role capability ownership and lifecycle. |
| [AgentRuntime.swift](AgentRuntime.swift) | Concrete role composition, single-use preparation/binding and runtime joins. |
| [AgentContracts.swift](AgentContracts.swift) | Production identities, communication schema assembly and concrete per-role request/event registrations with startup protocol validation. |
| [AgentRepositories.swift](AgentRepositories.swift) | Explicit repository dependencies supplied at composition. |
| [AgentFailure.swift](AgentFailure.swift) | Module-level structured failure and admission errors. |
| [AgentState.swift](AgentState.swift) | Module-local state snapshot, descriptor and weak-owner reader contract. |
| [AgentHostBindings.swift](AgentHostBindings.swift) | App-bound host request/binding contracts spanning role coordination. |
| [AgentGatewayPorts.swift](AgentGatewayPorts.swift) | Public cognitive Gateway configuration, capability and scoped observation contracts. |

Support owns reusable adapters and mechanisms, including Gateway assembly and observation open/close. Assistant owns AssistantChatWorker, its history/state schema, Decision policy and presentation; shared Chat owns neutral model driving/recording/message projection only. Root composition installs Writer-owned local native declarations with their owner identities. Shared configuration and coverage do not discover Writer implementations.

## Roles and internal structure

| Owner | Inputs and collaboration |
| --- | --- |
| [Assistant](Assistant/README.md) | Home text, Chat and private decision context; receives speech finals, owns asynchronous synthesis and delegates peer work by addressed messages; selects dynamic Skills. |
| [ApplicationControl](ApplicationControl/README.md) | Settings/resources/devices/diagnostics requests and device/artifact/failure observations; owns administrative and diagnostic policy. |
| [Memory](Memory/README.md) | History transactions and single-request title inference. Uses independent Tool calls and reports delegated task results. |
| [Writer](Writer/README.md) | Background authoring tasks, workspace-scoped Skills and native tool schemas, raw file streams, fixed model selections and recoverable artifacts. |
| [VisionPerception](VisionPerception/README.md) | Camera/album requests, native frame sampling, pose inference, overlay, gaze and tracking availability; owns capture/tracking intent and policy. Consumes PlatformKit position-update cadence; tracking dispatch retains only the newest pending intent. |
| [SpeechPerception](SpeechPerception/README.md) | Listening requests, native PCM, VAD/ASR and sound-source computation; owns consent/half-duplex policy and transcript messages. |
| [Support](Support/README.md) | Cognitive Gateway adapters, policy, routing, coverage, Chat, Context and common lifecycle mechanisms. |

Assistant loads ActionCall Skills into its XML catalog. Writer loads ToolCall Skills into native request tools. Both roles include active workflow instructions in their model context. Perception workflows, Memory transactions and Assistant’s internal tools use code-owned permissions.

AgentContainer installs one AgentStateBindings resolver backed by App local node reads. Loaded Skill.useStates alone controls exact paths; the producer-owned complete Business dictionary is projected. Ancestors/descendants are not implicitly read or disclosed. Generic Context/Chat remains independent of that policy. See [source mappings](Support/Context/README.md#container-context-read-path).

AgentRuntime assembles cognitive services and role hosts. Its preparation stage returns a neutral business request to App. App calls ActionsContainer configuration, passes the resulting host ports into the single-use Agent validation stage, configures the Actions engine and the Gateway transport separately, then passes both capabilities to AgentContainer for its own startup. AgentRuntime does not invoke Actions/Gateway configuration callbacks. Preparation and binding handles consume their continuation before execution; failures require scope rollback rather than retrying a partially prepared scope. Role-specific resource takeover policy is authored here and injected as opaque endpoint values. Native stop callbacks belong to the execution owner.

## Internal flow

```mermaid
flowchart TB
    Root["AgentContainer / AgentRuntime"] -.-> Roles
    subgraph Roles["Role-owned entry points"]
        Typed["Typed UI / native input"]
        Peer["InputGateway · authenticated Signals / results"]
        Role["Receiving role · local policy and lifecycle"]
        Typed --> Role
        Peer --> Role
    end
    Role -->|request-scoped context and capabilities| Support["Context / Chat / AgentCore"]
    Support -->|parsed decisions or native calls| Role
    Role -->|role, Skill and Task authorization| Output["OutputGateway"]
    Output -->|neutral envelopes| Port["Bound Gateway ports"]
    Port -->|Signals and scheduled results| Peer
    Port -->|direct completion| Role
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Native intake and semantic roles

Perception and cognition describe role responsibilities within Agents. SpeechPerception and VisionPerception consume constructor-injected native PCM/frame observations directly and produce meaningful speech/pose messages for other roles. These messages use Agents authorization and Gateway endpoint delivery; the raw stream is not an inter-role Signal. UI requests and device/model/container facts can reach their responsible role directly. Any authorized role can originate internal messages or execution requests without first passing through perception.

Perception does not require a second cognitive role for every reaction, and cognition does not require model inference for every input. A perception role may issue an authorized presentation or listening Tool Call through the shared Agents adapter, Gateway and Actions. The result returns to the original caller independently of model rounds. Read-only input subscriptions do not own capture startup or native control. The [overall input/Signal figure](../README.md#native-input-and-internal-signals) owns the complete source-to-effect and feedback view; local speech/vision READMEs own their algorithms and buffering.

## Authorization and communication

OutputGateway binds the actual producing role/incarnation and frozen decision catalog before forwarding canonical calls. Skill availability, Task grants, role communication and semantic receiver checks are entirely cognitive policy. Model-supplied parameters cannot forge producer identity. Fixed calls use their registered role descriptors. Registration does not imply authorization. Actions owns registration and authoritative business validation; the Actions Shell owns scheduling and resource validity and Gateway owns endpoint validity. The [registration-to-completion matrix](../README.md#action-lifecycle-responsibilities) defines the full chain.

InputGateway binds each role to a generic SignalTransport endpoint. Agents checks publish/send contracts and target permissions; Gateway transports opaque payloads under endpoint/envelope/capacity/scope checks. Agent A and B use independent bound endpoints on the same Gateway root. Semantic interpretation remains in the receiving role.

After Gateway admission, Skill permissions are not queried again. Revocation explicitly cancels the affected execution scope. Agents projects neutral outcomes back to cognitive causality and decides history, Task advancement and continuation. Delivery acceptance is separate from business consumption. Reply/round barriers join the relevant execution and feedback before continuation.

### Assistant delegation and executor ownership

Assistant sends a persisted, authenticated message through its peer control `send(agent_id,text)`. The receiver decides whether to start, update or stop work and owns execution, cleanup and outcomes. Delivery only acknowledges the message. See [the cross-module sequence](../README.md#assistant-agent-delegation).

Writer is the current public creative executor. It owns its control/content model workflow, local task/workspace selection, input checkpoints, Island feedback and one-shot completion reports. Ordinary progress stays in Writer presentation; Gateway direct calls reach Actions.Artifacts for deterministic file work. WriterContainer exposes records to UI and joins role-owned workers. Recovery, progress/reply policy, persistent terminal notifications and task-specific limits belong to [Writer](Writer/README.md), with conversational feedback consumption in [Assistant](Assistant/README.md#delegation-and-peer-facts). They are not implicit capabilities of every Agent or Gateway transport.

Writer's admitted edits continue through an injected ArtifactStreaming port rather than per-chunk Gateway calls. Cancel/pause/stop revoke that continuation and join model, preview and Actions release before finishing or resuming the run. Gateway tool completion only acknowledges its finite operation; it does not end the creative task. The detailed contract belongs to [Writer](Writer/README.md) and its direct execution counterpart [Artifacts](../Actions/Artifacts/README.md#editing-lifecycle).

Writer declares its [workspace read compatibility](Writer/Workflow/README.md) through the neutral Chat tool definition. The Responses adapter handles wire conversion before tool dispatch.

## Lifetime, inputs and failures

<a id="agent-container"></a>

App creates one AgentContainer and starts it after Gateway. Stable role subcontainers are internal cognitive components, not additional App roots. Startup installs declarations, context sources, coverage and typed hosts before role work begins. Root lifecycle coordinates role startup, invalidation, foreground transitions and joined stop independently of pages.

Each direct input source has a long-lived owning consumer rather than per-frame forwarding tasks. ProcessingContext carries request/session/generation/turn and causality, without granting authority. UI request/reply generations and native stream generations remain distinct. Roles own their decision, subscriptions and model producers; Actions owns actual voice/camera/device execution and interaction facades. Passive activity projection interprets Agent/Task evidence here and never executes callable effects.

Stop closes cognitive admission, cancels and joins role work, and retains original terminal/cleanup ports while Gateway and Actions drain. App releases bindings afterward. Borrowed scheduler and transport roots retain their own lifecycles. A failed cleanup prevents replacing native owners, and both primary and cleanup failures remain explicit. Conversation interruption can retain Task and Skill, while session closure releases them. SpeechPerception owns recognition lifecycle and consent. Actions restores restricted-route recognition after actual playback cleanup, subject to consent and capture identity.

Perception Agents publish observations to Cognition Agents through Gateway. Perception Agents subscribe to facts from their own upstream sources. Each Agent owns its input and execution state. SpeechPerception publishes VAD, ASR and keyword facts on three channels. AgentRuntime binds a separate local callback for committed listening consent, which lets Assistant end its continuation observation before the native stop. Assistant owns the conversation gate and the Decision for wake and interruption. See [speech input](Assistant/Input/README.md#speech-activity-and-listening-signals).

The model control that enters `quiet` settles within its originating Assistant round. Assistant cancels that input's audio through its speech producer. Host entry keeps the session interruption boundary. See [Assistant input](Assistant/Input/README.md#speaking-and-quiet).

Public containers expose UI-owned state/control interfaces and narrow role capabilities, without exposing mutable registries, raw handlers or private role state. Capacity, algorithms and failure contracts live in the linked role and [Support](Support/README.md) READMEs.

Ordinary `setSceneActive(false)` reports the scene fact, joins VisionPerception suspension and notifies Writer preview visibility; it retains SpeechPerception, Assistant/Writer inference, files and messages. It does not invoke Writer creative pause. Explicit root `setForeground(false)`/invalidation/stop retain full suspension and joined cleanup contracts. Scene restoration neither rebuilds the speech interaction nor renews revoked listening consent. See [Writer scene policy](Writer/README.md#delegation-and-scene-lifecycle).

## Reflexive state reads and disclosure

Each role container exposes its lifecycle through `business.lifecyclePhase`: registered, running, paused, stopped or failed. It reports notInstalled before role installation and stopped after teardown. Direct stateSnapshot() calls and Skill-selected reads of the same container path observe the same value.

`AgentContainer.stateSnapshot() async throws` reads only root lifecycle/health and returns six role path indices. stateReaders() binds independent weak-owner role readers using local AgentStateSnapshot, without reading private role context during discovery. Roles expose lifecycle, queue counters, installation/closure and private task/Skill counts or phases; no messages, goals, credentials or reasoning are copied into this inspection view. Root lifecycle failure is separate from normal suspension. Role State reads use Agent.residentContext() and the repository’s last initialized committed memory. They never restore persistence, wait for a pending write or trigger startup. Before initialization the context fields are unknown; Agent start retains restoration and failure ownership.

One unified resolver is installed without a path allowlist. The effective loaded Skill useStates union selects exact nodes on each real request; registration does not disclose state. BasicInteraction selects ui.home.expression and RobotInteraction explicitly adds actions.robot.motion. There is no whole-tree health/diagnostic source, implicit descendant grant, model discovery, loadState, polling or new recovery authority.

Business contains actual task phases and admitted model-preparation activity. The existing rolePhase diagnostic, installation/closure, queue/processed-input metrics and private Skill/task-view counts belong to Runtime. Speech and vision worker existence is Runtime, independent of user-visible speaking/listening or perception results. Assistant filtering is confined to its own directory, never generic State/Chat infrastructure.

AgentContainer distinguishes scene visibility from explicit role suspension, as described in its lifetime contract above. Camera/device scene invalidation, idle joins and shutdown belong to ActionsContainer. Agent camera/device ports expose business operations rather than root lifecycle controls. App configures the Gateway transport. Agents binds the execution service during startup and registers channels per live role incarnation. App supplies the Actions host separately.

AgentContainer declares foregroundModelRequirements from its role needs and current camera intent. App requests corresponding preparation steps from ModelKit. SpeechPerception owns complete session presentation availability. The failure channel classifies model/platform lifecycle admission errors as suppressed evidence, preserving cleanup failures for publication; App supplies sinks without duplicating this policy.

ApplicationControl owns fixed UI window requests through Gateway, with four independent ordinary operations and one close control slot. VisionPerception retains camera/album requests, including the camera-window shutter. Assistant's Camera and Vision Skill and ApplicationControl Skill share Window.* aliases and select ui.windows.

Background visual demand alone adds the vision model requirement. VisionPerception routes fixed photo and visual UI operations through distinct Capture/Perception Actions while retaining one request owner. Assistant selects Foundation camera State via the relevant loaded Skill; it does not infer actual device state from UI intent.

## Photo/video UI flow

VisionPerception consumes typed photo/video settings and recording controls through its existing single UI request path, emits fixed internal calls to Gateway and returns actual Action results. Assistant's `camera-and-vision` Skill routes photo/video and background vision requests through their distinct capture and perception Actions. Recording disables microphone listening, so the Skill uses a stop button or native duration limit rather than promising a voice stop. See [VisionPerception](VisionPerception/README.md) and [Assistant](Assistant/README.md).

## Role-owned presentation and speech facts

Agent task presentation belongs to the executing role: Writer publishes its creative lifecycle and AssistantExecutionSession publishes its own foreground Skill task. Both use registered Gateway Island tools with code-owned permissions, outside model-visible catalogs. Terminal state ends only the owner's activity; passive task logs are history rather than UI authority. Shared latest-value transport is described in [Support](Support/README.md); UI arbitrates all producers without interpreting role identities. Writer titles/operation subtitles similarly reach Actions-owned presentation through producer-bound Gateway direct calls.

SpeechPerception owns recognition-caption onset, VAD progress and ASR settlement. The reply caption stays until the new reply begins. Assistant combines VAD and ASR facts with its generation shutdown and Action execution feedback to decide when queued input may run.

Each role calls internal Island Tools through its own bound Gateway endpoint. SpeechPerception presents listening and recognition, Assistant presents its tasks, inference waits, synthesis and actual playback, VisionPerception handles camera input, and ApplicationControl handles connection input. Each owner consumes its internal Tool outcomes and errors. Only explicit model calls can contribute execution feedback to ReACT. [Assistant continuation](Assistant/README.md#results-history-and-continuation)

Skill-selected State can carry immutable images. Camera preview policy stays in Actions; shared Context/Chat handles scope reset, request assembly, budget protection and metadata-only audit. New user input retains images; a new dialog releases explicit selections through the owner callback.

Shared Chat combines typed State images with the original current user input and emits their identity/order/size metadata in system State. Roles do not generate a second image-only user message.

Shared output execution carries private resource-scope bindings outside model messages. VisionPerception captures the UI camera session before queuing photo operations; Actions validates it. New camera history references retain private scope metadata to prevent preview_N reuse from resolving another session.

Agent startup binds the shared communication repository to its output router before any role accepts work. Assistant owns foreground scopes and its conversation messages; Writer owns workspace tasks and its own messages. Cross-role control and completion travel through authenticated communication records, while HTTP transport evidence uses the shared deletable log. History presentation never reads another role's private task state to decide execution.

Assistant manages its foreground task with state.set and state.clear using name=task, and sends agent.task.v1 to Writer through send. Writer manages delegated work and reports agent.task.events.v1. Fixed-task executors use the same reporting contract and process terminal events by envelope kind. Writer pages through keyword matches in its library, enters an isolated workspace after explicit creation or entry, and uses a read-only presentation scope for viewing. [Writer workspaces](Writer/README.md#requests-and-editing)

## Prompt ownership and discovery

The App supplies the default prompt language through the existing Agent root. The chat worker retains it in suspended and continued rounds, Writer retains it for the delegation, and Decision and title generation capture it when starting their requests. Request assembly selects matching natural-language instructions, examples and function descriptions. Assistant loads the interruption Decision prompt for the current request language; user facts retain their original language. The model uses explicit requests and trusted user text to determine output language, with the application language as its fallback. Assistant recording and restoration share canonical source markers across both languages.

Each role owns its public description in [Resources/Agents/<Role>/Description.md](Resources/AgentAuthoring.md) and its private model instructions in its own resource directory. Support validates resource schema v15 and projects the v11 compiled contract. Assistant assembles System protocols, its own identity, Skill instructions and a public peer directory filtered by the actual instance communication policy and the shared executable delegation adapter. AgentCore renders the supplied output templates. Writer owns its content-format templates. See [resource contracts](Resources/AgentAuthoring.md).

A delegation identifies a Writer run. Its workspace is an optional edit target. Preliminary and workspace messages share a request chain, and the UI queries them separately.

Generation resolves Action and text-mapped output to registration-owned Channels. Each complete action token goes to Actions in order, including the start and end of catalog-authorized pairs. The Agent correlates a pair with a single terminal. The admission receipt lets the sender advance while the Shell owns timers, queued calls and dispatch. Camera UI inputs expose capture, saving and window controls; closing releases the photo session.

Assistant routes final speech and user input through its short-context Decision into the input queue. Authenticated peer input, Action business values and errors can enter directly. Input continues to accumulate after generation closes. Once the round’s execution and result delivery settle, Assistant freezes pending inputs for that session and supplies their identities, sources and times to the model. Actions admits tokens on the source Agent’s main FIFO and orders released jobs on shared business Channels across sessions and producers. Each Agent manages its own tasks.

Assistant and Writer commit the model request when inference starts. Queueing and preparation create no message. Actual failures are retained. Assistant briefly presents Island details for discarded and completed interruptions. Writer persists the delegation lifecycle in its execution repository.

Decision reads its own committed configuration for each classification, including the local route and optional cloud factory. The snapshot stays fixed for that classification. Actions creates a pinned model handle from the binding. Missing configuration or classification failure queues the input. [Assistant](Assistant/README.md)

AgentRuntime registers the current Actions.Web image as actions.web.screenshot through AgentBusinessBindings.readWebScreenshot. WebBrowsing selects it for shared multimodal State. Actions.Web owns the image cache and compression. Assistant reads the current screenshot through State.

Runtime log projection resolves app-owned status and issue copy through UI.AppLanguage using the App-supplied language reader. The shared adapters preserve canonical function identity, raw result values and producer diagnostics. File ownership and bounded presentation delivery are documented in [Support](Support/README.md).

Assistant produces a typed presentation value for failure of the current dedicated Decision model. AgentRuntime projects a localized error Toast and log with the input identity. Cancelled or stale inputs suppress the notice. [Decision model selection and fallback](Assistant/README.md#full-duplex-input-and-decision)

SpeechPerception consumes a saved detection-settings snapshot through its injected host port when creating a VAD session. ApplicationControl transports settings edits through authorized resource functions; see [SpeechPerception](SpeechPerception/README.md).

AgentContainer exposes foregroundDecisionModelID by reading the saved Decision route through the existing business configuration port. A selected local model is returned explicitly; cloud or inherited routing returns nil. App uses this read-only fact for foreground preparation; first-request Decision recovery remains a bounded fallback for later resource loss.

SpeechPerception receives a read-only denoising preference and ModelKit enhancement capability through root composition. Its capture-owned PCM preparation runs optional windowed denoising before VAD/ASR; role shutdown and model maintenance join the same native consumer. See [speech processing](SpeechPerception/README.md#optional-speech-enhancement).

PlatformKit supplies read-only native playback intervals. SpeechPerception selects onset and silence thresholds using the original PCM capture time. AssistantSpeechOutput manages the playback handle lifecycle supplied by Actions. [SpeechPerception](SpeechPerception/README.md)

Assistant owns the `agent.interruption.v1` communication contract and unified target-bound interruption entry. Its independent Decision scheduler emits the same control request used by authorized peers and trusted host adapters; Gateway retains communication authorization and the execution session joins cleanup. See [Assistant interruption](Assistant/README.md#unified-interruption-control).

Agent–Agent communication uses bound AgentMessaging with direct AgentRequestReply and independent Gateway event queues. AgentContracts statically registers real request handlers and required operations before any role/model activation. Module-owned external SignalListener handles remain direct inputs to their responsible role. InputGateway owns policy and authenticated role bindings. Task observation is scoped to requester/executor/session, and its failure is separate from task admission. Agents captures Action invocation snapshots before effects, and Actions retains them in success/failure feedback. The [shared execution adapter](Support/README.md#interfaces-and-flow) sends authorized calls through Gateway and receives both Action and Tool terminals from the registered Actions endpoint.

Task event producers declare their production protocols and publish on demand through identity-bound ports and do not know subscribers or their readiness. Assistant statically subscribes to Writer events from startup until role stop; its own in-memory task tracking handles producer/task/session matching and completion cleanup without opening or closing that channel. Shared Support provides generic handles and routing only; it cannot create subscriptions in response to a publication. See [Assistant](Assistant/README.md) and [communication contracts](Support/Core/Communication/README.md).

When configuration changes, App asks AgentContainer to drain affected speech, Assistant, Writer or Decision work. Writer retains existing drafts and Decision discards results from the old configuration generation. The affected roles resume once Home confirms readiness.

Perception workflows receive business Tool results at the issuing endpoint. Role Input, Workflow and Output directories own admission, processing policy and outgoing operations respectively.

## Role code responsibilities

Input subscribes to sources, validates and decodes requests, classifies signals, selects batches and owns admission. Workflow manages model requests, business steps, cancellation, recovery and follow-up work after receipts. Output constructs and dispatches calls, correlates receipts, publishes events and presents results. Role containers and registration sessions own lifecycle. State exposes snapshots, and each role owns its private request context.

All six roles use the same channel declaration schema. Business code selects input or output by protocol ID. Participating roles configure the transport name and must rename both ends together. [Channel declaration contract](Resources/AgentAuthoring.md#channels--信道声明)
