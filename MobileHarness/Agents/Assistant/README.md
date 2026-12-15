# Assistant — Conversation and Actions dispatch

Assistant owns conversation input, private workflow data and the decision to reply. Its worker publishes its Actions selection and snapshots context for each model request, then correlates output and execution feedback with that round.

## Ownership and interfaces

AssistantAgent binds AssistantChatWorker to AssistantContextState. This state requires AgentPromptRegistry and builds its prompt through State.systemPrompt. Only a state with a fixed provider catalog can initialize the worker without a prompt registry. The native chat fixture supplies that catalog. The worker owns Assistant's conversation schema, Decision/ReACT orchestration, foreground task persistence, Decision submission, peer-task feedback and reply lifecycle. Its generic state seam supports isolated fixtures; it is not a common runtime for other production roles. Shared [Chat](../Support/Chat/README.md) supplies model driving, recording, neutral projection and templates; [Core](../Support/Core/README.md) supplies parsing, role admission and task budgets.

AssistantContainer is the stable child capability of AgentContainer. It retains AssistantExecutionSession, private context, registration and bound output workers, and exposes conversation/activity projections. The module root owns startup and joined shutdown; the child neither controls peer roles nor grants execution authority. Static category comes from the role's Agent.json.

| Injected capability | Owner and use |
| --- | --- |
| ApplicationControl and SpeechPerception | Gateway delivers interpreted Home text, listening consent and speech observations. UIHomeContainer supplies presentation access. |
| ChatCapability / chatProvider | ModelKit language requests and model selection. |
| AgentPromptRegistry | Prompt selection, publications, usage counting and multimodal context from selected Actions Apps. |
| AssistantHistoryStore / AssistantTaskRepository / AgentMessageRepository | Separate durable conversation, foreground Task and peer-message boundaries. |
| AgentContextRepository | Private committed history and runtime Task correlation. |
| AssistantSpeechProducing | Text submission, cancellation and playback facts through the bound Speech output. |
| Bound output consumer | Authenticated calls, messages, feedback and cancellation scopes. |

```mermaid
flowchart LR
    Root["Agents root composition"] -.-> Assistant
    Control["ApplicationControl"] -->|Home text via Gateway| Assistant
    Assistant --> Core["AgentCore contracts"]
    Assistant <--> Model["ModelKit language"]
    Assistant <--> Storage["Chat / Task / message repositories"]
    Assistant --> Speech["Actions · Speech preparation and playback"]
    Assistant <-->|peer messages| Gateway["Gateway public ports"]
    Assistant <-->|business calls and feedback| Actions["ActionsContainer"]
    Ports["App-bound neutral host ports"] --> Assistant
```

SpeechPerception sends authenticated VAD, ASR and keyword facts. Assistant owns admission, conversation and interruption. Native PCM stays in Speech and camera frames stay in VisionPerception. App binds the runtime collaboration interfaces. Home text arrives by best-effort user.input.text.v1 publication. Assistant acknowledges an addressed conversation.new.v1 request after retiring any active foreground goal.

## Files

The [Trigger admission](Trigger/README.md) checks whether Assistant can start an autonomous workflow.

The root keeps the Agent entry, container, execution session and processing assembly. Responsibilities live in [Input](Input/README.md), [Output](Output/README.md) and [Workflow](Workflow/README.md). [Resources/Assistant.bundle](Resources/Assistant.bundle/) contains the role configuration, identity instructions, XML output protocol, communication and execution feedback templates, and input assets.

