# Agents — Cognition and role coordination

[Development guide](AGENTS.md)

## Responsibilities and boundaries

AgentContainer is the App-scoped cognitive root. It owns AgentManager, role lifecycle, private context, delegation and decision snapshots. App injects ActionsContainer, Gateway peer communication capabilities and foundation ports. Role workflows consume the injected execution and context interfaces. Agents translates private Task, round and input identities into opaque execution groups. It retains the original round in feedback correlation and binds Writer edits to an independent editor credential.

UI requests and native observations reach their responsible roles directly. Roles subscribe and process typed input; foundations never call a role or construct business Signals. Each role receives only required capabilities, without requiring every foundation root. Models support cognition; deterministic input processing does not create inference unnecessarily. Business effects use the registered execution chain rather than direct native calls.

## Direct relationships

```mermaid
flowchart LR
    App["App"] -.->|lifecycle and injected host ports| Agents["Agents"]
    UI["UI"] -->|typed requests| Agents
    Platform["PlatformKit"] -->|native observations| Agents
    Resources["Role-owned resource packages"] -->|Bundle.module| Agents
    Agents -->|inference requests| Model["ModelKit"]
    Model -->|events / failures| Agents
    Agents <-->|repositories| Storage["Storage"]
    Agents <-->|peer messages and observations| Gateway["Gateway"]
    Agents <-->|direct calls, receipts, context and State| Actions["ActionsContainer"]
    Agents -->|diagnostics and scoped presentation values| UI
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

App binds camera/device/voice and maintenance collaboration through neutral ports. AgentContainer binds Actions once during startup. Accepted delegations retain executor authority across requester departure. Gateway carries addressed admission decisions and best-effort progress and terminal publications. The complete execution path is in the [overall design](../README.md); this diagram shows only direct neighbors.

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
| [AgentRepositories.swift](AgentRepositories.swift) | Conversation, execution, messaging, device and media dependencies. Actions owns task storage. |
| [AgentFailure.swift](AgentFailure.swift) | Module-level structured failure and admission errors. |
| [AgentRoleActivity.swift](AgentRoleActivity.swift) | Native role lifecycle and queue activity without private context or State metadata. |
| [AgentHostBindings.swift](AgentHostBindings.swift) | App-bound host request/binding contracts spanning role coordination. |
| [AgentRuntimePorts.swift](AgentRuntimePorts.swift) | Runtime configuration, manager, output router, installed Actions access and isolated observation contracts. |

Support owns reusable adapters and mechanisms, including Gateway assembly and observation open/close. Assistant owns AssistantChatWorker, its conversation history and typed workflow data, Decision policy and presentation; shared Chat owns neutral model driving/recording/message projection only. Root composition installs Actions declarations and their translations. Every role projects tools from this catalog and startup checks require a matching installed handler.

## Roles and internal structure

| Owner | Inputs and collaboration |
| --- | --- |
| [Assistant](Assistant/README.md) | Home text, Chat and private decision context; receives speech finals, enqueues Speech.Synthesis independently of Speech.Playback and delegates peer work by addressed messages. It consumes Actions context and invokes published commands. |
| [ApplicationControl](ApplicationControl/README.md) | Settings/resources/devices/diagnostics requests and device/artifact/failure observations; owns administrative and diagnostic policy. |
| [Memory](Memory/README.md) | History transactions and single-request title inference. Uses independent Tool calls and reports delegated task results. |
| [Writer](Writer/README.md) | Background authoring tasks, workspace-scoped native tool schemas, raw file streams, fixed model selections and recoverable artifacts. |
| [VisionPerception](VisionPerception/README.md) | Camera/album requests, paired Vision results, overlay and gaze Tools and publication of pose observations through Gateway. |
| [SpeechPerception](SpeechPerception/README.md) | Listening requests, ordered detection, recognition and sound-source facts; owns consent/half-duplex policy, admitted message publication and transcript messages. |
| [Support](Support/README.md) | Cognitive Gateway adapters, policy, routing, coverage, Chat, Context and common lifecycle mechanisms. |

Assistant alone interprets model-generated XML Action calls. Writer selects Actions-reflected tools from System, AgentTask, Workspace, Web and its chosen editing backend and adapts them to provider definitions for its control requests and streams raw content in a separate stage. Each role owns its model selection, inference stages and output contract. The authoring template covers role integration and asset ownership.

AgentPromptRegistry provides complete text/media context and observations from Actions. Agents keeps private workflow data for execution and persistence. See [Actions context consumption](Support/Context/README.md).

AgentRuntime assembles cognitive services and role hosts. Its preparation stage returns a neutral business request to App. App calls ActionsContainer configuration, passes the resulting host ports into the single-use Agent validation stage, configures the Actions engine and the Gateway transport separately, then passes both capabilities to AgentContainer for its own startup. AgentRuntime does not invoke Actions/Gateway configuration callbacks. Preparation and binding handles consume their continuation before execution; failures require scope rollback rather than retrying a partially prepared scope. Role-specific resource takeover policy is authored here and injected as opaque endpoint values. Native stop callbacks belong to the execution owner.

`AgentContainer.configureExecution` binds the injected ActionsContainer and separate peer ports when the role runtime starts. `releaseExecutionBindings` joins runtime shutdown before dropping the instance. The role binds the Actions-owned Vision session consumer. The host uses `reportModelPreparation` to send a typed environment input to ApplicationControl.

## Internal flow

```mermaid
flowchart TB
    Root["AgentContainer / AgentRuntime"] -.-> Roles
    subgraph Roles["Role-owned entry points"]
        Typed["Typed UI / native input"]
        Peer["AgentPeerTransport · authenticated Signals / results"]
        Role["Receiving role · local policy and lifecycle"]
        Typed --> Role
        Peer --> Role
    end
    Role -->|request-scoped context and capabilities| Support["Context / Chat / AgentCore"]
    Support -->|parsed decisions or native calls| Role
    Role --> Output["AgentOutputRouter"]
    Output -->|peer envelopes| Port["Bound Gateway ports"]
    Port --> Peer
    Output -->|round push| Shell["Actions Shell"]
    Output -->|authorized Tool| Node["Direct Node call"]
    Shell -->|ordered results| Role
    Node -->|correlated receipt| Role
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Native intake and semantic roles

