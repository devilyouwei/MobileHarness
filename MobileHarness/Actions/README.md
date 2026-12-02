# Actions — Business execution and module lifetime

[Development guide](AGENTS.md)

## Responsibilities and boundaries

Built-in camera, device, voice and settings notices carry English source copy through their existing presentation ports. UI resolves the notices for the selected application language. Bluetooth transport evidence, audio recovery errors, and MOSS validation reports use English. Execution identifiers, structured results, and authorization checks retain their existing meanings.

ActionsContainer is the single App-scoped execution root. It owns compiled function registration, immutable catalog metadata, effect-free input preparation, budgets/resources, actual execution, output validation and joined business/native cleanup. It also owns the [execution Shell](Support/Shell/README.md): Action main and business FIFO scheduling, independent concurrent Tool calls, resource arbitration and the result ledger. App constructs and manages it; App connects the Actions execution endpoint and Agents adapters through Gateway. The endpoint dispatches Action, Tool, and Control calls to the Shell. Agents owns authorization and supplies cognitive host callbacks through App-bound neutral interfaces.

Domains, modules and individual actions remain extensible declarations and function composition. Stateful execution services are retained by the module root and composed through narrow interfaces. Actions registers the implementation, and Agents authorizes access and owns model prompts and Skill teaching, including Basic Interaction’s [Wait action](Shell/Scheduler/SchedulerActions.swift). Default-language function contracts live in `@Action`, and `ActionLocalization` validates [Actions/Resources](Resources/README.md) translations against the declarations. App passes both to Agents. Missing translations retain the `@Action` text. Actions imports neither AgentCore, Agents, Gateway nor App.

## Direct relationships

