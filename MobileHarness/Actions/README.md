# Actions — Business execution and module lifetime

[Development guide](AGENTS.md)

## Responsibilities and boundaries

Built-in camera, device, voice and settings notices carry English source copy through their existing presentation ports. UI resolves the notices for the selected application language. Bluetooth transport evidence, audio recovery errors, and MOSS validation reports use English. Execution identifiers, structured results and cancellation retain their existing meanings.

ActionsContainer is the single App-scoped execution root. Business construction and app State input binding live in Composition/ActionsBusinessAssembly.swift. The root retains the business owner and compiled capability tree without maintaining another State registry or checking concrete business types. It owns compiled function registration, immutable catalog metadata, effect-free input preparation, budgets/resources, actual execution, output validation and joined business/native cleanup. It also owns the [execution Shell](Support/Shell/README.md): Action main and business FIFO scheduling, independent concurrent Tool calls, resource arbitration and the result ledger. App constructs and manages it; callers submit Action, Tool and Control requests directly to the container.

Domains, modules and individual actions remain extensible declarations and function composition. Stateful execution services are retained by the module root and composed through narrow interfaces. Actions registers the implementation and assembles tree-based capability context, including the root [wait Action](Tree/SystemActions.swift). Agents owns its model request assembly. The macros reflect structural contracts and reference [Node-owned string catalogs](Tree/README.md#static-resources). App passes validated Action translations and localized State readers to Agents. Actions imports neither AgentCore, Agents, Gateway nor App.

The [capability tree](Support/Contracts/CapabilityTree/ActionCapabilityTree.swift) joins Node paths and localized summaries to bound Actions, States and scoped Instructions. Each prompt mount starts at System and includes configured startup nodes such as `UI`. A mounted view supplies structured Action declarations, native Tool contexts, States and scoped Instructions. Each Tool context contains the canonical path, localized description and scalar parameter schema. Agents assigns provider names and packages the request. The [directory prompt](Support/Contracts/CapabilityTree/ActionTreePrompt.swift) groups each expanded node into Actions, States and Instructions with recursive child headings, omitting empty groups. Unexpanded nodes show the available recursive Action/State counts from the installed tree, without sampling live State. From System, loading `Web` exposes all its direct operations, parameters, results, page observations and screenshot State. A direct deep load includes its ancestors as navigation context. If a mounted State reader throws, its Value contains the error description as a JSON string and sampling continues with the next State. Request cancellation stops the read. Request-time sampled(view:) inserts live facts under each mounted State and returns typed media keyed by State path. The mount selects bundled Action translations by request language and returns the complete text by default. Callers can supply an explicit UTF-8 byte budget. The recommended mount.treePrompt() entry returns ActionTreePrompt: complete tree text through `markdown` and flat described raw media through `media`. It samples the shared State once, with no caller binding or per-State permission filter. Agent needs no tree, declaration or State reader logic to assemble its prompt. Granular views, readers and samples remain available for inspection. Agent owns model-request assembly and any required media encoding. The [authoring template](AGENTS.md#node-template) shows how a host binds a node instance and its services. Registered start/end callbacks share the opening's execution frame; the prompt includes the supported tag forms. The Markdown hierarchy reflects the mounted directory after load and unload without a duplicate tree State. System exposes its session dictionary as one named State, including when empty. Its schema and sampled value use the common State renderer. Its reader binds to the selected caller cache snapshot. Root instance methods use an injected SystemSession port for control, while SystemActionApp commits caller mount changes after success and selects the generated `wait` and host-bound `send` functions for scheduling.

ActionCapabilitySessions owns caller-local mounts, load history, recent-use replacement and context publication. ActionsContainer injects its admission observer into the Shell. The observer captures eligible mount selections before scheduling and credits them after successful admission. Publishing a fresh context maintains the usage window and evicts idle selections; load pressure replaces low-use selections. Roles can opt into the promptBytes tie-breaker to compare remaining Markdown sizes when usage counts tie. A caller can use a frozen prompt snapshot to inspect selected paths or measure the remaining Markdown after releasing loads. The weighted policy uses that same size calculation with the latest observed State sizes. Agents consumes snapshots and submits commands without managing retention. Installed handlers remain independently callable.

## Direct relationships

```mermaid
flowchart LR
    App -->|makeBusiness, configureBusiness, start, stop| Root[ActionsContainer]
    Agents -->|mount, context, State reads and observation| Root
    Agents -->|enqueue, execute, control, scope and lease management| Engine[Actions execution engine]
    Root -->|owns| Engine
    Engine -->|start, control and terminal feedback or direct completion| Agents
    Root -->|bound business services| Ports[UI, PlatformKit, ModelKit and Storage capabilities]
```

| Interface | Consumer and contract |
| --- | --- |
| [Business assembly](Composition/ActionsBusinessAssembly.swift) | App calls `makeBusiness` to obtain the root and native host capabilities. After foundation startup, `configureBusiness` returns [business bindings](Composition/ActionsBusinessBindings.swift) for the host, including settings, voice, artifacts and presentation. |
| [Installed execution catalog](ActionsContainer.swift) | `catalog()` describes the functions registered in this host, including native-only handlers. Callers receive descriptors. |
| [Capability directory](Composition/CapabilityModules.swift) | `capabilityTree()` exposes the installed, discoverable Actions, State readers and System controls. See the [App capability tree](Tree/README.md#app-capability-tree) and [System root](Tree/README.md#root-capability-tree) for canonical addresses. |
| [Mount and observation](ActionsContainer.swift) | `capabilitySessions` owns caller-local directory commands and immutable tree snapshots. `makeMount` remains a low-level value projection. The container also exposes `perform`, `treePrompt`, `getState` and `observeState`. Actions owns prompt visibility and replacement. |
| [Model-facing prompts](Composition/ActionPrompts.swift) | Two independent parts that the caller places: `ActionShellPrompt` (call forms, Channel scheduling, wait, failures and limits) and `ActionTreePrompt` (the sampled collapsible tree with State media). The Shell text describes the tree that follows it. `ActionCallLimits.callsPerScope` is the call bound shared with callers. |
| [Execution engine](Support/Contracts/ActionExecutionEngine.swift) | Agents binds feedback and uses the engine for scheduled calls, direct calls, controls, batch settlement, cancellation and resource leases. |
| [Preparation port](Support/Contracts/ActionsExecutionPort.swift) | The Shell calls `prepare`, consumes the single-use credential with `execute`, or releases it with `discard`. |

The container owns a default prompt mount. Independent conversations can obtain their own value-type mount with makeMount(startup:). perform applies the root presentation and cache commands. context samples only visible States. getState(path:) samples the named installed reader directly and returns its facts and raw media. Reading never expands a node.

Scheduled calls return an execution ID at admission. Bind execution feedback before submitting scheduled work to receive starts, control updates and terminal results. Tools return their ActionCompletion directly. The execution engine retains its batch boundaries, cancellation, resource leases and result ledger. An execution's scheduling channel selects its FIFO within Actions. The compiled App supplies its channel metadata for mounted declarations. System marks caller-local commands on the same declaration contract so the role can dispatch them to its bound mount.

## Directory layout

The module root owns the [Node, Action and State macros](ActionMacros.swift), ActionsContainer, ActionsFailure and the container limits in [Config.swift](Config.swift). [System](Tree/README.md#root-capability-tree) declares the permanent root Node and its resources. [Composition](Composition/) assembles the compiled app catalog and host services. [Tree](Tree/README.md) groups Action declarations and State readers by their owning App or explicit child Node. Directory names carry no runtime identity. [Support](Support/README.md) owns shared mechanisms and contracts. Each app owns its static resources.

## Source and target ownership

[Tree](Tree/README.md) owns the business packages. Each root entry publishes an app identity and summary, its declarations and its runtime module factories. CapabilityModules reads the generated index for discovery, exact-scope workflow lookup and host binding.

| Owner | Responsibility |
| --- | --- |
| ActionsContainer / ActionsFailure | Unique root, admission state, preparation credentials, execution workers, execution Shell and structured lifecycle errors. |
| Composition: ActionsBusinessAssembly / ActionsBusinessBindings / ActionsUIFacades | Actions-owned service construction, makeBusiness factory and App State input binding; narrow public binding ports; helper objects retained by the root, not peer containers. |
| Composition: CapabilityModules / Composition: BehaviorProtocolBindings / BehaviorAssembly | Generated app index, app-owned declarations, canonical function assembly, dual call projections and Tool feedback policy. |
| [ActionLocalization](Support/Localization/ActionLocalization.swift) | Loads and validates per-language translations of declared function prose from the app-owned [string catalogs](Tree/README.md#static-resources). The build plugin packages native strings tables in the Actions target. State schemas and presentation text select the caller’s language from the same package. |
| Composition: ActionEndpoints | Instance-level composition of presentation, speech, camera and Task ports; no capability lookup/downcast. |
| [Album](Tree/Album/README.md) | Collected media lookup, photo presentation and video playback in a Home window. |
| [Camera](Tree/Camera/README.md) | Capture, camera control and the attachment-based settings album operation. |
| [History](Tree/History/README.md) | Record queries, full reads, mutations, title jobs and archive change notifications. |
| [NexArm](Tree/NexArm/README.md) | Connection recovery, finite motion, manual control, person following from published pose observations, motor arbitration and actual feedback. |
| [System root app](Tree/README.md) | Hosts the app directory and role/session GlobalState. set and unset update that state. Wait runs on the selected channel. Load and unload operate on the caller’s installed directory. `send` delivers peer messages through an injected port. The [execution Shell](Support/Shell/README.md) owns ordering, cancellation and settlement for all Actions. |
| [Speech](Tree/Speech/README.md) | Speaking policy, playback, listening, detection and native voice sessions. |
| [Task](Tree/Task/README.md) | Foreground task State, lifecycle, recovery and task progress presentation. |
| [UI](Tree/UI/README.md) | Callable presentation and interaction facades using UI-owned protocols. Generic GUI observations remain app-owned; feature observations live with their feature Apps. |
| [Web](Tree/Web/README.md) | Remote navigation, observation and screenshot execution. |
| [Editor](Tree/Editor/README.md) | Workspace files, streaming edits, render evidence and project windows. |
| [Device](Tree/Device/README.md) | Read-only typed native host facts. |
| [Diagnostics](Tree/Diagnostics/README.md) | Read-only model, storage, transport, application and role runtime observations. |
| [Expression](Tree/Expression/README.md) / [Avatar](Tree/Avatar/README.md) | Independent expression effects and conversational presentation, with app-owned States. |
| [Settings](Tree/Settings/README.md) | Configuration Actions and read-only draft and diagnostic observations. |
| [Support](Support/README.md) | FunctionContracts plus explicitly compiled ExecutionRuntime and CallRuntime mechanisms. |

FunctionContracts has no project dependencies. ExecutionRuntime and CallRuntime retain existing target identities with explicit source lists under Support. Actions imports them and selected foundation SDKs; directory placement alone grants no dependency.

## Internal flow

```mermaid
flowchart TB
    Declarations["CapabilityModules · canonical functions"] --> Assembly["BehaviorAssembly · Action / Tool projections"]
    Assembly --> Catalog["Read-only catalog"]
    Assembly --> Tree["Installed capability tree"]
    Tree --> Sessions["ActionCapabilitySessions · load history and replacement"]
    Admission["Shell admission"] -->|accepted usage| Sessions
    Sessions --> Context["Immutable context and callable view"]
    Assembly --> Prepare["ActionsContainer.prepare · protocol, input and budget"]
    Bindings["ActionsBusinessAssembly · domain services"] --> Execute
    Prepare -->|single-use credential| Permit["execute admission · live resource context"]
    Permit --> Execute["FunctionExecutor · validate and invoke domain handler"]
    Execute -->|value, completion, or structured failure| Receipt["Execution outcome"]
    Prepare -->|discard or invalidation| Release["Release preparation"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Registration and validation

The [UI app entry](Tree/UI/UIActionApp.swift) publishes its identity, bundled instructions, Actions and read-only State declarations. The business assembly binds those readers to its live scene. Window capture exposes shared original media through the presentation State.

Macros emit canonical declarations and factories. CapabilityModules explicitly binds compiled business functions; there is no hot discovery/update. BehaviorAssembly validates definitions and canonical address uniqueness and projects every installed function into both Action and Tool registries. Both routes use the same implementation and catalog capacity of 256 functions. Missing required bindings, duplicate definitions, invalid metadata and capacity excess prevent configuration. Optional app capabilities are absent from the catalog when unbound. Catalog readers receive descriptors only, without handlers or mutation access. Every installed function is callable through the container. Actions owns scheduling, resources and business validation. The [overall lifecycle matrix](../README.md#action-lifecycle-responsibilities) describes their complete interaction.

`prepare` resolves the call view, validates envelope shape and any explicitly supplied pure validator, resolves dynamic resources and budget, and retains the invocation behind a single-use PreparedAction. The credential is bound to the root's catalog revision. The [execution Shell](Support/Shell/README.md) owns Channel ordering, paired-phase dependencies and resource arbitration and supplies the resource execution context. `execute` consumes the credential, verifies a live permit for declared resources and rechecks current business conditions through the actual handler. The same FunctionExecutor validates inputs, deadlines, completion/report/value output and cancellation for both call protocols.

The call type selects the execution route. ActionCall enters its source root and traverses shared Channels along its owning Node path. An opening at any node waits for earlier phases forwarded through that node before starting its body. Its close joins lexical descendants before returning to the same Channel. Each admitted ToolCall starts directly and may overlap other calls, subject to shared resource admission. A caller can await each Tool result before submitting the next.

Actions checks service availability, execution session/generation, native ownership, business preconditions and permits; it does not authorize role names. App State is shared and has no media-owner or per-State grant filter.

Direct consumers can observe installed App State paths through [State observation](Support/Contracts/README.md#observing-installed-state). An App can bind its committed changes to the same reader used by prompts. Prompt mount changes affect reflection only.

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

Synchronous invalidation closes execution and cancels active work; foreground transitions join suspension and fence late reopen by revision. App stops Agents and Gateway before Actions, retaining native/host ports through cleanup. Actions stop coalesces, cancels/joins work, invokes cleanup in reverse order and joins native observers. Camera/history/resource/settings interaction workers are included. Stop aggregates failures from suspension, Shell shutdown and cleanup callbacks. Within suspension, the container awaits Shell suspension and then native deactivation. Either failure alone propagates unchanged. If both fail, suspension throws an `ActionsFailure` with code `.cleanupFailed`, the Shell error in `underlying` and the native error in `cleanupErrors`. Admission stays closed. Successful stop releases handlers, descriptors and retained business services. The Actions result ledger owns delivery retries without re-executing a handler.

State acceptance, animation restoration, audio drain, download admission and motor arrival have distinct completion contracts. Committed effects are not undone by later cancellation/delivery failure. See the owning domain READMEs for native bounds and [overall design](../README.md) for cross-module flows.

Effect-only handlers return Void and the execution layer emits a typed `.completed` receipt. Handlers return values for observations consumed by the model or another workflow, such as captured media identity, confirmed settings and query data. Scheduled execution records the terminal outcome before the Shell delivers it. Direct execution returns its completion to the waiting caller. Exceptions and failure reports retain their execution details.

## Limits and defaults

[Root configuration](Config.swift) owns the per-container lifecycle limits above. [FunctionContracts configuration](Support/Contracts/Config.swift) owns the shared name, argument, snapshot, catalog and execution budget limits. [Execution Shell configuration](Support/Shell/Config.swift) owns scheduling capacity, resource budgets, result retention and observation defaults. Domain argument ranges and deadlines are defined by their capability declarations and validators, including the [Camera argument ranges](Tree/Camera/README.md#capture-settings-and-recording).

## State summaries and detail queries

Business snapshot readers and explicit detail queries share their owning services. Specific device/resource/provider/history queries retain declared parameters, bounds and real outcomes; no generic environment query or Agent-result lookup is bound into Actions. A query does not grant readiness or initiate an unspecified probe. Application summaries belong to Agents, native summaries to PlatformKit, presentation summaries to UI, and actual execution validation remains here.

NexArm action validation and planners reference PlatformKit device ranges, motion-parameter envelopes and update cadence. Actions owns gesture geometry, resource lifetime and execution-result interpretation; the native SDK owns generic position observation, packet validation and connection-wide pacing/backpressure.

PlatformKit owns NexArm device parameters, tolerances, position observations, travel estimates and native recovery classification and budgets. Actions owns effect targets, resources, execution reporting, device selection and business lifecycle. SDK hardware errors keep their native types for presentation and Action results.

## Reflexive state reads

ActionsContainer.statistics exposes native execution accounting for host diagnostics. Public State declarations live exclusively in Tree. `Diagnostics.application` projects execution counts; feature Nodes own their observations. No module-wide State registry or second snapshot tree is maintained.

State follows the existing execution-service lifetime. Camera owns capture activity and projects each transition into its presentation State and Island slot. Window visibility comes from UI; hardware telemetry comes from PlatformKit. Camera running facts are initially unknown and seeded by its owned observation worker, then maintained at native events and operation completion. Robot facts remain in the service’s latest link observation and motion owner’s memory; reading State does not initialize devices, issue feedback commands or start workers.

App sequences execution preparation. Agents supplies its caller and catalog requirements. Actions configures its owned business assembly and execution Shell. App injects the configured ActionsContainer into Agents and supplies separate Gateway capabilities for peer endpoints. Agents binds direct callbacks to the original role incarnation before startup. The executionBindings lifecycle node retains both paths for reverse cleanup and partial-start rollback.

ActionsContainer owns camera/device scene invalidation and joined native suspension through its configured nativeForeground callback. Suspension joins executing work and native cleanup before resume; failures prevent reopening admission. Camera presentation visibility is a separate App-supplied input combined with scene admission. Agents never shuts down these execution owners.

ActionsContainer.makeBusiness receives ActionsDependencies, creates the private ActionsBusinessAssembly, Bluetooth workflow and photo store, and returns the root plus ActionsHostCapabilities. Public camera/device protocols and UI facades expose only host operations. The root owns cleanup immediately, including stop before catalog configuration. configureBusiness(request:) consumes the internally owned assembly after foundations are ready; App cannot construct or access it.

The caller invokes listening Actions through the container. Actions obtains the authoritative policy revision from the perception port, applies it and joins native cleanup. A listening stop Action can finish within its own reply. Gesture and lifecycle stops use reply cancellation. [Listening design](Tree/Speech/README.md)

The UI Node binds generic window controls in the standard catalog with scheduled Actions and direct/returning Tools. WindowExecutionService delegates business lifecycle through WindowContentLifecycle; CameraCoordinator supplies the first implementation. The same UI state and finite receipts are used for model and button requests.

Camera coordinates independent photo and background visual demand over one PlatformKit capture capability. CameraActionApp binds capture and perception services explicitly; Perception uses openVision/closeVision/retryVision/flipVision in the Camera Node. Both groups use scheduled Action and direct/returning Tool policies. Business lens admission reads UI presentation ordering, then invokes the same native switch; device running/facing State belongs solely to Camera.hardware.

## Photo/video and listening coordination

ActionsBusinessAssembly connects CameraCoordinator's recording audio hold to the active VoiceSessionCoordinator and injects joined image/video export through PlatformKit.Vision. CameraRecordingSession owns recording completion and pending media independently of window mounting; speech owns listening generation/restoration. Camera, UI, PlatformKit and Storage keep separate facts and completion contracts. The fixed Capture/Video/Perception entry points remain domain-owned @Actions; scheduled Action and direct Tool projections are shared by the Camera operations. See [Camera](Tree/Camera/README.md) and [Listening](Tree/Speech/README.md).

IslandActivities provides direct Tools for publishing, updating and ending activities and requesting compact or expanded presentation. UI owns identities, layout, animation and system submission. ActionsBusinessAssembly builds a single service. Roles call with their own identity and clean up their own activities and tasks. Playback spectrum follows the actual player through a dedicated UI port.

setSceneActive joins native scene service invalidation. The Actions root and unrelated accepted work remain active. Camera and Bluetooth enforce their own foreground requirements. `setForeground(false)`, `invalidate` and `stop` close ordinary admission and cancel active non-closing work. Reserved closing phases can finish cleanup. The Speech App owns half-duplex admission and continuous capture.

## Business workflows and execution bindings

[Web](Tree/Web/README.md) owns remote browsing, inspection, navigation and screenshot execution. [Editor](Tree/Editor/README.md) owns current workspace files, streaming edit transactions, render evidence and multi-window presentation. ActionsBusinessAssembly injects foundation ports and returns a task-bound streaming continuation; short literal patches validate fresh read ownership and unique matches before atomic replacement; no development model runs inside Actions. Writer reaches keyword workspace search and existing-work presentation through native tools. Assistant delegates the goal. Explicit creation or entry prepares the editing session before file operations. Writer selects explicit rendering or per-edit streaming previews. Editor performs bounded native file operations and reports render evidence. Actions owns and joins scene preview restoration separately from scene admission, and a failed restoration is reported at its window.

Camera and Web provide their icons when creating UI windows. The foundation UI Window component owns icon admission, minimized size and native rendering.

Production BehaviorAssembly projects Action calls to the scheduler and Tools to direct execution. Both adapters can share a function and resource checks. Scheduled callers use XML Action declarations. Direct callers use the same function inventory through Tool bindings. Explicit host and test registration retain their supplied policies.

The UI activity Tools execute producer-supplied content. Assistant and Writer manage their own tasks. Assistant manages inference waiting and speech synthesis and playback. SpeechPerception manages listening and recognition. VisionPerception and ApplicationControl manage photography and connection presentation.

Writer workspace commands, including preview/describe, enter through direct tools. The admitted edit returns a stream identity and structured file facts for Writer's content request. Source append/complete/abort use the host-bound ArtifactStreaming continuation with editor/stream validation and caller backpressure. Revoke closes ordinary continuation admission. Release joins actual work before retiring the editor, and Actions root shutdown provides final cleanup. Tool completion, file completion and Writer task completion are separate boundaries. Source intake checkpoints the draft independently of safe previews. Explicit render joins pending previews and executes complete scripts. Finish requires current render evidence and publishes once. See [Editor](Tree/Editor/README.md#editing-lifecycle).

Web can select an existing Writer session by windowID for reads, screenshots and navigation through business and native validation. Writer retains edit authorization. Composition supplies UI's root session lookup.

Writer model selection reads writerThinking, defaulting to minimum. An explicit enable selects enabled. Running executions retain their configuration snapshot. Assistant owns its separate policy.

Island business execution has one typed entry, IslandActivities.execute. Each role calls registered internal tools with its execution owner. The shared execution service validates commands and returns actual receipts; it owns no business-phase observer. Playback spectra and UI gestures/layout/lifecycle retain their specialized interfaces. See [Runtime](Tree/UI/README.md).

Caption execution gives recognition and replies independent slots. SpeechPerception opens and closes the recognition slot with setTranscript/finishTranscript. A reply owner replaces the reply slot at beginReplyTurn. Presentation guards reject stale updates, and UI retains text through playback and listening transitions. See [Conversation execution](Tree/Avatar/README.md).

Editor owns titles, action subtitles, the latest snapshot per project and scene restoration. Writer submits names and steps through the container. Actions updates UI locally. Scene hiding preserves files and business execution and defers rendering. Restoration respects closed or minimized windows. [Editor](Tree/Editor/README.md)

Editor receives a neutral WorkspaceRepository through ActionsDependencies. StorageDatabase.WorkspaceStore coordinates current file publication and its SQL index. Actions owns editing, format validation and rendering.

Camera owns memory-only photo capture, automatic latest and explicit image selections, and saving by previewID. Opening the camera and taking a photo are independent Actions ordered by the Actions Shell on the Camera Channel; takePhoto accepts a single-shot countdown without changing capture preferences. Its shared State reader supplies immutable image attachments; ordinary inspection remains metadata-only. Camera owns preview bytes, Storage owns explicit persistence, and App binds the interfaces.

History validates recorded attachment identity and reads logged request bytes only. Clearing logs removes their images and generation metadata. No history read loads State or triggers model feedback.

Camera uses memory-only preview_N references independently of saved media_N. IDs remain monotonic across reopening. Saving marks the retained original as saved; window close joins pending saves and clears originals, catalog and exposed images. Minimization and scene suspension keep the domain-owned preview state.

History.clearLogs physically deletes optional logs for one request_N or the shared database. Memory invokes the function and handles its result. Storage retains conversations, messages and business request records. UI refreshes prompt availability.

Task owns the foreground goal State and lifecycle. Its current State, begin and finish operations use the same task record as recovery, history association and task progress presentation. UI renders task progress; it does not own the task. The root `send` Action delivers peer text through a dedicated injected port and preserves reply correlation; the receiving Agent owns task admission and execution. History reads role-owned messages and shared log details. Prompt images decode only logged request bytes; no history-to-camera-cache or history-to-album fallback port is assembled.

The history UI facade receives read, pagination, summary, deletion and log-cleanup ports. Archived replies are displayed from recorded evidence.

The Speech App retires failed native capture locally and bounds recovery. Explicit user stop and lifecycle shutdown cancel the session. Failures and cleanup evidence use existing result and container interfaces. A business Action failure leaves listening active.

ActionsBusinessBindings supplies committed configuration for each Decision classification, including the local mode and optional cloud factory. The factory uses the snapshot's provider ID, model and shared credentials. UI receives read-only classification path and queue counts. Agents owns classification and cancellation policy.

Assistant publishes transient Decision feedback through the UI activity Tools. Actions executes activity publication and completion.

WebExecutionService retains the current viewport screenshot. WebActionApp exposes the retained image through its Web.screenshot State reader. ActionTreePrompt carries the description and original bytes separately from Markdown. Native inspection retains metadata only; the image stays outside MediaStore. [Web](Tree/Web/README.md)

Provider settings validate new local selections by artifact identity and store Writer's local mode separately from Decision's exclusive selection. Composition exposes the selected Decision factory. A local failure is returned to the caller. [Provider](Tree/Settings/README.md)

Speech detection preferences are persisted by the native settings resource service and exposed through an injected read-only composition port; Actions does not implement VAD segmentation. See [ModelResources](Tree/Settings/README.md).

Model resource preferences include independent speech denoising enablement. Actions owns installed-resource validation, persistence and settings transactions, and exposes a read-only preference to Agents through App. PCM remains inside SpeechPerception and ModelKit.

Speech registers audioID with the host through ActionsBusinessBindings before scheduling PCM and reports native playback status and monotonic timestamps. Actions joins native completion into cleanup. Agents applies actual playback intervals to speech onset criteria and uses round and interruption settlements to retire old executions.

The execution Shell exposes separate start and terminal facts for feedback-enabled calls. The terminal retains the result, effect and failure evidence. Session cancellation closes matching admissions, joins all selected work and reports whether native cleanup was confirmed. Agents owns model-round and interruption-scope feedback. Actions joins an opaque batch for its exact execution owner. See [execution feedback](Support/Shell/README.md#results-and-feedback).

Agent–Action feedback retains [ActionInvocationSnapshot](Support/Contracts/README.md): Agents captures the function/arguments before dispatch, Storage archives large snapshots, and the terminal result carries the value through success/failure. Actions continues to own business execution and real completion. Camera and NexArm external facts use producer-owned media/state listeners injected through existing ports.

Markdown reflection uses the prompt mount directly. Call load or unload, then treeMarkdown. Visible Nodes use recursive Markdown headings. An unexpanded Node shows its documentation and expansion status. Action attributes use one shared XML signature with optional markers, accepted values and documented constraints. Sampled States retain documented field meanings and hints for missing keys. Empty return values and controls are omitted. ActionTreePrompt.Options independently selects descriptions, invocation syntax, parameter details, returns, controls, State schemas, access labels, fields, values and instructions. Use sampled(view:options:) to include current State values and preserve typed attachments.

Binding indexing and execution descriptor projection belong to Support/Call/ActionBinding.swift. The root delegates those pure algorithms while retaining capacity limits and ownership of prepared credentials and running tasks. The initial cleanup list is an internal composition hook; public callers use the guarded lifecycle registration methods.

## Root-relative instance registration

Every shipped App has a public AppActionApp root Node. Loading a Node exposes every bound annotated Action and State. A native caller can execute the same installed function without loading it. Editor.Files and Settings.Bluetooth are the two-level authoring and regression examples. Editor keeps workspace operations at the root and file operations in Files; Settings groups peripheral control in Bluetooth, model inventory and native resource operations in Models, and confirmed cloud configuration and native transactions in Provider. Speech.Playback owns audio playback and gain, and Speech.Detection owns diagnostic observations. The remaining Apps use direct App.member addresses, and their annotated methods delegate to ordinary internal command/observation services. These services keep business lifetime and effects without publishing extra Nodes or declaration catalogs. Swift files normally live at the App root; file editing and Bluetooth implementation live in their respective child directories; resources and workflow guides are Node-owned. Native attachment handlers remain excluded from model inventory. State readers have no Agent-specific aliases or conversation-reset callbacks, and actual cleanup remains with business/native owners.

Each Node's Resources contains its bilingual string catalog and optional Instructions.en.md/Instructions.zh-Hans.md. Child Nodes select separate tables through @Node.doc. Workflow guides teach XML sequencing and State/receipt-dependent decisions; simple observation Nodes may omit them. Reflection selects the requested language with English fallback and omits missing/blank Instructions. See [resource layout](Tree/README.md#node-owned-resources) and [authoring rules](AGENTS.md#writing-workflow-instructions).

## Shared app-owned media State

Multimodal State belongs to its app and is shared by all consumers that load its node. Bound State reads take no scope, session or Agent identity. The mount assembles current text and all available raw attachments without requiring a context binding or per-State grant. Model-request filtering belongs to the consumer. CameraPreviewStore owns original and prepared preview bytes in Actions memory, not StorageCache. Capture publishes images to shared preview State; closing Camera joins pending save work and clears the entire preview catalog and attachment array. Explicit save alone persists photos through the injected media repository. Existing resource leases, hardware execution ownership, generation checks and native rendering validity remain execution/lifecycle mechanisms rather than media ownership.


## Business presentation ownership

UI exposes window operations and capture at its root. UI.Toast, UI.Island and UI.Navigation load their own actions and observations on demand. Expression is an independent root with direct Actions; Avatar owns caption, gaze, voice indicators and feedback. Settings owns provider and model workflows. History supplies record data to its caller. Settings.Bluetooth owns the Home connection indicator, and Camera owns pose output. Native page navigation, forms and rendering belong to UI. RuntimePresentation lives in Composition and coordinates weak attachment lifetime and forwarding to these app-owned presenters. It contains no expression-wait, Bluetooth revision or pose-validation business logic.

Device exposes clock, locale, power, network, permission, audio and accessibility facts as direct State members using PlatformKit.NativeDeviceCapabilities. Composition injects the existing typed native operations and selected application language. System locale and application language remain separate. Unknown facts remain unknown. Prompt sampling renders a reader failure at its State path and continues with the other States. Device's State-only branches use the same load/unload and final context protocol as other apps. Expression and Device declare no startup paths, required modules or residency policy; Agents selects initial loading in its own configuration.
