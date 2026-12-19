# FunctionContracts — Neutral execution and host interfaces

FunctionContracts defines what crosses the execution boundary, including function declarations, validated requests, resource permits and completion records. Callers can use these types independently of the Shell implementation.

## Dependency and consumers

This target imports Foundation and Synchronization only, with no project-target dependency. Actions, Agents/AgentCore and App consume its values without importing one another's implementation. Values describe facts and capability ports; they do not perform role authorization, device orchestration or lifecycle lookup.

The target also compiles public domain contracts from their owning Tree directories. Their source files and business rules are documented with the respective Nodes.

## Contract groups

[ActionExecutionFailure](ActionExecutionFailure.swift) defines validation errors, producer failure codes and the original errors from native cleanup. [ActionReport](ActionReport.swift) pairs per-leaf outcomes with the single-assignment report store. [ResourceDefinition](ResourceDefinition.swift) groups the Action resource key and resource configuration. Live permits belong to [ResourceLease](ResourceLease.swift).

[ActionExecutionState](ActionExecutionState.swift) carries execution records, snapshots and passive runtime facts. [ActionStateSnapshot](ActionStateSnapshot.swift) holds the optional context value and media that State readers return for projection.

[ChannelPrompt](ChannelBindings.swift) checks the original handle, credential and configuration before accepting a candidate selection. [Provider conversion](../Injection/Dependencies.swift) binds workspace and sender services. ChannelLease retains the credential separately, owns Channel State observations and releases services at retirement. Prepared Actions carry required slot identifiers. Round attaches the lease once. The System context handler resolves the owner directly and reports rejected changes as handlerFailed. Only business operations check service slots. A Round validates its Channel and installation lifetime at admission.

Each registered type owns one StateDomain. It includes the hidden System.prompt field. Revoking the instance grant preserves the domain until shutdown. Prompt handles use the same credential for selection and private sampling.

The [System root](../../CapabilityTree.swift) owns navigation. [PromptTree](../../PromptTree.swift) exposes selection, projected documentation and snapshots. Native clients read and observe GlobalState through the typed System key. Root calls support set and unset. System load and unload require an owner credential. Round admission and direct dispatch use the same System handler.

[NodeClient](NodeClient.swift) binds a generated namespace to a direct invocation closure, an installed State lookup and an Event source. A runtime client binds exactly one ActionIdentifier. Its package call overload accepts a FunctionRequest, checks the bound member and returns the full ActionCompletion for receipt projection. Typed calls decode the declared result. Both use the same invocation closure contract. Command-only voice and provider bindings reject reads and subscriptions. A typed read preserves nil and returns the provider value under MainActor isolation. Observation attaches before the first read and coalesces later invalidations. Cancelling or releasing the stream detaches its source. A scoped event iterator checks validity again before returning buffered values.

The container creates [OwnerRegistry](ManagedState.swift) independently of scheduling. A domain is keyed by ObjectIdentifier of the dynamic Swift metatype. The credential carries a diagnostic type name, the domain, a weak reference to the live object and the installation identity. A second live claimant is rejected. Registering the same object returns the same grant. A new claimant after revocation or release gets a fresh grant. The installation retains up to 64 domains and rejects overflow. [ActionShell](ActionShell.swift) registers a RootChannel per execution owner. A supplied credential must belong to this registry. Registration drains abandoned leases. Session retirement leaves the grant intact. The Shell releases its installation on shutdown. Each [Round](Round.swift) opens one scheduled Action batch. The Round identifies its lease with rootChannelID. Admission stamps the original round ID on the FunctionInvocation independently of the input ID and batch ID. Preparing a ticket preserves that invocation, the Channel lease and the result collector. A paired close reuses the opening admission. Round.push accepts generated NodeRequest values, manifest-resolved Actions and authenticated host scheduling envelopes. Round.end() fences new submissions and waits for pending admission decisions in its settlement task. RoundSettlement.results() joins that task and returns a [RoundResult](RoundResult.swift) with the originating handle, status, cleanup confirmation and one ExecutionResult per admitted logical Action. wait() discards that value. Both operations replay the same outcome. A delivery, integrity or cleanup failure throws. Handler failures remain individual execution facts. Direct Tools return independently and never enter the round collector.