```mermaid
flowchart LR
    App["App"] -.->|dependencies and lifecycle| X["ActionsContainer"]
    G["Gateway"] -->|registered invocation messages| X
    X -->|completion and failure| G
    X -->|immutable function metadata| C["Agents · authorization"]
    X <-->|injected Task / perception / model-maintenance ports| C
    X <-->|public capabilities and real outcomes| F["UI · PlatformKit · ModelKit · Storage"]
    R["Actions/Resources · translations"] -->|Bundle.module · ActionLocalization| X
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

Cognitive collaboration uses neutral host ports bound by App. The execution root retains its domain services and the injected capabilities they use.

### Action call request, acknowledgment and terminal result

Gateway transports typed Swift values between the caller and the Actions endpoint. The configured Signal channel selects the transport route. The `channel` inside a scheduled Action selects its execution track. The contracts below use the bundled channel names. [Endpoint and reply types](Support/Contracts/ActionExecutionEngine.swift) · [Gateway adapter](../Agents/Support/ActionExecutionTransport.swift)

| Channel and contract | Payload | Reply or delivery |
| --- | --- | --- |
| `action.call` · `action.call.v1` | `ActionCallSignal.call(ScheduledAction)` | The endpoint checks the registered caller identity and enqueues the invocation. Success returns `CallReply.acknowledged(executionID)` on the original request. Admission errors propagate to the caller. |
| `action.call` · `action.call.v1` | `ActionCallSignal.batch(ExecutionBoundary)` with `batchID` and `scope: .start / .end` | Opens or seals the Action branch. The reply is `CallReply.batch(ExecutionSettlement?)`. Start returns nil. On end the caller awaits the settlement handle. The Tool branch has its own boundary on `tool.call`. |
| `action.call.result` · `action.call.result.v1` | `CallResultSignal.action(ExecutionResult)` | Actions sends the terminal outcome to the original endpoint incarnation and session according to its feedback policy. Delivery retries reuse the same execution ID. |

**Request fields.** The Signal envelope carries the contract, transport channel, session ID and message ID. For an invocation the message ID is its execution ID. The following fields belong to the scheduled payload. [ScheduledAction and ExecutionEnvelope](Support/Contracts/ScheduledAction.swift) · [FunctionRequest](Support/Contracts/FunctionRequest.swift)

| Field | Meaning |
| --- | --- |
| `execution.executionID`, `execution.call` | Identity of this execution and the resolved function request. The request contains `actionPath` (domain, module, function) and `parameters: [String: String]`. |
| `channel`, `scope` | Omitting the channel, passing nil, an empty string, or the exact string `"*"` selects the source main. All use the empty string internally. The literal `"main"` selects a named business track. A named channel selects a business track. Scope is nil for a self-closing tag, `.start` for an opening tag or `.end` for a closing tag. |
| `envelope.schedulingScope`, `envelope.callID` | An opaque `.batch(id)` or `.group(id)` identifies the work to join or cancel. The optional call ID correlates this invocation with the caller's request. |
| `envelope.context`, `envelope.correlation`, `envelope.invocationSnapshot` | The context supplies source, session, input and sequence. Correlation carries optional caller-owned return data. The optional snapshot preserves the original arguments or their archive reference. |
| `owner`, `feedback` | The scheduled owner comes from `execution.executionOwner` and must match the authenticated caller on Gateway. Feedback selects all terminal outcomes (`.terminal`), all except success (`.failuresOnly`), or none (`.none`). |
| `lease`, `admissionTicket`, `prepared` | Optional resource lease, shared admission ticket for retries, and optional preparation credential. These are in-process execution objects. |

**Terminal result fields.** The result carries `executionID`, `owner`, the resolved `path` and the original `envelope`. The receiver can read `callID` and the scheduling scope from that envelope. The result's `batchID` accessor reads the batch from the scope. An optional `invocation` snapshot retains evidence of the executed call. [ExecutionResult](Support/Contracts/ExecutionResult.swift) · [ActionCompletion](Support/Contracts/ActionCompletion.swift) · [ActionReport](Support/Contracts/ActionReport.swift)

| Field | Values and interpretation |
| --- | --- |
| `status` | `.succeeded`, `.partialFailure`, `.failed`, `.cancelled`. Overall terminal classification. |
| `effect` | `.notStarted`, `.contractCompleted`, `.unknown`. What the executor can confirm about the effect. For example, cancellation in the queue can establish that execution never started. |
| `completion` | Optional `.completed`, `.value(String)`, `.report(ActionReport)`, `.activityStarted(String)` or `.activityStopped(String)`. A report can preserve individual child paths, statuses, codes and details. |
| `failure` | Optional execution-layer classification: `.handlerFailed`, `.cancelled` or `.resourceUnavailable`. |

For example, `<wait time="3"/>` in batch `B42` produces the following exchange when terminal feedback is enabled. The IDs are abbreviated and fields are shown schematically.

```text
Agent → Actions   action.call         .call  executionID=E17  callID=C9  schedulingScope=.batch(B42)
                                             actionPath=Shell.Scheduler.wait  parameters=["time": "3"]
                                             channel=""  scope=nil  feedback=.terminal
Actions → Agent   original reply      .acknowledged(E17)                     // admitted
Actions → Agent   action.call.result  .action  executionID=E17  envelope.callID=C9
                                               status=.succeeded  effect=.contractCompleted
                                               completion=.completed  failure=nil           // delay elapsed
