# Agents — Cognition and role coordination

[Development guide](AGENTS.md)

## Responsibilities and boundaries

AgentContainer is the App-scoped cognitive root. It owns AgentManager, role lifecycle, private context, App mounts, delegation and decision snapshots. App injects ActionsContainer, Gateway peer communication capabilities and foundation ports. Role workflows consume the injected execution and context interfaces. Agents translates private Task, round and input identities into opaque execution groups. It retains the original round in feedback correlation and binds Writer edits to an independent editor credential.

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
    Agents <-->|repositories / cache| Storage["Storage"]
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
| [AgentRepositories.swift](AgentRepositories.swift) | Explicit repository dependencies supplied at composition. |
| [AgentFailure.swift](AgentFailure.swift) | Module-level structured failure and admission errors. |
| [AgentActivity.swift](AgentActivity.swift) | Native role lifecycle and queue activity without private context or State metadata. |
| [AgentHostBindings.swift](AgentHostBindings.swift) | App-bound host request/binding contracts spanning role coordination. |
| [AgentGatewayPorts.swift](AgentGatewayPorts.swift) | Public cognitive Gateway configuration, capability and scoped observation contracts. |

Support owns reusable adapters and mechanisms, including Gateway assembly and observation open/close. Assistant owns AssistantChatWorker, its conversation history and typed workflow data, Decision policy and presentation; shared Chat owns neutral model driving/recording/message projection only. Root composition installs Writer-owned local native declarations with their owner identities. Shared configuration and coverage do not discover Writer implementations.

## Roles and internal structure

| Owner | Inputs and collaboration |
| --- | --- |
| [Assistant](Assistant/README.md) | Home text, Chat and private decision context; receives speech finals, owns asynchronous synthesis and delegates peer work by addressed messages; mounts Actions Nodes. |
| [ApplicationControl](ApplicationControl/README.md) | Settings/resources/devices/diagnostics requests and device/artifact/failure observations; owns administrative and diagnostic policy. |
| [Memory](Memory/README.md) | History transactions and single-request title inference. Uses independent Tool calls and reports delegated task results. |
| [Writer](Writer/README.md) | Background authoring tasks, workspace-scoped native tool schemas, raw file streams, fixed model selections and recoverable artifacts. |
| [VisionPerception](VisionPerception/README.md) | Camera/album requests, native frame sampling, pose inference, overlay, gaze and publication of pose observations through Gateway. |
| [SpeechPerception](SpeechPerception/README.md) | Listening requests, native PCM, VAD/ASR and sound-source computation; owns consent/half-duplex policy and transcript messages. |
| [Support](Support/README.md) | Cognitive Gateway adapters, policy, routing, coverage, Chat, Context and common lifecycle mechanisms. |

Assistant alone interprets model-generated XML Action calls. Writer projects Artifacts and Artifacts.Files declarations to native tools for its control requests and streams raw content in a separate stage. Each role owns its model selection, inference stages and output contract. The authoring template covers role integration and asset ownership.

Actions owns the public State tree and complete text/media context. AgentActionsContext consumes caller-local mounts; it has no native producer resolver or independent State registry. Agents keeps private workflow data for execution and persistence. The model sees State only through Actions. See [Actions context consumption](Support/Context/README.md).

AgentRuntime assembles cognitive services and role hosts. Its preparation stage returns a neutral business request to App. App calls ActionsContainer configuration, passes the resulting host ports into the single-use Agent validation stage, configures the Actions engine and the Gateway transport separately, then passes both capabilities to AgentContainer for its own startup. AgentRuntime does not invoke Actions/Gateway configuration callbacks. Preparation and binding handles consume their continuation before execution; failures require scope rollback rather than retrying a partially prepared scope. Role-specific resource takeover policy is authored here and injected as opaque endpoint values. Native stop callbacks belong to the execution owner.

`AgentContainer.configureExecution` binds the injected ActionsContainer and separate peer ports when the role runtime starts. `releaseExecutionBindings` joins runtime shutdown before dropping the instance. The host uses `connectVision` to deliver a native capture session and `reportModelPreparation` to send a typed environment input to ApplicationControl.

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
    Output -->|Action, Tool and Control| Actions["Direct execution"]
    Actions -->|correlated feedback| Role
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Native intake and semantic roles