[ScheduledAction](ScheduledAction.swift) owns the envelope, retry ticket and scheduling errors. [Contract limits](Config.swift) bound an installation to 64 root Channels. A Channel accepts up to 128 active rounds and remembers the last 128 retired IDs. A round ID must contain 1 to 256 UTF-8 bytes. Each round admits up to 128 simultaneous submissions including the active one. The logical call limit is separate.

Each read of Round.events subscribes to a bounded replay of started and finished events in scheduler order, followed by settled or a thrown error. A round permits eight concurrent subscribers. The event limit is twice the 256 logical calls plus one terminal. Reading after settlement replays without executing. Cancelling observation leaves execution intact. Explicit round cancellation joins cleanup and publishes a cancelled settlement when cleanup and delivery succeed. An earlier execution failure retains precedence. If endpoint interruption has already cancelled a sealed settlement, the original waiter still receives CancellationError. Round.cancel joins the stop and delivery independently. It accepts that replayed cancellation only with a terminal for every admitted call. Missing terminals, delivery errors and native cleanup failures remain observable.

```swift
let channel = try await shell.register(credential: credential)
let round = try await channel.start(roundID: id)
let execution = try await round.push(request)
let settlement = try await round.end()
let report = try await settlement.results()
let value = try await execution.wait()
```

NodeExecution.wait replays the original typed result or failure. The native slot permits 64 simultaneous waiters and rejects overflow. Cancelling a waiter leaves the execution running. Pause, resume and cancel use the execution ID and a monotonically increasing command sequence shared by copies of the handle.

[ActionStateSchema](ActionStateSchema.swift) describes read-only values, arrays, optional values, nested fields, units, ranges and media. ReadOnlyAppState pairs a declaration with a typed owner and shared reader. Its projecting adapter maps caller snapshots to the owning instance without duplicating schemas or documentation. BoundAppState captures that owner for host mounting. A CapabilityModule can expose these readers together with its functions. CapabilityCatalog checks state paths, capacity and uniqueness during assembly. MultimodalContextSnapshot carries facts, images and optional audio attachments. During prompt sampling, a throwing reader contributes the same bounded error description used in Action reports, encoded as a string in its Value with empty media. Sibling reads continue. Cancelling the request stops sampling.