| File | Responsibility |
| --- | --- |
| [AssistantAgent.swift](AssistantAgent.swift) | Concrete public worker/state binding. |
| [AssistantChatWorker.swift](Workflow/AssistantChatWorker.swift) | Generic actor declaration, injected dependencies and retained conversation and round data. |
| [AssistantChatLifecycle.swift](Workflow/AssistantChatLifecycle.swift) | Lifecycle, reply activity, private context inspection and joined cleanup. |
| [AssistantChatInput.swift](Input/AssistantChatInput.swift) | Input admission, text handling, prepared batches, queue drain and reply-turn start. |
| [AssistantSpeakingPolicy.swift](Input/AssistantSpeakingPolicy.swift) | Reads the Speech gate for Chat admission and applies speaking changes through the conversation session. |
| [AssistantSpeechInterruption.swift](Input/AssistantSpeechInterruption.swift) | Owns speech activity, playback feedback, listening revocation and the interruption cleanup barrier. |
| [AssistantChatGeneration.swift](Workflow/AssistantChatGeneration.swift) | Generation per input: language selection, rounds, execution, completion and batch finish. |
| [AssistantChatRoundFeedback.swift](Workflow/AssistantChatRoundFeedback.swift) | Effective round capabilities, live playback feedback, ordered Shell result projection and observation text. |
| [AssistantChatEmission.swift](Output/AssistantChatEmission.swift) | Output collection, Action and native Tool emission, playback, failures and runtime events. |
| [AssistantChatTaskCommunication.swift](Workflow/AssistantChatTaskCommunication.swift) | Directed task communication: receiving tasks and reports, delegation, `send` delivery and rejection. |
| [AssistantChatPeerEvents.swift](Workflow/AssistantChatPeerEvents.swift) | Writer events, completion facts and the Writer notice queue and playback. |
| [AssistantActionBindings.swift](AssistantActionBindings.swift) | Separates host callbacks from per-worker task, speaking and peer adapters. Only the latter enter the Channel through AssistantDependencies. |
| [AssistantPromptBinding.swift](Output/AssistantPromptBinding.swift) | Builds the callable registry from the role's Actions selection, prepares publications, supplies the live Channel prompt and logs correlated command results. |
| [AssistantChatContext.swift](Workflow/AssistantChatContext.swift) | AssistantChatState, workflow control intent, transactional AssistantHistoryContext and recovery/compression. |
| [AssistantHistoryProjection.swift](Workflow/AssistantHistoryProjection.swift) | Durable history reconstruction and private request selection. |
| [AssistantContainer.swift](AssistantContainer.swift) | Stable role capability, UI-facing state/control and resident-state projection. |
| [AssistantExecutionSession.swift](AssistantExecutionSession.swift) | Registration, output ownership, task/waiting/Decision presentation and joined session cleanup. |
| [AssistantGenerationTransport.swift](Output/AssistantGenerationTransport.swift) | Ordered output reader, bounded native execution slots and per-round seals. |
| [AssistantContextState.swift](AssistantContextState.swift) | Private context, identity and fixed capabilities. Model context assembly lives in [Workflow](Workflow/README.md) and signal selection lives in [Input](Input/README.md). |
| [AssistantSessionControl.swift](Workflow/AssistantSessionControl.swift) | Direct worker operations for interrupting a reply or closing a session, with stable audit encoding. |
| [AssistantInterrupt.swift](Input/AssistantInterrupt.swift) | Public interruption target, signal and result contracts. |
| [ListeningControl.swift](Input/ListeningControl.swift) | Private Boolean listening gate. |
| [ListeningCoordinator.swift](Input/ListeningCoordinator.swift) / [QuietExitJudge.swift](Input/QuietExitJudge.swift) | Listening input gate, `quiet` exit judgment and its record. |
| [AssistantInputDecision.swift](Input/AssistantInputDecision.swift) | Settings-selected Decision model, bounded inference for interrupt and quiet wake, and targeted interrupt settlement. |
| [AssistantInputBatch.swift](Input/AssistantInputBatch.swift) | Trusted source timeline, batch text, source-line markers and input prompt access. |
| [AssistantSpeechOutput.swift](Output/AssistantSpeechOutput.swift) | AssistantSpeechProducing contract, text submission and synthesis/playback presentation. |
| [SpeechPlaybackFailure.swift](Output/SpeechPlaybackFailure.swift) | Playback-boundary failure copy with preserved underlying synthesis/cache cause. |