Perception and cognition describe role responsibilities within Agents. SpeechPerception and VisionPerception consume constructor-injected native PCM/frame observations directly and produce meaningful speech/pose messages for other roles. These messages use Agents authorization and Gateway endpoint delivery; the raw stream is not an inter-role Signal. UI requests and device/model/container facts can reach their responsible role directly. Any authorized role can originate internal messages or execution requests without first passing through perception.

Perception does not require a second cognitive role for every reaction, and cognition does not require model inference for every input. A perception role may issue a presentation or listening Tool Call through the shared Agents adapter and Actions. The result returns to the original caller independently of model rounds. Read-only input subscriptions do not own capture startup or native control. The [overall input/Signal figure](../README.md#native-input-and-internal-signals) owns the complete source-to-effect and feedback view; local speech/vision READMEs own their algorithms and buffering.

## Execution and peer communication

AgentActionsContext keeps an independent Actions mount per role and session. Startup paths stay resident for that session. Assistant freezes model-visible declarations for each request and consumes the complete Markdown and raw media from the mounted tree. All model-authored XML uses ActionCall. The Actions declaration chooses caller-local mount dispatch or scheduled dispatch. Host readers can request a named installed State through ActionsContainer at any mount state.

AgentExecutionPort submits direct Actions execution through the shared output router, which retains the trusted producer, original call, session and round. Actions owns scheduler admission, resources and results. Tools return their completion to the calling workflow. Scheduled work returns an execution ID and later delivers start, control and terminal feedback through in-process callbacks. Explicit cancellation joins the affected execution scope.

AgentPeerOutputPort sends role messages and AgentPeerTransport binds peer endpoints and validates the sender identity and message contract. Gateway transports addressed requests and publications. The receiving role owns admission and task progress.

### Assistant delegation and executor ownership

Assistant calls the root Action `<send agent_id="…" text="…"/>` to deliver a persisted, authenticated peer message. The receiver decides whether to start, update or stop work and owns execution, cleanup and outcomes. Delivery only acknowledges the message. See [the cross-module sequence](../README.md#assistant-agent-delegation).

Writer is the current public creative executor. It owns its control/content model workflow, local task/workspace selection, input checkpoints, Island feedback and one-shot completion reports. Ordinary progress stays in Writer presentation; Direct calls to Actions.Artifacts perform deterministic file work. WriterContainer exposes records to UI and joins role-owned workers. Recovery, progress/reply policy, persistent terminal notifications and task-specific limits belong to [Writer](Writer/README.md), with conversational feedback consumption in [Assistant](Assistant/README.md#delegation-and-peer-facts). They are not implicit capabilities of every Agent or Gateway transport.

Writer's admitted edits continue through an injected ArtifactStreaming port for streamed source chunks. Cancel/pause/stop revoke that continuation and join model, preview and Actions release before finishing or resuming the run. A tool result acknowledges its finite operation; it does not end the creative task. The detailed contract belongs to [Writer](Writer/README.md) and its direct execution counterpart [Artifacts](../Actions/Apps/Artifacts/README.md#editing-lifecycle).

Writer declares its [workspace read compatibility](Writer/Workflow/README.md) through the neutral Chat tool definition. The Responses adapter handles wire conversion before tool dispatch.

The [shared Trigger runtime](Support/README.md#foreground-trigger-runtime) provides scheduling, bounded retry and foreground generation checks for role-defined workflows. [Assistant admission](Assistant/Trigger/README.md) is exercised by engineering fixtures.

## Lifetime, inputs and failures

<a id="agent-container"></a>

App creates one AgentContainer and starts it after Gateway. Stable role subcontainers are internal cognitive components, not additional App roots. Startup installs declarations, context sources, coverage and typed hosts before role work begins. Root lifecycle coordinates role startup, invalidation, foreground transitions and joined stop independently of pages.

Each direct input source has a long-lived owning consumer rather than per-frame forwarding tasks. ProcessingContext carries request/session/generation/turn and causality, without granting authority. UI request/reply generations and native stream generations remain distinct. Roles own their decision, subscriptions and model producers; Actions owns actual voice/camera/device execution and interaction facades. Passive activity projection interprets Agent/Task evidence here and never executes callable effects.

Stop closes cognitive admission, cancels and joins role work, and retains original terminal/cleanup ports while Gateway and Actions drain. App releases bindings afterward. Borrowed scheduler and transport roots retain their own lifecycles. A failed cleanup prevents replacing native owners, and both primary and cleanup failures remain explicit. Conversation interruption can retain its foreground Task. Session closure retires the caller mount. SpeechPerception owns recognition lifecycle and consent. Actions restores restricted-route recognition after actual playback cleanup, subject to consent and capture identity.

Perception Agents publish observations to Cognition Agents through Gateway. Perception Agents subscribe to facts from their own upstream sources. Each Agent owns its input and execution state. SpeechPerception publishes VAD, ASR and keyword facts on three channels. SpeechPerception separately publishes speech.listening.policy.v1. ApplicationControl publishes user.input.text.v1 and sends conversation.new.v1 for acknowledged new-conversation coordination. Assistant owns the conversation gate and the Decision for wake and interruption. See [speech input](Assistant/Input/README.md#speech-activity-and-listening-signals).

The Speech Action that enters `quiet` settles within its originating Assistant round. Assistant cancels that input's audio through its speech producer. Host entry keeps the session interruption boundary. See [Assistant input](Assistant/Input/README.md#speaking-and-quiet).

Public containers expose UI-owned state/control interfaces and narrow role capabilities, without exposing mutable registries, raw handlers or private role state. Capacity, algorithms and failure contracts live in the linked role and [Support](Support/README.md) READMEs.

Ordinary `setSceneActive(false)` reports the scene fact, joins VisionPerception suspension and notifies Writer preview visibility; it retains SpeechPerception, Assistant/Writer inference, files and messages. It does not invoke Writer creative pause. Explicit root `setForeground(false)`/invalidation/stop retain full suspension and joined cleanup contracts. Scene restoration neither rebuilds the speech interaction nor renews revoked listening consent. See [Writer scene policy](Writer/README.md#delegation-and-scene-lifecycle).

## Actions context consumption

Actions is the sole public State producer. AgentActionsContext stores the bound Actions tree and caller-local mounts; it cannot register independent State sources or native producer resolvers. Loading/unloading controls context visibility. Mounted app States are shared observations, with no media ownership, State grants, dialog reset or resource-scope filtering. Sources retain media until their own lifecycle clears them.

AgentChatContextBuilder.actionsPromptContext reads the complete Markdown and described raw media published by the Actions mount. It does not rebuild Node documentation or classify fields. Provider-facing message formatting remains a consumer concern. Optional granular reads remain available for inspection. Session generations fence late reads after close. Agent-private variables, goals and working context remain owned by the role and are not global diagnostics. Diagnostics.Agents receives lifecycle/queue activity only.

## Photo/video UI flow

VisionPerception consumes typed photo/video inputs and dispatches fixed internal calls through the Actions execution adapter. Assistant uses Camera Actions for capture and background vision. The Camera instructions describe the recording stop button and native duration limit. See [VisionPerception](VisionPerception/README.md) and [Assistant](Assistant/README.md).

## Role-owned presentation and speech facts

Agent task presentation belongs to the executing role: Writer publishes its creative lifecycle and the Task App presents Assistant’s committed foreground goal. Role presentation uses code-owned Actions calls. Terminal state ends only the owner's activity; passive task logs are history rather than UI authority. Shared latest-value transport is described in [Support](Support/README.md); UI arbitrates all producers without interpreting role identities. Writer titles and operation subtitles reach Actions-owned presentation through the producer-bound execution adapter.

SpeechPerception owns recognition-caption onset, VAD progress and ASR settlement. The reply caption stays until the new reply begins. Assistant combines VAD and ASR facts with its generation shutdown and Action execution feedback to decide when queued input may run.

Internal Island Tools use the bound local execution interface. SpeechPerception presents listening and recognition, Assistant presents its tasks, inference waits, synthesis and actual playback, VisionPerception handles camera input, and ApplicationControl handles connection input. Each owner consumes its internal Tool outcomes and errors. Only explicit model calls can contribute execution feedback to ReACT. [Assistant continuation](Assistant/README.md#results-history-and-continuation)

Mounted Actions State can carry immutable images. The owning App manages the media lifetime. Agents uses the sampled media for request assembly and metadata-only audit. The runtime log reads mounted Actions State through its own read-only adapter.

Shared Chat combines typed State images with the original current user input and emits their identity/order/size metadata in system State. Roles do not generate a second image-only user message.

Shared output execution carries private resource-scope bindings outside model messages. VisionPerception captures the UI camera session before queuing photo operations; Actions validates it. New camera history references retain private scope metadata to prevent preview_N reuse from resolving another session.

Agent startup binds the shared communication repository to its output router before any role accepts work. Assistant owns foreground scopes and its conversation messages; Writer owns workspace tasks and its own messages. Cross-role control and completion travel through authenticated communication records, while HTTP transport evidence uses the shared deletable log. History presentation never reads another role's private task state to decide execution.

Assistant manages its foreground goal with Task.begin and Task.finish, observes Task.current, and sends agent.task.v1 to Writer through the System send Action. Writer manages delegated work and reports agent.task.events.v1. Fixed-task executors use the same reporting contract and process terminal events by envelope kind. Writer pages through keyword matches in its library, enters an isolated workspace after explicit creation or entry, and uses a read-only presentation scope for viewing. [Writer workspaces](Writer/README.md#requests-and-editing)

## Prompt ownership and discovery

The App supplies the default prompt language through the existing Agent root. The chat worker retains it in suspended and continued rounds, Writer retains it for the delegation, and Decision and title generation capture it when starting their requests. Request assembly selects matching natural-language instructions, examples and function descriptions. Assistant loads the interruption Decision prompt for the current request language; user facts retain their original language. The model uses explicit requests and trusted user text to determine output language, with the application language as its fallback. Assistant recording and restoration share canonical source markers across both languages.

Each role owns its descriptor, public description, localized prompts and related assets under `<Role>/Resources/<Role>.bundle`. AgentConfigurations discovers each direct role bundle copied by the Agents target. AgentPrompts loads localized assets by role. Assistant owns its XML grammar, delegation formatter and State media templates. Writer owns its content and recovery prompts.

A delegation identifies a Writer run. Its workspace is an optional edit target. Preliminary and workspace messages share a request chain, and the UI queries them separately.

Generation resolves Action and text-mapped output to registration-owned Channels. Each complete action token goes to Actions in order, including the start and end of catalog-authorized pairs. The Agent correlates a pair with a single terminal. The admission receipt lets the sender advance while the Shell owns timers, queued calls and dispatch. Camera UI inputs expose capture, saving and window controls; closing releases the photo session.

Assistant receives interpreted Home text from ApplicationControl and speech from SpeechPerception. Its Decision gates ordinary input. While a round is running, additional inputs retain their own identities. Model-originated calls return execution evidence to the original turn. A continuation uses those results after the round settles. Actions orders released jobs on its shared business Channels.

Assistant and Writer commit the model request when inference starts. Queueing and preparation create no message. Actual failures are retained. Assistant briefly presents Island details for discarded and completed interruptions. Writer persists the delegation lifecycle in its execution repository.

Decision reads its own committed configuration for each classification, including the local route and optional cloud factory. The snapshot stays fixed for that classification. Actions creates a pinned model handle from the binding. Missing configuration or classification failure queues the input. [Assistant](Assistant/README.md)

Web.Page.screenshot is shared app-owned image State. The mounted Actions context supplies its raw described bytes; Agents constructs the provider request without a second screenshot registry.

Runtime log projection resolves app-owned status and issue copy through UI.AppLanguage using the App-supplied language reader. The shared adapters preserve canonical function identity, raw result values and producer diagnostics. File ownership and bounded presentation delivery are documented in [Support](Support/README.md).

Assistant produces a typed presentation value for failure of the current dedicated Decision model. AgentRuntime projects a localized error Toast and log with the input identity. Cancelled or stale inputs suppress the notice. [Decision model selection and fallback](Assistant/README.md#full-duplex-input-and-decision)

SpeechPerception consumes a saved detection-settings snapshot through its injected host port when creating a VAD session. ApplicationControl transports settings edits through authorized resource functions; see [SpeechPerception](SpeechPerception/README.md).

AgentContainer exposes foregroundDecisionModelID by reading the saved Decision route through the existing business configuration port. A selected local model is returned explicitly; cloud or inherited routing returns nil. App uses this read-only fact for foreground preparation; first-request Decision recovery remains a bounded fallback for later resource loss.

SpeechPerception receives a read-only denoising preference and ModelKit enhancement capability through root composition. Its capture-owned PCM preparation runs optional windowed denoising before VAD/ASR; role shutdown and model maintenance join the same native consumer. See [speech processing](SpeechPerception/README.md#optional-speech-enhancement).

PlatformKit supplies read-only native playback intervals. SpeechPerception selects onset and silence thresholds using the original PCM capture time. AssistantSpeechOutput manages the playback handle lifecycle supplied by Actions. [SpeechPerception](SpeechPerception/README.md)

Assistant owns the `agent.interruption.v1` communication contract and unified target-bound interruption entry. Its independent Decision scheduler emits the same control request used by authorized peers and trusted host adapters; Gateway retains communication authorization and the execution session joins cleanup. See [Assistant interruption](Assistant/README.md#unified-interruption-control).

Agent–Agent communication uses bound AgentMessaging with direct AgentRequestReply and independent Gateway event queues. AgentContracts statically registers real request handlers and required operations before any role/model activation. Module-owned external SignalListener handles remain direct inputs to their responsible role. AgentPeerTransport owns policy and authenticated role bindings. Task observation is scoped to requester/executor/session, and its failure is separate from task admission. Agents captures Action invocation snapshots before effects, and Actions retains them in success/failure feedback. The [local execution adapter](Support/Execution/README.md) submits Action and Tool calls directly to Actions and returns their outcomes to the owning role.

Task event producers declare their production protocols and publish on demand through identity-bound ports and do not know subscribers or their readiness. Assistant statically subscribes to Writer events from startup until role stop; its own in-memory task tracking handles producer/task/session matching and completion cleanup without opening or closing that channel. Shared Support provides generic handles and routing only; it cannot create subscriptions in response to a publication. See [Assistant](Assistant/README.md) and [communication contracts](Support/Core/Communication/README.md).

When configuration changes, App asks AgentContainer to drain affected speech, Assistant, Writer or Decision work. Writer retains existing drafts and Decision discards results from the old configuration generation. The affected roles resume once Home confirms readiness.

Perception workflows receive business Tool results at the issuing endpoint. Role Input, Workflow and Output directories own admission, processing policy and outgoing operations respectively.

## Role configuration

Version 17 of `Agent.json` declares identity, category, peer channels, and initial Actions visibility. The loader checks the exact fields, the role identity, and required peer handlers. `actions.startup` lists canonical App, Node, or member paths that stay mounted for the role's session. The model can load and unload other branches. Direct host State reads use ActionsContainer.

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

Gateway binds peer identity and carries the configured addressed messages and publications. Callers use protocol IDs to select their declared transport names. A peer handler reports its own execution outcome. Actions and Tools use ActionsContainer.

### Prompts and localization

`Description.md` is the public summary available for delegation. A role may keep private model instructions and templates beside it. AgentPrompts loads the requested role asset and selects the `.zh-Hans` variant with an English fallback. Workflow guidance for combinations of Actions and States belongs to the owning App.

## Role code responsibilities

Input subscribes to sources, validates and decodes requests, classifies signals, selects batches and owns admission. Workflow manages model requests, business steps, cancellation, recovery and follow-up work after receipts. Output constructs and dispatches calls, correlates receipts, publishes events and presents results. Role containers and registration sessions own lifecycle. Keep private data with its workflow where lifetimes differ, as with camera requests and pose inference. Public App State reflection belongs exclusively to Actions.

All six roles use the same channel declaration schema. Business code selects input or output by protocol ID. Participating roles configure the transport name and must rename both ends together.