| Contracts | Responsibility |
| --- | --- |
| PoseObservation / PersonPoseInput | Upright pixel coordinates and COCO-17 joint confidence per person, capture generation, sequence and monotonic capture time for NexArm. |
| ActionIdentifier / FunctionRequest / ActionArguments | Canonical dotted address and owning node path (empty for root members), string arguments and pure decoding/constraints. |
| ActionDeclaration / ActionParameter / ActionFunction | One canonical metadata source, invocation route, implementation, pure input validator, dynamic resources and budget. |
| FunctionInput / FunctionInvocation / ActionExecutionContext | Request and execution identity, result reporting, optional round correlation and attachment. The host supplies reply presentation keys, an optional workspace editor grant and optional business correlation. |
| ActionExecutionDescriptor / ActionCatalogSnapshot | Immutable descriptions, call protocols and execution/return policies; no handler or mutation API. |
| PreparedAction / ActionsExecutionPort | Effect-free prepare, one-use revision-bound credential, resources/budget, execute and discard. Root instances retain actual invocations privately. |
| ActionExecutionEngine / ActionExecutionFeedback | Direct call, execution control and result callbacks. |
| ActionAdmissionTicket | Copies of one in-process request share a revocable admission ticket. After admission the ticket identifies the Shell scope lifetime for retries. |
| ActionScheduling / DirectNodeExecuting | ActionExecutionEngine combines the scheduler and direct execution interfaces for composition. Rounds depend on scheduling and direct Tool execution uses only DirectNodeExecuting. |
| ExecutionBoundary / ExecutionSettlement | Start or seal one scheduled Action batch for the authenticated owner. A sealed batch returns a replayable settlement handle. |
| ActionControl / ActionPauseControl / ActionControlReceipt / ActionExecutionStateChange | Discoverable instance lifecycle commands, optional pause/resume hooks, and independently correlated feedback. The scheduler owns single-instance cancel. Domain settings use ordinary Action calls. Execution identity, control identity, command order and state version remain separate. |
| ActionExecutionRecord / ActionExecutionSnapshot | Read-only scheduling observation with canonical path, bounded parameter previews and actual completion evidence. The argument preview formatter is also used for Agent-owned execution logs. |
| ActionCompletion / ActionReport / ActionFailure | Real completion/value/activity/report, per-leaf partial effects and independent failure. |
| ExecutionOwner / ResourceDefinition / ResourceLease / ResourceExecutionPermit | Opaque endpoint owner, configured resource mechanisms and live revocable authority. No Agent identity or role lookup. |
| ActionRequestSlot | Per-request typed attachment/result, session/input admission, single completion/take and explicit close; not a global table or role authorization gate. |
| [ActionAssemblyRequest and ActionUIFacades](ActionAssemblyPorts.swift) / ActionMaintenancePorts | App-supplied installation services, controller policy and UI ports. No caller session is required for installation. |
| Provider, camera, voice, detection ports | Narrow host collaboration; execution services cannot retain/search upstream containers. |
| [ActionStateSnapshot](ActionStateSnapshot.swift) | State reader output: JSON facts with typed image and audio samples. |
| [AgentTaskTypes](../../Tree/AgentTask/AgentTaskTypes.swift), [speaking policy](../../Tree/Speech/SpeechTypes.swift), [PeerMessageSending](../../Tree/PeerMessageSending.swift) | Task records and private State publication, speech policy and peer delivery. |
| ContainerContextValue / native fact values | Bounded encoded read-only observations supplied by their actual owners. |

Action/Tool requests and response encoding are protocol-neutral values. The Camera, Speech and UI contract sources declare their public namespaces alongside their domain values. ToolResponse.swift owns response values and completion/report encoding. Direct resource contention returns the resourceBusy execution code. ActionReport.swift owns the shared exception-to-report normalization. ActionExecutionContext.swift owns opaque execution and conversation-turn correlation. Native business service implementations remain in Actions.

## Multimodal State interface

Actions owns its capability tree and self-explanatory Markdown. Agent consumes the complete context and independently assembles the provider request. Actions exposes the structured view as well, but consumers do not need to reconstruct the Markdown hierarchy.

The consumer entry is `ActionCapabilityDirectory.snapshot(_:)` for an explicit selection. Its `prompt` is an immutable [ActionTreePrompt](CapabilityTree/ActionTreePrompt.swift) with three outputs:

- `markdown` is the complete tree text, including Actions, parameters, States, values, Instructions and unexpanded child descriptions.
- `media` is a flat ordered list of ActionTreeMedia. Each item contains an opaque reference, ready-to-use descriptive text and typed image/audio content holding the original bytes. It contains no State reader, Action declaration, schema or tree traversal requirement.
- `manifest` lists the presented declarations with their byte costs and verifies XML calls against the model-visible Action index.

[ManagedState](ManagedState.swift) stores one shared domain per installation and one private domain per registered type. Immutable StateField declarations provide initial values. Each field has a typed value and an observation source. Owner fields are created on first access unless an installation startup hook seeds the domain first. AgentTask restores the Assistant list without issuing a credential. Computed State remains shared. Unscoped reads of AgentTask.list fail. The shared Speech.speaking cell also holds the installation’s [SpeechGate](../../Tree/Speech/SpeechTypes.swift) for playback and host effects. The registered Channel resolves read, observe and prompt reflection against the same domain. All managed reads use the in-memory value. The AgentTask Node owns persistence and recovery. ActionExecutionContext carries the delegation ID for live Writer authorization.