```mermaid
flowchart TB
    Input["Home text / final ASR"] --> Queue
    Input --> Decision["Independent noul inference"]
    Peer["Authenticated peer / execution facts"] --> Queue["Semantic queue"]
    Decision -->|"target-bound interrupt signal"| Worker
    Queue --> Selection["Committed context / history / mounted Actions"]
    State["Exact owner State reads"] --> Selection
    Selection --> Worker["AssistantChatWorker"]
    Worker --> Shared["Shared Chat driver / parser / recording"]
    Shared --> Worker
    Worker --> Output["AssistantGenerationTransport"] --> Calls["Direct Actions execution"]
    Calls -->|correlated outcomes| Queue
    Worker --> History["Dispatch / terminal checkpoints"]
```

## Request state assembly

Assistant waits for the matching persisted round start before invoking Chat. A failed opening ends the request without inference. If the shared reader fails, the session stops the registered producer and joins its cleanup through AgentManager. Fatal stream failures cancel the round and join its cleanup before failure settlement.

The Assistant prepares one Actions publication for each decision and freezes its callable registry from that publication. It samples the published selection and collects the Markdown, manifest, State references and raw media from one view. During emission it counts each parsed model call that the manifest verifies; calls it constructs itself are not counted. The request includes fresh peer facts alongside Actions context. Historical input and tool/result groups preserve their original order. Request records retain the selected State paths and text alongside attachment metadata.

## Prompt ownership and localization

One system message holds, in order: the role Instructions (which carry the user-given display name), the input protocol, the output protocol, the Actions Shell guide, the sampled Actions tree, the optional peer list, then State media manifests and peer facts. Observation data for the previous round is a separate system message after the latest user input. The role Instructions supply identity, reply and spoken-output policy, and when to track a Task or enter quiet mode. The input protocol covers how to read input and whether speech is addressed to the Assistant. Assistant's output protocol holds only the lexical rules its parser enforces: escaping, forbidden constructs and the `ActionCallLimits.callsPerScope` call bound. [ActionShellPrompt](../../Actions/Support/Shell/README.md#model-facing-prompts) explains call scheduling and sits directly before the tree it governs. The Actions tree supplies available paths, argument docs, App workflow guides and read-only App State values, so role text names an App without repeating its operation steps. Assistant assembles the peer directory from eligible roles’ public descriptions and its own localized Delegation template, which only introduces and lists them. [Section ownership](../../../docs/requirements/technical/Assistant-Prompt-Layout.md). Its StateMedia templates label Action State images and audio before constructing the model request. See [resource contracts](../README.md#role-configuration) and [Action dispatch](Output/README.md).

## State and goal lifecycle