[Assistant input](Assistant/Input/README.md#retrying-input-before-dispatch) owns the temporary retry slot and per-message queue accounting. SpeechPerception sends the listening change and explicit user activation intent. Assistant retires queued inputs for that session on stop and reopens speaking on manual start.

Perception and cognition describe role responsibilities within Agents. SpeechPerception consumes typed Speech results and VisionPerception consumes paired pose and gaze results. Both produce semantic messages for other roles. These messages use Agents authorization and Gateway endpoint delivery; the raw stream is not an inter-role Signal. UI requests and device/model/container facts can reach their responsible role directly. Any authorized role can originate internal messages or execution requests without first passing through perception.

Perception does not require a second cognitive role for every reaction, and cognition does not require model inference for every input. A perception role may issue a presentation or listening Tool Call through the shared Agents adapter and Actions. The result returns to the original caller independently of model rounds. Read-only input subscriptions do not own capture startup or native control. The [overall input/Signal figure](../README.md#native-input-and-internal-signals) owns the complete source-to-effect and feedback view; local speech/vision READMEs own their algorithms and buffering.

## Execution and peer communication

AgentRuntimeAssembly captures the catalog, owner registry and direct executor from one ActionsContainer. Scheduling hosts also bind the Shell. Writer requires only the direct path and its authenticated owner grant. AgentOutputRouter uses the Shell for scheduled Actions and a member-bound Node client for direct Tools. Observation scopes have no execution ports or catalog. They accept peer messages and lifecycle observations and reject calls, rounds and resource access. The router validates the producer, declared outputs, execution feedback contract and active round before admission on a manager-checked RootChannel. The Tool dispatcher binds one authorized member. Role workflows retain their AgentExecutionPort. AgentPromptRegistry manages the lifetime of per-role Prompt Trees. At round start Assistant supplies its [session ports](Assistant/AssistantActionBindings.swift) to the shared Shell. The router binds session checks and the peer sender to the root lease. Context commands require an authorized role, a live round and the current owner grant. The router registers each State consumer by its concrete Swift type after checking the live producer. One credential scopes pre-round publication, authorized Tools, scheduled Actions and log sampling across sessions. Internal indicator Tools use shared access. The router checks the Assistant round and Writer validates its delegation before AgentTask dispatch. Assistant binds quiet-mode effects once to the shared Speech gate at startup. Direct Tools carry explicit services only. XML context commands use the Action stream and joined round results. Native workflows can update their own prompt directly.

Assistant freezes the returned callable declarations for each request and consumes the accompanying text and media. Model-authored XML becomes ActionCall and follows the declaration’s dispatch route. Host workflows request individual observations through the injected Actions interface.

Only Assistant generation sends scheduled ActionCall values. Other roles use direct Tools. A producer implementing DirectDependenciesProviding can supply invocation-specific ports after validation of its task and ownership. Writer supplies ports for send and Workspace. Writer checks its delegation and sends the calling request ID in the direct Tool context. AgentTask verifies the registered owner without invoking the role. Generated requests retain their FunctionRequest and receive a call ID through identified(). The provider parser validates native arguments against the visible schema and produces the same NodeInvocation. The bound receiver invokes node.call once after checking role and scope. Only provider events and persisted history use provider call objects.

AgentExecutionPort submits local outputs through the shared output router, which retains the trusted producer, original call, session and round. Actions owns scheduler admission, resources and the ordered round result. Assistant projects scheduled facts into its conversation with direct Tool and session-local outcomes. Tools return their completion to the calling workflow. Scheduled work returns an execution ID and later delivers start, control and terminal feedback through in-process callbacks. Explicit cancellation joins the affected execution scope.

AgentPeerOutputPort sends role messages and AgentPeerTransport binds peer endpoints and validates the sender identity and message contract. Gateway transports addressed requests and publications. The receiving role owns admission and task progress.

### Assistant delegation and executor ownership

A sender uses the root send Action. The recipient admits new work, amendments and cancellation. Writer uses send for questions and verified reports. Its next empty tool turn after a question yields until a follow-up arrives. The successful retirement signal closes tracking without a second announcement.

Writer is the current public creative executor. It owns its control/content model workflow, the prompts and tools for workspace management, task registration, amendments and editing, input checkpoints, Island feedback and explicit reports and execution closure. Ordinary progress stays in Writer presentation. Direct calls to the selected Actions backend perform deterministic file work. WriterContainer exposes records to UI and joins role-owned workers. Recovery, progress/reply policy, persistent terminal notifications and task-specific limits belong to [Writer](Writer/README.md), with conversational feedback consumption in [Assistant](Assistant/README.md#delegation-and-peer-facts). They are not implicit capabilities of every Agent or Gateway transport.

Writer's admitted edits continue through an injected ArtifactStreaming port for streamed source chunks. Cancel/pause/stop revoke that continuation and join model, preview and Actions release before finishing or resuming the run. A tool result acknowledges its finite operation; it does not end the creative task. The detailed contract belongs to [Writer](Writer/README.md) and the [Vim](../Actions/Tree/Vim/README.md) and [Editor](../Actions/Tree/Editor/README.md#editing-lifecycle) backends.

Writer declares its [workspace read compatibility](Writer/Workflow/README.md) through the neutral Chat tool definition. The Responses adapter handles wire conversion before tool dispatch.

The [shared Trigger runtime](Support/README.md#foreground-trigger-runtime) provides scheduling, bounded retry and foreground generation checks for role-defined workflows. [Assistant admission](Assistant/Trigger/README.md) is exercised by engineering fixtures.

## Lifetime, inputs and failures

<a id="agent-container"></a>

App creates one AgentContainer and starts it after Gateway. Stable role subcontainers are internal cognitive components, not additional App roots. Startup installs declarations, context sources, coverage and typed hosts before role work begins. Root lifecycle coordinates role startup, invalidation, foreground transitions and joined stop independently of pages.

Each direct input source has a long-lived owning consumer rather than per-frame forwarding tasks. ProcessingContext carries request/session/generation/turn and causality, without granting authority. UI request/reply generations and native stream generations remain distinct. Roles own their decision, subscriptions and model producers; Actions owns actual voice/camera/device execution and interaction facades. Passive activity projection interprets Agent/Task evidence here and never executes callable effects.

Stop closes cognitive admission, cancels and joins role work, and retains original terminal/cleanup ports while Gateway and Actions drain. App releases bindings afterward. Borrowed scheduler and transport roots retain their own lifecycles. A failed cleanup prevents replacing native owners, and both primary and cleanup failures remain explicit. Conversation interruption can retain its active Task. Session closure is forwarded to the bound context service. SpeechPerception owns recognition lifecycle and consent. Actions restores restricted-route recognition after actual playback cleanup, subject to consent and capture identity.

Perception Agents publish observations to Cognition Agents through Gateway. Perception Agents subscribe to facts from their own upstream sources. Each Agent owns its input and execution state. SpeechPerception publishes VAD, ASR and keyword facts on three channels. SpeechPerception separately publishes speech.listening.policy.v1. ApplicationControl publishes user.input.text.v1 and sends conversation.new.v1 for acknowledged new-conversation coordination. Assistant owns the conversation gate and the Decision for wake and interruption. See [speech input](Assistant/Input/README.md#speech-activity-and-listening-signals).

All roles share Speech.speaking and Speech.listening. Assistant checks speaking before normal Chat dispatch. The Speech Action that enters `quiet` settles within its originating Assistant round. Assistant cancels that input's audio through its speech producer. Host entry keeps the session interruption boundary. See [Assistant input](Assistant/Input/README.md#speaking-and-quiet).

Public containers expose UI-owned state/control interfaces and narrow role capabilities, without exposing mutable registries, raw handlers or private role state. Capacity, algorithms and failure contracts live in the linked role and [Support](Support/README.md) READMEs.

Ordinary `setSceneActive(false)` reports the scene fact, joins VisionPerception suspension and notifies Writer preview visibility; it retains SpeechPerception, Assistant/Writer inference, files and messages. It does not invoke Writer creative pause. Explicit root `setForeground(false)`/invalidation/stop retain full suspension and joined cleanup contracts. Scene restoration neither rebuilds the speech interaction nor renews revoked listening consent. See [Writer scene policy](Writer/README.md#delegation-and-scene-lifecycle).

## Actions context consumption

Every role uses the same installed System root. A role with dynamic model discovery opens a PromptTree handle per session. The hidden System.prompt field retains one selection and usage window per registered Swift type. Explicit loads and model references to installed Actions change the declarations and State samples in future prompts. Argument errors still identify the owning Node. The model index serves visible Actions even when unloaded. Hidden Actions are absent from XML resolution, and hidden State is never sampled for the model. Direct Node access and native Tool grants retain their own checks. A publication freezes the visible view and contributors, and rendering derives the model manifest from that same view. The [context adapter](Support/Context/README.md) rejects stale session handles.

AgentPromptRegistry manages session handles and correlates frozen request publications over the shared installation. Diagnostics reads one role at a time. AgentChatContextBuilder.actionTreeProjection separates declaration Markdown from the latest values and described media for Assistant requests. Each request uses the corresponding callable declarations.

Agent-private variables, goals and working context remain with the role. Diagnostics.Agents receives lifecycle and queue activity only.

## Photo/video UI flow

VisionPerception consumes typed photo/video inputs and dispatches fixed internal calls through the Actions execution adapter. Assistant uses Camera Actions for capture and background vision. The Camera instructions describe the recording stop button and native duration limit. See [VisionPerception](VisionPerception/README.md) and [Assistant](Assistant/README.md).

## Role-owned presentation and speech facts

AgentRuntime binds the native Speech.WakeName editor to ApplicationControl and a read-only client to Assistant. SpeechPerception connects the same Speech owner to resident detection and diagnostic enrollment. The settings and capture paths share one profile revision.

Agent task presentation belongs to the executing role: Writer publishes its creative lifecycle and the AgentTask App presents the committed active tasks of both owners. Role presentation uses code-owned Actions calls. Terminal state ends only the owner's activity; passive task logs are history rather than UI authority. Shared latest-value transport is described in [Support](Support/README.md); UI arbitrates all producers without interpreting role identities. Writer titles and operation subtitles reach Actions-owned presentation through the producer-bound execution adapter.

SpeechPerception owns recognition-caption onset, VAD progress and ASR settlement. The reply caption stays until the new reply begins. Assistant combines VAD and ASR facts with its generation shutdown and Action execution feedback to decide when queued input may run.

Internal Island Tools use the bound local execution interface. SpeechPerception presents listening and recognition, Assistant presents inference waits, synthesis and actual playback, and ApplicationControl presents connections and model preparation in separate activities. Camera owns its Island slot in Actions and updates it as capture state changes. VisionPerception handles user camera requests. Each owner consumes its internal Tool outcomes and errors. Only explicit model calls can contribute execution feedback to ReACT. [Assistant continuation](Assistant/README.md#results-history-and-continuation)

Returned Actions State can carry immutable images. The owning App manages the media lifetime. Agents uses the sampled media for request assembly and metadata-only audit. AgentRuntime binds the [runtime log](Support/README.md#state-configuration-and-localization) to the active Assistant session. Its read-only adapter supplies current facts and attached images directly to UI while the State tab is visible.

Shared Chat prepares model-bound State images and Writer snapshots with a common size-limited JPEG policy backed by PlatformKit. It describes delivered media in Latest State and combines current text, images and supported audio in a single optional user message after the current execution results.

Shared output execution carries private resource bindings where a capability requires them. Camera owns shared photo and video State across Agent sessions. Chat receives whole-clip metadata and sampled stills, applies model and request limits, and records delivery in Latest State. History reads submitted bytes from request logs independently of Camera.

Agent startup binds the shared communication repository to its output router before any role accepts work. The roles retain independent message histories. Only Actions receives the active-task repository. Cross-role control and completion travel through authenticated communication records, while HTTP transport evidence uses the shared deletable log. History presentation never reads another role's private task state to decide execution.

[AgentTask](../Actions/Tree/AgentTask/README.md) exposes update, finish, cancel and the authenticated owner’s active tasks. Actions scopes every read and mutation. The Node restores active Assistant work on startup and projects active tasks across roles for presentation. Completion records a summary. Cancellation records a reason. Assistant errors leave the task active. A new conversation cancels only the current Assistant task. Writer handles runtime interruptions within its own delegation. No task mutation changes conversation history, workspaces or message delivery.

## Prompt ownership and discovery

The App supplies the default prompt language through the existing Agent root. The chat worker retains it in suspended and continued rounds, Writer retains it for the delegation, and Decision and title generation capture it when starting their requests. Request assembly selects matching natural-language instructions, examples and function descriptions. Assistant loads the interruption Decision prompt for the current request language; user facts retain their original language. The model uses explicit requests and trusted user text to determine output language, with the application language as its fallback. Assistant recording and restoration share canonical source markers across both languages.

Each role owns its descriptor, public description, localized prompts and related assets under `<Role>/Resources/<Role>.bundle`. AgentConfigurations discovers each direct role bundle copied by the Agents target. AgentPrompts loads localized assets by role. Assistant owns its XML grammar, delegation formatter and State media templates. Writer owns its content and recovery prompts.

A Writer execution may manage the workspace catalog without declaring work. The Writer inbox links incoming messages to those operations. Editing starts with a successful update for the selected workspace. Only fresh input from the requester enables another update. Registration and editing use separate tool sets and share a single task block in that workspace.

Assistant resolves model Actions and text presentation into canonical requests. Actions selects the execution Channel from the registered Node path. Capability snapshots store aliases, canonical paths and declaration routes. Actual Channel evidence belongs to execution records. Each complete action token goes to Actions in order, including the start and end of catalog-authorized pairs. The Agent correlates a pair with a single terminal. The admission receipt lets the sender advance while the Shell owns timers, queued calls and dispatch. Camera UI inputs expose capture, saving and window controls; closing releases the photo session.

Assistant receives interpreted Home text from ApplicationControl and speech from SpeechPerception. Its Decision gates ordinary input. While a round is running, additional inputs retain their own identities. Model-originated calls return execution evidence to the original turn. A continuation uses those results after the round settles. Actions orders released jobs on its shared business Channels.

Assistant and Writer commit the model request when inference starts. Queueing and preparation create no message. Actual failures are retained. Assistant briefly shows a leading Island icon only for completed interruptions. Writer persists the delegation lifecycle in its execution repository.

Decision reads its own committed configuration for each classification, including the local route and optional cloud factory. The snapshot stays fixed for that classification. Actions creates a pinned model handle from the binding. Missing configuration or classification failure queues the input. [Assistant](Assistant/README.md)

Web.Page.screenshot is shared app-owned image State. The Actions context supplies its raw described bytes; Agents constructs the provider request without a second screenshot registry.

Runtime log projection resolves app-owned status and issue copy through UI.AppLanguage using the App-supplied language reader. The shared adapters preserve canonical function identity, raw result values and producer diagnostics. File ownership and bounded presentation delivery are documented in [Support](Support/README.md).

Assistant produces a typed presentation value for failure of the current dedicated Decision model. AgentRuntime projects a localized error Toast and log with the input identity. Cancelled or stale inputs suppress the notice. [Decision model selection and fallback](Assistant/README.md#full-duplex-input-and-decision)

Speech.Detection consumes a saved detection-settings snapshot through its injected host port when creating a VAD session. ApplicationControl transports settings edits through authorized resource functions; see [SpeechPerception](SpeechPerception/README.md).

Speech.Detection receives a read-only denoising preference and ModelKit enhancement capability through root composition. Speech.Detection runs optional windowed denoising before VAD/ASR; role shutdown and model maintenance join the same native consumer. See [speech processing](SpeechPerception/README.md#optional-speech-enhancement).

PlatformKit supplies read-only native playback intervals. Speech.Detection selects onset and silence thresholds using the original PCM capture time. AssistantSpeechOutput calls Speech.Synthesis for preparation and cancellation and projects the reported phase. [SpeechPerception](SpeechPerception/README.md)

Assistant admits interruptions against the current reply. Decision and the host call Assistant directly. External Agents publish `agent.interruption.v1` through Gateway, and Assistant validates the subscription before admission. The execution session calls the worker directly and joins generation and Actions cleanup. See [Assistant interruption](Assistant/README.md#unified-interruption-control).

Agent–Agent communication uses bound AgentMessaging with direct AgentRequestReply and independent Gateway event queues. AgentContracts statically registers real request handlers and required operations before any role/model activation. Module-owned external SignalListener handles remain direct inputs to their responsible role. AgentPeerTransport owns policy and authenticated role bindings. Task observation is scoped to requester/executor/session, and its failure is separate from task admission. Agents captures Action invocation snapshots before effects, and Actions retains them in success/failure feedback. The [local execution adapter](Support/Execution/README.md) submits Action and Tool calls directly to Actions and returns their outcomes to the owning role.

Task event producers declare their production protocols and publish on demand through identity-bound ports and do not know subscribers or their readiness. Assistant statically subscribes to Writer events from startup until role stop; its own in-memory task tracking handles producer/task/session matching and completion cleanup without opening or closing that channel. Shared Support provides generic handles and routing only; it cannot create subscriptions in response to a publication. See [Assistant](Assistant/README.md) and [communication contracts](Support/Core/Communication/README.md).

When configuration changes, App asks AgentContainer to drain affected speech, Assistant, Writer or Decision work. Writer retains existing drafts and Decision discards results from the old configuration generation. The affected roles resume once Home confirms readiness.

Perception workflows receive business Tool results at the issuing endpoint. Role Input, Workflow and Output directories own admission, processing policy and outgoing operations respectively.

## Role configuration

Version 17 of `Agent.json` declares identity, category, peer channels and an Actions configuration value. The loader checks role identity and required peer handlers, then forwards the decoded Actions configuration. See the [Actions configuration contract](../Actions/Support/Contracts/README.md) for its fields and behavior.

```json
{
  "version": 17,
  "id": "example",
  "category": "perception",
  "channels": {},
  "actions": {"startup": []}
}
```

### Channels

The output router starts each Round through the owner’s RootChannel on the installation’s shared ActionShell. Assistant waits for the opening receipt before invoking Chat and requests cancellation on fatal stream failure. At start AgentManager validates the producer and session and acquires or reuses the root lease. Direct Tools run without a Shell batch or root Channel. For a model round, Agents uses the round ID to correlate responses and joins those Tools with the scheduled Action results before continuing. Outside a model round, workflow code owns the order and handles the result directly. Execution projections choose the workspace grant. Agent runtime assembly supplies the allowed manual motor controllers.

Gateway binds peer identity and carries the configured addressed messages and publications. Callers use protocol IDs to select their declared transport names. A peer handler reports its own execution outcome. Actions and Tools use ActionsContainer.

### Prompts and localization

`Description.md` is the public summary available for delegation. A role may keep private model instructions and templates beside it. AgentPrompts loads the requested role asset and selects the `.zh-Hans` variant with an English fallback. Workflow guidance for combinations of Actions and States belongs to the owning App.

## Role code responsibilities

Input subscribes to sources, validates and decodes requests, classifies signals, selects batches and owns admission. Workflow manages model requests, business steps, cancellation, recovery and follow-up work after receipts. Output constructs and dispatches calls, correlates receipts, publishes events and presents results. Role containers and registration sessions own lifecycle. Keep private data with its workflow where lifetimes differ, as with camera requests and pose inference. Public App State reflection belongs exclusively to Actions.

All six roles use the same channel declaration schema. Business code selects input or output by protocol ID. Participating roles configure the transport name and must rename both ends together.