The generated handler receives ActionStateContext for this invocation only. Updates must address a managed field of the executing Node. Synchronous changes validate a candidate before publishing on the main actor. A pending asynchronous commit rejects competing updates to that field. Successful changes invalidate its observers once. On failure the candidate stays unpublished. Retained contexts fail after handler return. Closing a Channel cancels its observers. Revocation invalidates the grant and preserves private values. Shutdown discards both kinds of managed storage.

```swift
let tree = try await directory.snapshot(selection, language: "zh-Hans").prompt
// Consumer appends tree.markdown and routes tree.media by image/audio content.
```

The context is assembled from one sampled projected view. Reading its text and media does not sample again. References use owner path, modality and array position to avoid collisions when separate producers reuse a media ID. Markdown and media descriptions carry the same reference; consumers treat it as opaque. These are sequential per-State observations, not a cross-service atomic transaction. States outside the next selection contribute neither values nor media.

Granular APIs remain available: tree views, actions, states, samples, schemas and individual readers. They support inspection and specialized callers. Callers assembling structured input can read the projected view, sampled values and manifest from the same snapshot. ActionDeclaration.toolContext supplies the provider-independent argument schema. Low-level ActionTreePrompt.sampled still supports callers explicitly managing sampling and inspection.

There is no serialized State envelope or media encoding layer. JSON/Base64 export and provider-specific content parts belong to Agent/provider adapters. Markdown contains text and media IDs, not bytes. The consumer pairs the State path and descriptions with its raw attachments; no Markdown parsing is needed to recover media. Text-only States do not produce multimodal entries.

The app/service owns current media and facts. State properties use ActionStateProjection to convert Encodable values to textual facts or preserve MultimodalContextSnapshot unchanged. An asynchronous instance State method may return the stored snapshot without arguments; inject the proper service context into the Node. Reading State does not initiate hardware or capture. A capture Action updates the app's stored snapshot.

@State supports an instance property or a no-argument instance method returning MultimodalContextSnapshot. Static readers, per-reader scope parameters, media ownership tokens and conversation-reset adapters are removed. Media arrays expose all currently held attachments; model limits and request filtering belong to the consumer. Single images use an array with one element and an empty array means no current image.

Prompt sampling reads each visible State once. If a reader throws, its error description becomes a string value at that State path and sampling continues with its siblings. Cancelling the sampling task or exceeding the Markdown byte budget fails the request. Metadata-only rendering skips these reads. Callers that need images or audio retain the sampled context for the request. Each media identity includes the State path, modality and current observation. Keep the raw attachments out of automatic logs.

## Capability directory

[CapabilityTree](CapabilityTree/README.md) owns the installed tree, stateless directory queries and projection, prompt rendering, the call manifest and frozen snapshots. The installed directory keeps no caller state. The type entry in OwnerRegistry retains a [PromptSelection](CapabilityTree/PromptSelection/README.md) that handles explicit commands, model references and replacement.

## Validation and bounds

Typed @Action string choices become ActionParameter.values. ActionArguments.validateChoices checks supplied strings against the same list before handler invocation. Omission of an optional argument leaves the business default to the handler. An empty list imposes no restriction.

[Config.swift](Config.swift) defines the shared limits. ActionInvocationSnapshot checks its own argument count and the encoded JSON dictionary plus the function path. The inline snapshot threshold controls archival, independently of function argument validation.

Address segments are ASCII identifiers, at most 64 UTF-8 bytes; first character is a letter/underscore, later characters may include digits, underscore and hyphen. Resource names may include dots. Construction alone does not mean validation has occurred.

Declarations require a valid address, nonempty description up to 2,048 bytes, at most 32 distinct parameters and bounded descriptions/constraints. Enum lists have at most 32 unique entries. Native schemas expose strings plus the declared integer, number or boolean representation. Required parameters and enumerated values apply to both representations. Function display name is nonempty up to 256 bytes, completion description up to 512 bytes, resource sets at most eight and timeout in (0, 86,400] seconds. CapabilityCatalog accepts at most 32 modules and 256 canonical functions and rejects duplicates.