```

## Directory layout

The module root keeps the execution root (ActionsContainer, ActionsFailure), the compiled catalog (CapabilityModules). [Composition](Composition/) holds the application-assembly files below; each domain directory keeps its Module, Actions namespace and domain-wide contracts at its root with capabilities in subdirectories; reusable mechanisms live in [Support](Support/README.md); static resources (translations) live in [Resources](Resources/README.md) and are packaged by the Actions target.

## Source and target ownership

| Owner | Responsibility |
| --- | --- |
| ActionsContainer / ActionsFailure | Unique root, admission state, preparation credentials, execution workers, execution Shell and structured lifecycle errors. |
| Composition: ActionsBusinessAssembly / ActionsBusinessBindings / ActionsUIFacades | Actions-owned service construction and narrow public binding ports; helper objects retained by the root, not peer containers. |
| CapabilityModules (root) / Composition: BehaviorProtocolBindings / BehaviorAssembly | Explicit compiled declarations, canonical function assembly, dual call projections and Tool feedback policy. |
| [ActionLocalization](Support/Localization/ActionLocalization.swift) | Loads and validates per-language translations of declared function prose from the `Localization` directory of [Resources](Resources/README.md), packaged in the Actions resource bundle. Domains also read their presentation strings from their own directory in this bundle. |
| Composition: ActionEndpoints | Instance-level composition of presentation, speech, camera and Task ports; no capability lookup/downcast. |
| [Album](Album/README.md) | Collected media lookup, photo presentation and video playback in a Home window. |
| [Camera](Camera/README.md) | Capture, camera control and the attachment-based settings album operation. |
| [Album](Album/README.md) | Collected-media queries and controls for the single Home album window. |
| [History](History/README.md) | Queries, full reads, mutations, title jobs and history presentation. |
| [NexArm](NexArm/README.md) | Connection recovery, finite motion, manual/tracking execution and actual feedback. |
| [Shell](Shell/README.md) | Scheduler Actions such as Wait define their own effects. The [execution Shell](Support/Shell/README.md) owns ordering, cancellation and settlement for all Actions. |
| [Speech](Speech/README.md) | Playback, listening, detection and native voice sessions. |
| [System](System/README.md) | Provider, artifacts, device, Task host operations and diagnostics. |
| [UI](UI/README.md) | Callable presentation and interaction facades using UI-owned protocols. Passive Agent activity interpretation remains with Agents. |
| [Web](Web/README.md) | Remote navigation, observation and screenshot execution. |
| [Artifacts](Artifacts/README.md) | Workspace files, streaming edits, render evidence and project windows. |
| [Support](Support/README.md) | FunctionContracts plus explicitly compiled ExecutionRuntime and CallRuntime mechanisms. |

FunctionContracts has no project dependencies. ExecutionRuntime and CallRuntime retain existing target identities with explicit source lists under Support. Actions imports them and selected foundation SDKs; directory placement alone grants no dependency.

## Internal flow

```mermaid
flowchart TB
    Declarations["CapabilityModules · canonical functions"] --> Assembly["BehaviorAssembly · Action / Tool projections"]
    Assembly --> Catalog["Read-only catalog"]
    Assembly --> Prepare["ActionsContainer.prepare · protocol, input and budget"]
    Bindings["ActionsBusinessAssembly · domain services"] --> Execute
    Prepare -->|single-use credential| Permit["execute admission · live resource context"]
    Permit --> Execute["FunctionExecutor · validate and invoke domain handler"]
    Execute -->|value, completion, or structured failure| Receipt["Execution outcome"]
    Prepare -->|discard or invalidation| Release["Release preparation"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Registration and validation

Macros emit canonical declarations and factories. CapabilityModules explicitly binds compiled business functions; there is no hot discovery/update. BehaviorAssembly validates definitions and canonical address uniqueness and projects every installed function into both Action and Tool registries. Both routes use the same implementation and catalog capacity of 256 functions. Missing required bindings, duplicate definitions, invalid metadata and capacity excess prevent configuration. Optional Task capability is absent from the catalog when unbound. Catalog readers receive descriptors only, without handlers or mutation access. Registration is implementation availability; Agents owns exposure and authorization, Gateway owns Signal transport, and this module owns scheduling, resources and business validity. The [overall lifecycle matrix](../README.md#action-lifecycle-responsibilities) describes their complete interaction.

`prepare` resolves the call view, validates argument shape and pure domain decoding, resolves dynamic resources and budget, and retains the invocation behind a single-use PreparedAction. The credential is bound to the root's catalog revision. The [execution Shell](Support/Shell/README.md) owns Channel ordering, paired-phase dependencies and resource arbitration and supplies the resource execution context. `execute` consumes the credential, verifies a live permit for declared resources and rechecks current business conditions through the actual handler. The same FunctionExecutor validates inputs, deadlines, completion/report/value output and cancellation for both call protocols.

The call type selects the execution route. ActionCall enters its source incarnation’s main FIFO in ChannelScheduler. An omitted business channel selects the source main. Paired Actions release their lane after start and return to it for end after the group settles. On release, the configured business Channel orders the Action with calls released by other Agents. Each admitted ToolCall starts directly and may overlap other calls, subject to shared resource admission. A caller can await each Tool result before submitting the next.

Agents alone checks roles, Skills, Tasks and decision snapshots. Actions checks service availability, current session/generation, media/native ownership, business preconditions and permits; it does not authorize role names. Already-admitted work never re-queries Skill permissions.

## Lifecycle, bounds and failures

Construction is inert. App configures after foundations and starts Actions before Gateway/Agents. States are cold, configured, running, suspended, stopping, stopped and failed. Reconfiguration fails. The configured catalog may be read before start, but execution requires running state.

The root uses the canonical catalog cap of 256 registered addresses and enforces the following per-container limits. A full capacity check reports `ActionsContainerError.capacityExceeded`.

| Root limit | Capacity | What counts |
| --- | --- | --- |
| Prepared invocations | 1,024 | Credentials retained by the execution port, including reserved closing phases. Execution consumes each credential once, including when execution capacity or permit checks reject the call. Discard releases its slot. Invalidation and stop discard ordinary preparations while allowing reserved closing phases. |
| Active executions | 256 | In-flight tasks for both Action and Tool calls once they reach the shared execution port. The slot remains occupied until the task returns, including joined cancellation cleanup. |
| Long-lived workers | 8 | Workers registered at configuration and started with the root, such as camera event observation. |
| Cleanup callbacks | 32 | Shutdown callbacks registered at configuration or added through `addCleanup`. Stop runs them in reverse registration order. |

The [Execution Shell](Support/Shell/README.md) bounds concurrent admission tasks, including preparation, and applies independent capacity to queued phases and direct dispatch. Pure preparation never operates a device.

Synchronous invalidation closes execution and cancels active work; foreground transitions join suspension and fence late reopen by revision. App stops Agents and Gateway before Actions, retaining native/host ports through cleanup. Actions stop coalesces, cancels/joins work, invokes cleanup in reverse order and joins native observers. Camera/history/resource/settings interaction workers are included. Primary and multiple cleanup errors remain structured; successful stop releases handlers, descriptors and retained business services. The Actions result ledger owns delivery retries without re-executing a handler.

State acceptance, animation restoration, audio drain, download admission and motor arrival have distinct completion contracts. Committed effects are not undone by later cancellation/delivery failure. See the owning domain READMEs for native bounds and [overall design](../README.md) for cross-module flows.

Effect-only handlers return Void and the execution layer emits a typed `.completed` receipt. Handlers return values for observations consumed by the model or another workflow, such as captured media identity, confirmed settings and query data. A successful receipt still joins execution and delivery. Exceptions and failure reports retain their execution details.

## Limits and defaults

[Root configuration](Config.swift) owns the per-container lifecycle limits above. [FunctionContracts configuration](Support/Contracts/Config.swift) owns the shared name, argument, snapshot, catalog and execution budget limits. [Execution Shell configuration](Support/Shell/Config.swift) owns scheduling capacity, resource budgets, result retention and observation defaults. Domain argument ranges and deadlines are defined by their capability declarations and validators, including the [Camera argument ranges](Camera/README.md#capture-settings-and-recording).

## State summaries and detail queries

Business snapshot readers and explicit detail queries share their owning services. Specific device/resource/provider/history queries retain declared parameters, bounds and real outcomes; no generic environment query or Agent-result lookup is bound into Actions. A query does not grant readiness or initiate an unspecified probe. Application summaries belong to Agents, native summaries to PlatformKit, presentation summaries to UI, and actual execution validation remains here.

NexArm action validation and planners reference PlatformKit device ranges, motion-parameter envelopes and update cadence. Actions owns gesture geometry, resource lifetime and execution-result interpretation; the native SDK owns generic position observation, packet validation and connection-wide pacing/backpressure.

PlatformKit owns NexArm device parameters, tolerances, position observations, travel estimates and native recovery classification and budgets. Actions owns effect targets, resources, execution reporting, device selection and business lifecycle. SDK hardware errors keep their native types for presentation and Action results.

## Reflexive state reads

`ActionsContainer.stateSnapshot() async throws` exposes local execution counts/lifecycle/failures and camera/robot indices using module-local ActionsStateSnapshot. stateReaders() binds exact independent readers from the already-owned business assembly. It never constructs a lazy business service. Camera and robot snapshots are owned by their execution services; UI expression facts remain UI-owned. A domain/module declaration is not another container. Runtime counts are observations, not effect receipts. Failed lifecycle or unconfirmed cleanup is a fault; an idle operation is not.

State follows the existing execution-service lifetime. Camera running facts are initially unknown and seeded by its owned observation worker, then maintained at native events and operation completion. Robot facts remain in the service’s latest link observation and motion owner’s memory; reading State does not initialize devices, issue feedback commands or start workers.

App explicitly sequences execution preparation: AgentContainer prepares cognitive inputs; ActionsContainer.configureBusiness owns business assembly preparation and returns execution/catalog/host ports; ActionsContainer.configureExecution then builds the execution Shell over its port and the injected resource definitions; the Agent preparation validates Skill coverage; App passes the host and ports to AgentContainer.configureExecution. Agents registers the Actions endpoint and each role at service startup. The executionBindings lifecycle node retains this configuration boundary for partial-start rollback and reverse cleanup. Actions owns internal function binding; App owns the cross-module sequence.

ActionsContainer owns camera/device scene invalidation and joined native suspension through its configured nativeForeground callback. Suspension joins executing work and native cleanup before resume; failures prevent reopening admission. Camera page visibility is a separate App-supplied input combined with scene admission. Agents never shuts down these execution owners.

ActionsContainer.makeBusiness receives ActionsDependencies, creates the private ActionsBusinessAssembly, Bluetooth workflow and photo store, and returns the root plus ActionsHostCapabilities. Public camera/device protocols and UI facades expose only host operations. The root owns cleanup immediately, including stop before catalog configuration. configureBusiness(request:) consumes the internally owned assembly after foundations are ready; App cannot construct or access it.

BasicInteraction calls the public listening Actions through Gateway. Actions obtains the authoritative policy revision from the perception port, applies it and joins native cleanup. A listening stop Action can finish within its own reply. Gesture and lifecycle stops use reply cancellation. [Listening design](Speech/Listening/README.md)

The Window module binds six generic presentation controls in the standard catalog with scheduled Actions and direct/returning Tools. WindowExecutionService delegates business lifecycle through WindowContentLifecycle; CameraCoordinator supplies the first implementation. The same UI state and finite receipts are used for model and button requests.

Camera coordinates independent photo and background visual demand over one PlatformKit capture capability. CameraModule binds Capture and Perception explicitly; Perception uses openVision/closeVision/retryVision/flipVision in the unified CameraActions namespace. Both groups use scheduled Action and direct/returning Tool policies. Business lens admission reads UI presentation ordering, then invokes the same native switch; device running/facing State belongs solely to platform.vision.camera.

## Photo/video and listening coordination

ActionsBusinessAssembly connects CameraCoordinator's recording audio hold to the active VoiceSessionCoordinator and injects joined image/video export through PlatformKit.Vision. CameraRecordingSession owns recording completion and pending media independently of window mounting; speech owns listening generation/restoration. Camera, UI, PlatformKit and Storage keep separate facts and completion contracts. The fixed Capture/Video/Perception entry points remain domain-owned @Actions; scheduled Action and direct Tool projections are shared by all three Camera modules. See [Camera](Camera/README.md) and [Listening](Speech/Listening/README.md).

IslandModule provides direct Tools for publishing, updating and ending activities and requesting compact or expanded presentation. UI owns identities, layout, animation and system submission. ActionsBusinessAssembly builds a single service. Roles call with their own identity and clean up their own activities and tasks. Playback spectrum follows the actual player through a dedicated UI port.

setSceneActive joins native scene service invalidation. The Actions root and unrelated accepted work remain active. Camera and Bluetooth enforce their own foreground requirements. setForeground(false), invalidate and stop cancel all work. Speech/Listening owns half-duplex admission and continuous capture.

## Web operations

[Web](Web/README.md) owns remote browsing, inspection, navigation and screenshot execution. [Artifacts](Artifacts/README.md) owns current workspace files, streaming edit transactions, render evidence and multi-window presentation. ActionsBusinessAssembly injects foundation ports and returns a task-bound streaming continuation; short literal patches validate fresh read ownership and unique matches before atomic replacement; no development model runs inside Actions. Writer reaches keyword workspace search and existing-work presentation through native tools. Assistant delegates the goal. Explicit creation or entry prepares the editing session before file operations. Writer selects explicit rendering or per-edit streaming previews. Artifacts performs bounded native file operations and reports render evidence. Actions owns and joins scene preview restoration separately from scene admission, and a failed restoration is reported at its window.

Camera and Web provide their icons when creating UI windows. UI.Window owns icon admission, minimized size and native rendering.

Production BehaviorAssembly projects Action calls to the scheduler and Tools to direct execution. Both adapters can share a function and resource checks. Assistant Skills use XML Actions. Writer uses its own Tool catalog. Explicit host and test registration retain their supplied policies.

UI.Island Tools execute producer-supplied content. Assistant and Writer manage their own tasks. Assistant manages inference waiting and speech synthesis and playback. SpeechPerception manages listening and recognition. VisionPerception and ApplicationControl manage photography and connection presentation.

Writer workspace commands, including preview/describe, enter through Gateway direct tools. The admitted edit returns a stream identity and structured file facts for Writer's content request. Source append/complete/abort use the host-bound ArtifactStreaming continuation with editor/stream validation and caller backpressure. Revoke closes ordinary continuation admission. Release joins actual work before retiring the editor, and Actions root shutdown provides final cleanup. Tool completion, file completion and Writer task completion are separate boundaries. Source intake checkpoints the draft independently of safe previews. Explicit render joins pending previews and executes complete scripts. Finish requires current render evidence and publishes once. See [Artifacts](Artifacts/README.md#editing-lifecycle).

Web can select an existing Writer session by windowID for reads, screenshots and navigation through business and native validation. Writer retains edit authorization. Composition supplies UI's root session lookup.

Writer model selection reads writerThinking, defaulting to minimum. An explicit enable selects enabled. Running executions retain their configuration snapshot. Assistant owns its separate policy.

Island business execution has one typed entry, IslandActions.execute. Each role calls registered internal tools through its own Gateway identity. The shared execution service validates commands and returns actual receipts; it owns no business-phase observer. Playback spectra and UI gestures/layout/lifecycle retain their specialized interfaces. See [Runtime](UI/Runtime/README.md).

Caption execution gives recognition and replies independent slots. SpeechPerception opens and closes the recognition slot with setTranscript/finishTranscript. A reply owner replaces the reply slot at beginReplyTurn. Presentation guards reject stale updates, and UI retains text through playback and listening transitions. See [Conversation execution](UI/Conversation/README.md).

Artifacts owns titles, action subtitles, the latest snapshot per project and scene restoration. Writer submits names and steps through Gateway. Actions updates UI locally. Scene hiding preserves files and business execution and defers rendering. Restoration respects closed or minimized windows. [Artifacts](Artifacts/README.md)

Artifacts receives a neutral WorkspaceRepository through ActionsDependencies. StorageDatabase.WorkspaceStore coordinates current file publication and its SQL index. Actions owns editing, format validation and rendering.

Camera owns memory-only photo capture, automatic latest and explicit image selections, and saving by previewID. Opening the camera and taking a photo are independent Actions ordered by the Actions Shell on the Camera Channel (cancelCapture uses a separate CameraCancel Channel so it can cancel the pending countdown); takePhoto accepts a single-shot countdown without changing capture preferences. Its scoped State reader supplies immutable image attachments; ordinary inspection remains metadata-only. Storage owns bytes/persistence, Agents owns Skill selection, and App binds the interfaces.

History validates recorded attachment identity and reads logged request bytes only. Clearing logs removes their images and generation metadata. No history read loads State or triggers model feedback.

Camera uses memory-only preview_N references within one window lifetime, independently of saved media_N. Private resource bindings fence reused labels. Saving retains marked cache entries; window close clears them, while minimization/background only suspends model delivery.

History.Conversation.clearLogs physically deletes optional logs for one request_N or the shared database. Memory invokes the function and handles its result. Storage retains conversations, messages and business request records. UI refreshes prompt availability.

Assistant owns the foreground goal controls state.set and state.clear. Its peer control send requires agent_id and text to relay a message to a peer Agent; the receiving Agent owns task admission, workspace selection and completion. History reads role-owned messages and shared log details. Prompt images decode only logged request bytes; no history-to-camera-cache or history-to-album fallback port is assembled.

The history UI facade receives read, pagination, summary, deletion and log-cleanup ports. Archived replies are displayed from recorded evidence.

Speech/Listening retires failed native capture locally and bounds recovery. Explicit user stop and lifecycle shutdown cancel the session. Failures and cleanup evidence use existing result and container interfaces. A business Action failure leaves listening active.

ActionsBusinessBindings supplies committed configuration for each Decision classification, including the local mode and optional cloud factory. The factory uses the snapshot's provider ID, model and shared credentials. UI receives read-only classification path and queue counts. Agents owns classification and cancellation policy.

Assistant publishes transient Decision feedback through UI.Island Tools. Actions executes activity publication and completion.

WebExecutionService retains one current viewport screenshot. ActionsBusinessBindings.readWebScreenshot exposes a scope-isolated multimodal snapshot through App to Agents. actions.web.screenshot projects metadata. The image stays outside MediaStore. [Web](Web/README.md)

Provider settings validate new local selections by artifact identity and store Writer's local mode separately from Decision's exclusive selection. Composition exposes the selected Decision factory. A local failure is returned to the caller. [Provider](System/Provider/README.md)

Speech detection preferences are persisted by System/ModelResources and exposed through an injected read-only composition port; Actions does not implement VAD segmentation. See [ModelResources](System/ModelResources/README.md).

Model resource preferences include independent speech denoising enablement. Actions owns installed-resource validation, persistence and settings transactions, and exposes a read-only preference to Agents through App. PCM remains inside SpeechPerception and ModelKit.

Speech registers audioID with the host through ActionsBusinessBindings before scheduling PCM and reports native playback status and monotonic timestamps. Actions joins native completion into cleanup. Agents applies actual playback intervals to speech onset criteria and uses round and interruption settlements to retire old executions.

The execution Shell exposes separate start and terminal facts for feedback-enabled calls. The terminal retains the result, effect and failure evidence. Session cancellation closes matching admissions, joins all selected work and reports whether native cleanup was confirmed. Agents owns model-round and interruption-scope feedback. Actions joins an opaque batch for its exact execution owner. See [execution feedback](Support/Shell/README.md#results-and-feedback).

Agent–Action feedback retains [ActionInvocationSnapshot](Support/Contracts/README.md): Agents captures the function/arguments before Gateway dispatch, Storage archives large snapshots, and Gateway carries the value through success/failure. Actions continues to own business execution and real completion. Camera and NexArm external facts use producer-owned media/state listeners injected through existing ports.