Task plans foreground goal transitions and Assistant commits their request boundaries and summary in the conversation transaction. Speech validates and projects the speaking policy, then Assistant applies its listening effect and persists the policy. Assistant reads its committed speaking policy for the [Chat and Decision split](Input/README.md#listening-and-quiet). Interrupted work retains the unfinished goal and its input associations. Each committed task journal update feeds the Task App’s Dynamic Island presentation.

## Delegation and peer facts

Assistant owns user intent, delegation requests and user communication; the recipient owns admitted work, progress, cleanup and terminal results. send(agent_id,text) keeps the source dialog as originDialog in Assistant's in-memory task tracking; the communication boundary persists the authenticated original message, then delivers agent.task.v1. New goals, supplements, answers and stop requests use the same body contract. Writer decides whether to start/update/stop work and which workspace to use. Assistant never calls a peer's private method or copies its prompt/execution loop.

Writer returns its admission decision directly through agent.task.v1. Assistant acknowledges a directed agent.task.ask.v1 question and sends any answer in a later request. Start, progress and terminal state come from Writer publications. Assistant handles subsequent agent.task.events.v1 publications through the generic peer report path and correlates each received event with its originating dialog and delegation. Each received Writer report is written to agent_messages as a consumed trace record; that record is never read to decide processing, and a record failure only sets messageRecordFailure without blocking handling. Old delegation completion settles only its original view. Fixed tasks separately use agent.task.v1 operations and share agent.task.events.v1 for progress/results. Memory parent-commit confirmation retains its existing dependency barrier.

Assistant statically subscribes to Writer's agent.task / agent.task.events.v1 channel during startup endpoint assembly. It remains subscribed across idle time, task completion and pause; role stop retires the endpoint and all its static subscriptions. Before a task request, AssistantChatWorker records producer, task reference, session and originDialog in its bounded in-memory trackedTasks collection (maximum 256); Writer tasks create no per-task broker handle. A received terminal publication about executor interruption settles a still-tracked delegation with the reported reason. A prior terminal report has already closed its tracking. A subsequent delegation has its own identity. Tracking is not restored after restart. Reports for unknown tasks are recorded but not processed, mismatched sessions are ignored, and a received terminal report or direct root admission error removes the task from tracking. Other task producers without a matching static declaration use consumer-owned dynamic handles. Subscribing does not replay missed Signals. Old task sessions remain distinct from the current consumer incarnation. Public runtime exposes trackedTasks, rather than describing tracked work as a subscription count.

Full-duplex Writer reports update control state and wake speaking in the originating conversation before entering the semantic queue. Assistant relays completed outcomes, failures and questions to the user. Both scheduling modes join admitted calls and the round receipt. A model-originated business result or failure can resume the same conversation turn. A native Tool reply is paired with its original call ID. Input that arrives while a call is running keeps its own identity and admission budget.

## Results, history and continuation

AssistantHistoryProjection selects the latest ten complete history blocks. Completed resolved native calls retain paired provider messages. Failed/interrupted/unresolved requests become textual evidence. Terminal Tasks compress at their first source position while original records remain queryable. Ordinary conversation and active Task evidence remain eligible within the window.

Input admission and read-token/begin history operations use the short admission gate. Model generation and effects run outside it. Preparing/queueing a request retains awaitingModel/awaitingDispatch state in memory; onDispatch creates the actual Message and writes complete batch/coordination metadata. Non-HTTP producers follow the same dispatch/evidence contract. Deltas, retention counters and queues remain in memory; complete messages and real terminal outcomes checkpoint at their boundaries. Failed persistence blocks dependent steps. Restart marks interrupted work and never replays effects.

In synchronous mode, the worker joins all admitted calls, reliable results and the round receipt before continuation. Full-duplex mode parks the original round and joins its receipts before enqueueing one eligible continuation. The leading system message contains Assistant instructions followed by the current Actions reflection. XML Action observations arrive in a separate system message after the previous round. Any fresh image message follows those observations. Native Tool groups retain their provider roles and call identities. Only explicit model-origin calls may contribute reasoning observations; origin is recorded per invocation, never inferred from path or internal-tool catalog membership.

| Actual evidence | Decision behavior |
| --- | --- |
| Explicit business value, including an empty string | Eligible for continuation after reliable joins. |
| Successful completed/report/activity acknowledgment | Completion evidence only; preserve details without requesting reasoning. |
| Native result without completion | Preserve its value semantics; Action result without completion normalizes to completed. |
| Failed/partial call, timeout or admission/permission rejection with reliable feedback | Preserve effects/failures and allow reasoning while the input owner is live. |
| Pure cancellation | Settle cancellation without incident or continuation; independent mixed-report failures remain real failures. |
| Unknown alias/invalid arguments | Correlated not-executed rejection; no effect is submitted. Malformed syntax is a generation failure. |
| Provider/stream/parser/observation construction failure | Join admitted work, preserve causes and terminate the decision without automatic retry. |
| Uncertain round closure/delivery | Preserve primary and cleanup evidence; uncertainty cannot authorize retry. |

Successful send or publish confirms admission. Model stop/toolCalls/lengthLimit ends generation. Action and Tool outcomes return via the [shared Agents result adapter](../Support/README.md#interfaces-and-flow). The execution session matches each outcome to the original call. It joins the Shell’s scheduled results with the generation’s direct responses. Independent Tools do not delay that generation.

The output session binds direct Node requests to the live producer. Outside a model round, peer notices submit reply setup, caption and synthesized playback as direct Tools in presentation order. Their completion precedes audio cleanup. The speaking gate reads Speech.States.speaking.

Beginning a model-generated reply, presenting its captions and playing its synthesized speech use scheduled Action calls. The execution session awaits the independent request-wait Tool before invoking Chat and clears the same request on the provider finish event, stream failure or cancellation. Its receipt does not trigger model reasoning. A real model business observation remains deliverable even if internal presentation fails in the same round. Without business observations, the worker handles internal failure through its runtime-failure path.

## Bounds and overflow

| Owner | Bound and failure policy |
| --- | --- |
| Input/output | 32 queued inputs plus reserved continuation/settlement admission; 512 output envelopes. Overflow rejects. Failed output yield marks the worker failed, clears inbox, cancels inference and closes output. |
| Full-duplex semantic state | 32 pending inputs, 16 background candidates, 16 KiB per item, 512 KiB pending text, 32 sources and 64 active inputs. Expanded batch accounting prevents hidden overflow. |
| Mounted context | The complete Markdown and current user input use the Chat request budget. Peer task summaries use up to 3,072 UTF-8 bytes. The request adapter retires earlier unprotected conversation groups to preserve the current context. |
| Pending rounds | 32 retained catalogs/request/call/result/resource snapshots. No admission from cancelled rounds. |
| Round calls / observations | 256 calls including rejected/runtime reply-start work; 65,536 UTF-8 bytes of observation text. Reset each round, overflow fails without replay. |
| Private Task views | 256 identities, at most 32 live; only terminal views are retireable. |
| Pending observation attachments | 32 MiB total, with request limits of five images, 64 messages and 64 KiB counted text/call fields. |
| Native output transport | Four execution slots, 128 retained Tool work records and 32 round-seal workers. Overflow rejects; seal failure wakes the pump and joins cancellation. |
| Decision usage | Counters span continuations, with no production cumulative request/native-call/time ceiling. New user input has an independent budget. |

Shared driver queue and provider lifecycle limits are documented in [Chat](../Support/Chat/README.md#driver-lifecycle-and-capacity). Parser/resource limits belong to [Generation](../Support/Core/Generation/README.md); request validation belongs to [ModelKit](../../ModelKit/Language/LLM/README.md#request-validation-bounds). Queues have owner cancellation/termination, not implicit elapsed-time expiry.

<a id="多源全双工输入与-decision"></a>

## Full-duplex input and Decision

The Assistant startup mount includes the Speech root. Speech.listening exposes the applied microphone policy, and Speech.setListening applies explicit enable or disable intent. Speech.Playback and Speech.Detection can be loaded on demand. Speech.speaking reflects the Boolean speech policy used by Assistant. The model invokes Speech.setSpeaking to enter quiet mode. The Assistant applies the policy to the input coordinator, retires the initiating input’s audio handles, and settles the round normally. The typed speaking policy retains the optional wake condition for that episode. Native quiet-mode entry and wake use the same policy. See [input and mode handling](Input/README.md#speaking-and-quiet).

Nonempty final ASR and local user text enter ordinary admission. A final that arrived while the same session had reply work or playback is eligible for interruption Decision. Keyword detection and model Decision compete for the same reply identity. The first accepted interruption retires the other path for that reply. An ASR final settles its utterance and may trigger Decision while a keyword is still eligible. Idle and wake admissions skip the interrupt Decision. Peer reports and execution feedback retain their own admission paths.

AssistantInputDecision sends a localized sentence quoting the reply captured at admission and the latest user input, followed by one question asking whether the user intends to interrupt. The reply is empty before natural-language output is admitted to playback. ModelKit implements provider encoding and the boolean readout through `noul`.

At receipt the worker captures the reply identity and same-session reply work/playback state before asynchronous admission. After successful queue admission, only inputs captured as busy submit a frozen snapshot to AssistantDecisionQueue in AssistantInputDecision.swift. This role-owned actor owns latest-wins Decision scheduling and bounded serial settlement (32 unsettled jobs including the running item), independently of ordinary queue dispatch. New candidates cancel the current classification; replaced jobs record `superseded` without a boolean, failure or interrupt, while their ordinary inputs remain queued. Only the latest waiting candidate runs after actual inference cleanup; [Input](Input/README.md#decision-scheduling-and-cleanup) owns deadlines and attempt identity fencing. A true result submits an AssistantInterrupt with the captured reply target to the common requestInterrupt entry. It does not cancel execution directly. The worker checks identity and current activity and installs the execution cancellation barrier before crossing actors. Cancellation joins existing model/action/playback cleanup before ordinary queue dispatch resumes. Idle arrivals create no Decision snapshot or job; becoming busy during admission/dispatch does not retroactively classify that input. Ended or replaced targets and duplicate signals have no effect on successors. Pause/stop cancels Decision; close removes that session's jobs, cancels its current classification and invalidates its target.

Selected models are exclusive: D3 Edge, Vela, or existing local/cloud Chat through ModelKit's ChatDecision adapter. Switching dedicated models joins work before unloading. Native timeout is one second, local Chat 500 ms and total age budget two seconds, including waiting for a previous inference to exit. Errors, missing resources, overflow and timeouts remain explicit failures; they never fabricate false, remove queued messages or switch models. A full Decision settlement backlog records a failure while the input remains in the ordinary queue. Native context capacity overflow fails without silently truncating the latest input.

Logs distinguish the raw boolean from the local interruption outcome (`not_requested`, `no_target`, `target_expired`, `interrupted`, `interrupt_failed`, `decision_failed`), selected model, submitted semantic request and failure details. The measured duration covers classification, excluding earlier queue waiting and interruption and cleanup. Historical UI dispositions remain readable but are not produced by the new classifier. Only a completed interruption emits transient Island feedback. There is no discard/continue-listening path, held speech buffer or fragment concatenation.

A full-duplex interruption with listening enabled observes at least 64 actual VAD windows. Assistant retains onset active at admission and any candidate that starts by window 64. Qualifying speech may finish beyond the boundary. A later utterance uses ordinary admission and stays outside the retained batch. Execution cleanup runs in parallel. Dispatch requires confirmed cleanup and, while listening continues, the full window and settled speech. A host stop ends the observation and targets the reply current at revocation. See [post-interruption wait](Input/README.md#post-interruption-wait).

## Input timeline and channels

AssistantInputBatch renders single and multi-source inputs as one timeline: original body followed by trusted source and local-device time. It sorts complete event time then admission sequence. Adjacent ASR entries share one section with newline-separated text and one source line carrying the last fragment’s time. Typed inputs and peer messages delimit speech groups. User uptime maps to local time. Peer messages carry their receipt time. User text resembling trusted source lines/headings is indented. Interruption adds only related prior user intent. Recorded requests are replayed as stored; older input formats are not reprojected.

AssistantGenerationTransport has one ordered reader for Actions and wait boundaries. [Output](Output/README.md) distinguishes round settlement from terminal input cleanup. Reply turn setup and caption printing share Avatar. Both expression functions share Expression, and speech playback uses Speech. Each of these business Channels is FIFO across sources and sessions; different Channels can run under resource/wait constraints. Native calls retain independent pairing and bounded slots. Stream completion is separate from execution and result-delivery completion. See [Actions Shell scheduling](../../Actions/Support/Shell/README.md#scheduling).

Default text segmentation uses first-segment Han/other thresholds of 20/60 and subsequent 60/120, preserving safe word/sentence boundaries. XML/wait boundaries flush without resetting first-segment state; there is no timer flush. A completed text segment produces its caption/synthesis/playback intent.

The original round owns every explicit Action or native Tool result, including failures. The continuation keeps the same conversation turn and task scope. The input timeline contains separately admitted user and peer messages.

## State and image ownership

Actions owns the State tree and complete text/media context. AgentPromptRegistry owns the role's selection and consumes Actions snapshots. Assistant keeps typed workflow data in its conversation repository. See [Actions context consumption](../Support/Context/README.md).

BasicInteraction includes passive native time, power, thermal, network, permissions, audio, locale and accessibility facts plus navigation/windows. Facts never override authorization or execution checks. Resident state inspection reads initialized committed memory only, without persistence restoration or a second mutable registry; unknown is reported before initialization. start owns restoration and its failures.

Camera owns preview bytes, latest/explicit selection and validity. Photography selects actions.camera settings/recording facts and actions.camera.preview; native platform.vision.camera independently reports actual capture facts. Reads neither start the camera nor grant capture permission. Capture/disposition use actual preview/video identity and joined window cleanup.

Web owns one current scope-bound screenshot. WebBrowsing selects ui.web.sessions, ui.windows and actions.web.screenshot. Local paths and WebKit runtime metrics stay out of Assistant context. Feedback text/screenshotID does not trigger image lookup or a separate image message. Unsupported models use bounded page text and an unsupported-delivery manifest. Generated code and Writer transcripts do not enter Assistant parsing.

Every real request, including continuations, appends a user-role message for selected State images via shared Chat. Its text identifies the source, identity and position of each image. Ephemeral images are excluded from retained conversation attachments; independent full request logs keep submitted bytes. Private resourceBindings and image scopes travel separately from model facts/parameters and are replaced each round. Assistant owns no second media cache, image compression policy or historical screenshot selector. A selected image and its current intent/result group remain protected during budget trimming.

Island State exposes activity/title/selection/submission and local presentation facts, not spectrum or physical-device authority. Expanded detail requires existing detail content; iOS owns actual system visibility and geometry. Window summaries do not substitute for screenshot/content evidence.

<a id="语音生产与播放"></a>

## Presentation, speech and cleanup

Assistant reads Speech.WakeName through a read-only Node client. The name remains available to prompt assembly when acoustic matching is disabled. An isolated wake name can play the stored file directly. A command following the name enters the ordinary conversation flow.

AssistantExecutionSession owns separate Task, inference-waiting and Decision feedback activities. Waiting facts originate from the worker; content and internal UI.Island calls are role-owned. A completed interruption of the same generation shows a local leading stop icon for about three seconds. The title serves as an accessibility label. The activity has no detail and preserves the current task’s expansion state. New feedback resets the timer. Suspension or stop clears the icon. Stop joins final presentation cleanup before role retirement. Presentation failure remains observable and internal receipts do not enter inference.

AssistantSpeechOutput submits segmented text and the originating session and input to [Speech.Playback](../../Actions/Tree/Speech/Playback/README.md). Admission returns a reserved audioID. The scheduled playback call uses that ID. Rejected submission revokes the reservation and preserves any cleanup error. Input cancellation and terminal cleanup target only that input in its session. The adapter ends the Speech run before binding a replacement.

Speech presentation has its own identity. Actual audioID playback callbacks prevent old completion from hiding a new activity; synthesis finish cannot hide ongoing playback. Playing takes precedence over producing. Spectrum is a direct player/UI data path. Synthesis admission, provider cleanup and native playback drain are distinct completion boundaries. SpeechPlaybackFailure adapts user-facing copy after actual cleanup while preserving the underlying error.

Worker, speech producer and output scopes outlive pages. Interrupt/pause joins current owned work while retaining the unfinished task; close ends matching execution/State scopes; root stop joins all workers. The execution session calls the worker directly for cleanup. The worker records the operation in its private audit history under `assistant.control`. Listening remains SpeechPerception-owned, and other roles retain their own lifetimes.

AssistantSpeechOutput registers native playback against a reply input before scheduling and tracks the active handle within its session. Cancellation and native completion retire this handle. PlatformKit owns playback intervals for capture policy.

After accepted interruption and cleanup, Assistant reconstructs the reply from function tokens whose mapped Actions all completed successfully. It concatenates retained source ranges in their original order and records structured completion evidence. See [output](Output/README.md) and [workflow](Workflow/README.md).

## Unified interruption control

`AssistantInterrupt.swift` owns the typed `agent.interruption.v1` communication contract. Targets are `.current` (lock the same-session reply when received) or `.reply(UUID)` (match an already captured reply). `AssistantChatWorker.requestInterrupt` is the shared entry for Decision, trusted host controls and authorized Agent messages. Idle user input never invokes Decision; an external idle request returns `no_target`. A public `currentReplyID(sessionID:)` exposes the opaque target to trusted callers without granting communication authority.

The worker validates and claims the reply before invoking AssistantExecutionSession. ExecutionSession cancels generation and joins the matching Actions work through its direct execution management interface. The interruption scope settles independently of each Action and model round. Assistant accepts the session cleanup terminal for the same request ID and dispatches only once the generation and continuation conditions also settle. See [ExecutionFeedback](../Support/Core/Output/README.md) and [Workflow](Workflow/README.md).

Gateway delivers external interruption publications from authorized sources. Assistant checks the subscription, sender incarnation, channel, contract, version and expiry before calling `requestInterrupt`. ApplicationControl publishes explicit interruptions. SpeechPerception publishes speech facts through Gateway and Assistant decides when to interrupt. Publication receipts confirm admission only.

The host calls `requestInterrupt` directly. After admission, AssistantExecutionSession calls `applySessionControl` on the worker and waits for generation and Actions cleanup. The worker accepts direct cleanup while running or paused, even with a full queue. Local observations cannot request interruption or close a session.

```mermaid
flowchart LR
 Text[ASR final / user text] --> Queue[Ordinary input queue]
 Queue --> Dispatch[Dispatch when gates allow]
 Queue -->|Busy at arrival only| Decision[Independent Decision queue]
 Decision -->|targeted true signal| Entry[requestInterrupt]
 Host[Host stop request] --> Entry
 Peer[ApplicationControl] --> Gateway[Gateway / agent.interruption.v1]
 Gateway --> Entry
 Keyword[Zipformer hit] --> Labels[Check configured label and current reply]
 Labels --> Entry
 Entry --> Claim[Claim matching reply and fence dispatch]
 Claim --> Cleanup[Join generation and execution cleanup]
 Claim --> Observe[Count 64 VAD windows and settle qualifying ASR]
 Observe --> Late[Later onsets use ordinary queue]
 Cleanup -->|Scope terminal confirms cleanup| Dispatch
 Observe -->|Windows complete and qualifying speech settles| Dispatch
 Cleanup -->|Unconfirmed| Hold[Keep queue and show Home toast]
```

Decision requests use the selected native or chat-backed model. Before removing its artifact the root stops and joins calls that still use it.

Assistant records the model identity at dispatch and appends execution metadata to the same request after cleanup. The role measures end-to-end classification time.

A keyword interruption records detection latency, model identity and inference time from SpeechPerception. The log includes the outcome after playback cleanup.

The role publishes its lifecycle in business.lifecyclePhase. [Role state contract](../README.md#reflexive-state-reads-and-disclosure)