validateInput checks path, at most 32 arguments, keys up to 64 bytes, without a generic argument-value byte ceiling. The combined parameter declaration supplies reflection metadata. Each lifecycle method enforces required inputs, enumerations and types for the parameters it consumes, before effects. Extra parameters may be ignored. Explicit low-level input validators remain supported, but macros do not generate them.

Budget resolution validates the definition and uses dynamicTimeout before static/default timeout. The default is 30 seconds; expected duration is nonnegative and timeout positive, at least expected and at most 86,400 seconds. Serial budgets sum; parallel budgets take maxima; empty composition uses zero expected and a 100-ms timeout. Budget values do not themselves stop work.

## Completion, failure and ownership

The execution context carries source, caller metadata, input ID and sequence. Session metadata defaults to an empty string for native calls. Voice, native request handlers and diagnostics still consume it. The Shell, direct dispatcher, result ledger and resources use execution handles. FunctionInput.requireActiveCall checks cancellation, invocation lifetime, available lease and credential, execution ID and path. It admits shared calls without a private grant. For composed effects, validation follows the parent context without copying State privileges into the child. An expired context cannot be reused by copying its interaction ID. The envelope forwards presentation metadata. ScheduledAction reads its owner from the function invocation. The caller supplies the execution owner.

ScheduledAction carries a scheduling scope and optional start/end boundary. Its owning node path identifies the channel. Root members use a fixed host root or an owner root acquired through ActionScheduling.acquireRootChannel(for:). ScheduledAction.usingRootChannel attaches its generation. The declaration supplies the accepted tag forms. Start and end execute under one logical invocation with distinct one-use credentials. Lexical ancestor IDs identify which instance may temporarily override its parent. A direct Tool enters as a FunctionInvocation with its original ID, FunctionRequest and optional native attachment. Both paths preserve owner identity for terminal delivery.

`ExecutionScope` identifies an implicit group or an explicitly opened batch. Each accepts up to 256 logical Actions. Batch settlement joins result delivery for the exact execution handle and batch ID. Each construction of [ExecutionOwner](ExecutionOwner.swift) creates a fresh operation. Reuse the returned value across scheduled calls, direct Tools and resource controls. It carries no private State authority. A local host uses its own source identity. Call IDs correlate requests and execution IDs identify individual invocations.

Scheduled calls return admission and deliver ExecutionResult through the bound callbacks. Tools return their completion or throw directly. ResourceError preserves its native case. Reports use resourceBusy for contention, permissionDenied for an unauthorized owner and resourceUnavailable for other resource failures. Scheduled resource failures retain the resourceUnavailable terminal category.

ActionReport holds at most 256 entries. Paths are nonempty up to 128 bytes; details hold at most 16 pairs, keys up to 64 bytes and values up to 512 bytes. Entry states are succeeded, failed, cancelled and notStarted. Independent execution failure is retained alongside prior child results. Producer failure codes are nonempty up to 64 bytes and some value initializers enforce preconditions; callers must provide valid identifiers.

A dependencyFailed leaf is notStarted because an earlier prerequisite failed; the earlier failure retains its original code and details. Successful stored child evidence does not replace a finite value receipt; failed/cancelled evidence takes precedence.

Failure classification prefers actual producer/report failure over pure cancellation. Real failures with successes are partialFailure; real failure without success is failed; cancellation-only is cancelled. ExecutionFailurePreserving prevents resource/scheduling cancellation checks from replacing a real failed report. NativeCleanupFailure retains original errors. Both scoped closeResources methods throw after joining their selected cleanup. Action batch settlement joins both scheduled work and terminal delivery, including when end fails or the caller requests silent feedback. Execution reports preserve unconfirmed cleanup, and owner-scoped cancel returns whether its selected work finished native cleanup.

ActionRequestSlot admits only matching request/session once. Completion is rejected before admission, after closure or after a prior result. take consumes the result/failure and closes; close releases retained content.

Prepared credentials are opaque to callers even though they travel as value types: only the owning root can resolve the retained UUID/catalog revision, and execution consumes it once. Cancellation/rejection/stop discards retained data. Actions uses resource descriptors for arbitration and rechecks live permits and business conditions. Result retries never reuse execution credentials.

[Support algorithms](../README.md) · [Actions root](../../README.md) · [overall chain](../../../README.md)

Connection and recovery fact enums expose stable raw values and finite cases for State metadata. Connection facts describe link workflow, independently from physical motion outcomes.

VoicePerceptionHandling exposes capture lifetime and playback admission. Speech owns the committed listening snapshot. VoiceOutputHandling checks readiness and applies that snapshot to native resources. The semantic input subscription forwards committed changes to peers. See [Speech listening control](../../Tree/Speech/README.md#listening-control).

WindowCapabilities defines neutral WindowOperation and WindowControlCapability. CameraCommandReceipt includes optional windowID; CameraControlCapability exposes an asynchronous identity read with nil default for hosts without window presentation. Native lifecycle ownership stays in Actions, not these value contracts.

CameraControlCapability distinguishes photo setEnabled/flip from setPerceptionEnabled/flipPerception; each Action binds a fixed branch without accepting a caller-provided authority field. lensNotOwned reports a denied switch. CameraCommandReceipt still describes the requested completed branch operation; actual native facts belong to PlatformKit.

## Capture configuration and movie receipts

CameraVideoReceipt validates canonical recording_N references for the Camera Actions and VisionPerception.

[CameraCaptureLimits](../../Tree/Camera/CameraCapabilities.swift) defines the shared business ranges for countdown, recording duration and zoom. Camera Actions use them in declarations and runtime checks. CameraCaptureSettings validates the complete settings value and defaults the recording duration to 600 seconds. The default and the allowed duration range are defined independently. CameraCaptureSettings.Update carries only provided fields. CameraControlCapability includes partial configuration, takePhoto(delaySeconds:invocation:) with an optional per-shot 0…30-second override (nil preserves the configured countdown), and typed recording start/stop/save/ignore. Photo capture does not open the window or persist the override; setEnabled owns opening independently. Start accepts an optional validated duration override; its domain owner prepares video mode and otherwise preserves current capture preferences. CameraVideoReceipt separates recording, ready, saved and ignored, carrying recordingID, optional mediaID/duration/stopReason/fileName (a display basename, never a file URL). These values contain no native device or UI implementation. Defaults on capability test adapters reject unavailable operations rather than fabricating a recording.


ArtifactStreaming continues an admitted edit for a matching streamID and editorID. Append applies backpressure, complete finishes one write, and settle waits until the editor has no edit in progress. Revoke closes ordinary admission and requests cancellation without waiting for cleanup. An abort already in progress retains its own lifetime, saves the interrupted draft and closes the stream. Concurrent release calls share a cleanup barrier that joins outstanding operations before releasing editor resources and preserves failure. Resumption requires fresh Tool admission and a new stream identity. The port is independent of model and role implementations. [Artifact service capacity and shutdown](../../Tree/Editor/README.md#editing-lifecycle)

[WorkspaceAccess](../../Tree/Workspace/WorkspaceAccess.swift) defines invocation-scoped workspace ports. FunctionInvocation distinguishes explicit direct bindings from the scheduled lease. Authenticated direct calls carry a credential independently of injected services.

ArtifactEditPreparation is the Codable edit admission receipt. It contains the stream identity, path, original instruction, selected and adjacent text or project file list, and correlated fragments with versions and ranges. Writer presents these facts in its own request format.

ProviderSettings.writerThinking is a private Boolean with a default of false. Staging and presentation ports carry the value independently of model enumeration and credential serialization. SettingsAssembly resolves the production Writer model from the confirmed settings.

VoicePresentationHandling receives transcript and reply presentation separately. setTranscript and finishTranscript update the transcript slot. beginReplyTurn opens the reply slot using trusted call context.

ToolResponse preserves complete value results without a generic payload-length rejection. Caller identity, round correlation, return policy and completion/report validity are checked independently.

WindowControlCapability takes a readable window_N string. The owning UI WindowState maps it to native identity inside the Window execution service; generic contracts do not allocate or interpret UI identities.

MultimodalContextSnapshot carries facts, revision and immutable ContextImage attachments separately from ordinary Codable inspection. Images carry identity/source/MIME/dimensions/bytes. PreviewImageID is temporary; photo receipts use previewID, with a distinct mediaID only after persistent save. CameraControlCapability returns preview metadata on single or batch load and completes unload with Void. Batch save reports committed photos and per-photo failures. The current selection is available in State.

PreviewImageID validates canonical positive numeric preview_N values for live calls and State. History decodes images exclusively from model request logs and does not resolve preview identifiers through live caches.

Multimodal State contains no ownership bindings. Images and audio are app-owned raw data, shared by all consumers of a loaded node. Native leases and execution fencing do not restrict State reads.

CameraPhotoCommandReceipt represents a saved preview and optional feedback issues. CameraControlCapability exposes explicit photo saving and shared photo and video snapshots. Camera owns cache expiry.

ArtifactFilePath validates paths for both Writer creation and Editor file operations. It accepts relative source and configuration paths and conventional names such as Makefile. HTML, Markdown and plain text can also be rendered as entries.

ProviderSettings carries decisionUsesLocal, decisionProviderID and decisionModel together through the private settings port. The cloud Decision binding uses the stable Provider identity and credentials. A nil ID and empty model represent an unconfigured cloud binding. On restoration the Provider settings service resolves the legacy nil mode.

Actions.Web supplies the current screenshot through MultimodalContextSnapshot. CameraControlCapability owns camera operations. Historical media lookup remains outside both interfaces.

ProviderSettings.writerUsesLocal distinguishes a local Writer selection from an unconfigured route. Decision’s local mode and model ID are mutually exclusive with its cloud Provider and model. The fields describe private settings. The owning services and Agents validate the selection and apply runtime policy.

ActionInvocationSnapshot in FunctionRequest.swift captures the canonical function and original arguments before effects. It validates at most 128 arguments and 4 MiB encoded input. Snapshots above 128 KiB are archived through an injected Storage port before dispatch; encoding stores the immutable reference while live execution retains raw arguments. Archived replay verifies function and encoded byte count. No attachment bytes, credentials objects or service handles are added. Legacy missing snapshots remain nil.

ActionTagPhases is the internal start/end adapter. ActionTagRuntime exposes matching execution identity and ancestors; business values belong to private Node class storage. ActionFunction.supportingCallbacks registers pause/resume with the existing execution controller and restores the invocation context when those callbacks run.

Markdown reflection renders an explicit selection through the directory. Composition binds the packaged Action translations once to the tree. Both tree accessors select the requested language and fall back to English. By default the full text is returned. An explicit maximumBytes counts UTF-8 bytes including formatting and raises promptCapacity on overflow. Visible Nodes use recursive Markdown headings. An unexpanded Node shows its documentation and expansion status followed by `Actions: N, States: M.` for the available authorized subtree. Options.subtreeCounts controls this suffix independently of descriptions and invocation details. Zero counts remain explicit for State-only Nodes. Action attributes use one shared XML signature with optional markers, accepted values and documented constraints. Sampled States retain documented field meanings and hints for missing keys. Empty return values and controls are omitted. ActionTreePrompt.Options independently selects descriptions, invocation syntax, parameter details, returns, controls, State schemas, access labels, fields, values and instructions. Use sampled(view:options:) to include current State values and preserve typed attachments.

Use synchronous `directory.markdown(_:)` for directory metadata and await `directory.snapshot(_:)` for complete current text, media and manifest. Call sampled(view:) for granular inspection. State field names and explanations have independent stateFields and stateFieldDescriptions options. Fields and Parameters use nested Markdown lists.

State declarations and bound readers use canonical paths. Agent-specific contextAlias and resetSession hooks are removed from this contract; the owning app manages its observation lifetime. Business session identities and resource fencing remain explicit in the owning service and are distinct from State reflection.

## Observing installed State

Package-level ActionsContainer.observeState(paths:) returns a cancellable observation alongside the directory's readState(path:) reader. Computed observations use an ActionStateChanges source attached with observing(_:). Managed fields allocate their own source per domain. Task settlement removes the matching record and publishes the changed list. Observers receive a sequence counter and at most one pending wake signal. A consumer subscribes before the initial read and rereads its dependencies when the counter advances. The stream carries no State value or media.

The container observes shared values. RootChannel.observe and RootChannel.observeState also resolve private fields against the lease credential. The registry resolves requested paths through the installed directory’s State index, independently of prompt selection. It validates every source before attaching and deduplicates shared sources by identity. Unknown paths, paths without a source and capacity failures are distinct errors. The registry allows up to 64 active observations and 64 paths per observation. The returned handle detaches on cancellation and the container detaches all handles on stop. Readers own the State, and the notification registry holds only observation bindings.

## Node events

[NodeEvent.swift](NodeEvent.swift) defines Event, NodeEventKey, BoundNodeEvent and EventStream. The source and client share a key parameterized by the node namespace and payload. Public subscriptions use typed keys or grouped selections. Package inspection can also subscribe by address within the installed subtree. Subscribe before starting work. Each listener receives future payloads in publication order within its event. Independent streams can be consumed at different rates. Use payload identities and revisions to correlate them.

~~~swift
let node = try container.root.node(Speech.Recognition.self)
let stream = try node.listen(Speech.Recognition.Events.finalResult)
defer { stream.cancel() }
for try await result in stream {
    consume(result.identity, result.text)
}
~~~

Each instance source admits 64 listeners. Default ordered queues hold 32 values, configurable from 1 through 1,024. Overflow ends only the affected stream with NodeEventError.overflow after its buffered values. The latest policy replaces the one pending value. Synchronous emission never awaits consumers. An explicit cancel detaches immediately and allows buffered values to drain. Cancellation of a waiting consumer also detaches it. Container stop closes all installed sources and rejects new listeners through retained directories.

The grouped `listen` overload accepts typed EventSelection mappings. One subscription installs 1–64 distinct keys into a shared FIFO (default 64, maximum 1,024). Overflow ends that listener with an error. Cancellation releases every registration. Mappers execute on the reader so consumer code cannot hold the event producer lock. [Speech observations](../../Tree/Speech/Detection/SpeechObservations.swift) share this contract target with the detection connection types.

~~~swift
enum RecognitionUpdate: Sendable {
    case preview(RecognitionText)
    case final(RecognitionText)
    case failed(RecognitionFailure)
}
let events = try node.listen([
    EventSelection(Speech.Recognition.Events.partial, RecognitionUpdate.preview),
    EventSelection(Speech.Recognition.Events.finalResult, RecognitionUpdate.final),
    EventSelection(Speech.Recognition.Events.failed, RecognitionUpdate.failed)
])
defer { events.cancel() }
for try await update in events { consume(update) }
~~~

## Canonical reflection and authoring

FunctionRequest carries scalarArguments. Only package adapters and fixtures can construct a request from a string dictionary. ActionArguments reads matching native scalars directly and parses string values against the Swift signature. Integer inputs can widen exactly to Double. Invocation snapshots retain scalar types across archival. The parameters property provides a text projection for dictionary-based handlers. Missing required keys and malformed supplied values produce invalidArguments with a bounded report description identifying the parameter. Optional absence yields nil.

Nodes supply member addresses; prompt invocation examples use those canonical paths directly. App Instructions teach combinations, while ActionDeclaration contains atomic metadata. Every Action supports an ordinary call; start/end additionally advertise paired calls. The macro derives this from callback registration. There is no paired-only declaration, prompt alias map, ActionDeclaration JSON/alias exporter or provider-tool schema builder. Consumers inspect the retained declarations, parameter metadata and State schemas directly, or consume the complete ActionTreePrompt. Provider message construction belongs to the caller.

### Root global-variable projection

The installed System Node binds GlobalState as an ordinary observable map. Each view counts that reader once. The common State renderer displays its name and schema. Sampling reads the committed dictionary once for that snapshot.
