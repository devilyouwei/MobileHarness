# FunctionContracts — Neutral execution and host interfaces

FunctionContracts defines what crosses the execution boundary, including function declarations, validated requests, resource permits and completion records. Callers can use these types independently of the Shell implementation.

## Dependency and consumers

This target imports Foundation and Synchronization only, with no project-target dependency. Actions, Agents/AgentCore and App consume its values without importing one another's implementation. Values describe facts and capability ports; they do not perform role authorization, device orchestration or lifecycle lookup.

## Contract groups

[ActionStateSchema](ActionStateSchema.swift) describes read-only values, arrays, optional values, nested fields, units, ranges and media. ReadOnlyAppState pairs a declaration with a typed owner and shared reader. Its projecting adapter maps caller snapshots to the owning instance without duplicating schemas or documentation. BoundAppState captures that owner for host mounting. A CapabilityModule can expose these readers together with its functions. CapabilityCatalog checks state paths, capacity and uniqueness during assembly. MultimodalContextSnapshot carries facts, images and optional audio attachments. During prompt sampling, a throwing reader contributes the same bounded error description used in Action reports, encoded as a string in its Value with empty media. Sibling reads continue. Cancelling the request stops sampling.

| Contracts | Responsibility |
| --- | --- |
| PoseObservation / PersonPoseInput | Upright pixel coordinates and COCO-17 joint confidence per person, capture generation, sequence and monotonic capture time for NexArm. |
| ActionIdentifier / FunctionRequest / ActionArguments | Canonical dotted address and owning node path (empty for root members), string arguments and pure decoding/constraints. |
| ActionDeclaration / ActionParameter / ActionFunction | One canonical metadata source, invocation route, implementation, pure input validator, dynamic resources and budget. |
| FunctionInput / FunctionInvocation / ActionExecutionContext | Request and execution identity, result reporting, optional batch and attachment. The host supplies reply presentation keys, an optional workspace editor grant and explicit session-control authority. |
| ActionExecutionDescriptor / ActionCatalogSnapshot | Immutable descriptions, call protocols and execution/return policies; no handler or mutation API. |
| PreparedAction / ActionsExecutionPort | Effect-free prepare, one-use revision-bound credential, resources/budget, execute and discard. Root instances retain actual invocations privately. |
| ActionExecutionEngine / ActionExecutionFeedback | Direct call, execution control and result callbacks. |
| ActionAdmissionTicket | Copies of one in-process request share a revocable admission ticket. After admission the ticket identifies the Shell scope lifetime for retries. |
| ExecutionBoundary / CallLane / ExecutionSettlement | Start or seal one execution batch for the authenticated owner and call lane. A sealed lane returns a replayable settlement handle. |
| ActionControl / ActionPauseControl / ActionControlReceipt / ActionExecutionStateChange | Discoverable instance lifecycle commands, optional pause/resume hooks, and independently correlated feedback. The scheduler owns single-instance cancel. Domain settings use ordinary Action calls. Execution identity, control identity, command order and state version remain separate. |
| ActionExecutionRecord / ActionExecutionSnapshot | Read-only scheduling observation with canonical path, bounded parameter previews and actual completion evidence. The argument preview formatter is also used for Agent-owned execution logs. |
| ActionCompletion / ActionReport / ActionFailure | Real completion/value/activity/report, per-leaf partial effects and independent failure. |
| ExecutionOwner / ResourceDefinition / ResourceLease / ResourceExecutionPermit | Opaque endpoint owner, configured resource mechanisms and live revocable authority. No Agent identity or role lookup. |
| ActionRequestSlot | Per-request typed attachment/result, session/input admission, single completion/take and explicit close; not a global table or role authorization gate. |
| ActionAssemblyRequest / ActionMaintenancePorts / ActionUIFacades | Generic App-bound collaboration and UI-owned interfaces without foundation imports. |
| Provider, camera, voice, detection ports | Narrow host collaboration; execution services cannot retain/search upstream containers. |
| ContainerContextValue / native fact values | Bounded encoded read-only observations supplied by their actual owners. |

Action/Tool requests and response encoding are protocol-neutral values. ActionNamespaces.swift declares the shared Camera/Speech/UI namespace names only; domain files supply callable definitions. ToolResponse.swift owns response values and completion/report encoding. Direct resource contention returns the resourceBusy execution code. ActionReport.swift owns the shared exception-to-report normalization. ActionExecutionContext.swift owns opaque execution and conversation-turn correlation. Native business service implementations remain in Actions.

## Multimodal State interface

Actions owns its capability tree and self-explanatory Markdown. Agent consumes the complete context and independently assembles the provider request. Actions exposes the structured view as well, but consumers do not need to reconstruct the Markdown hierarchy.

The recommended consumer entry is mount.context(), returning an immutable ActionsContext that conforms to two protocols:

- ActionTextContext.toMarkdown() returns the complete established tree text, including Actions, parameters, States, values, Instructions and unexpanded child descriptions.
- ActionMultimodalContext.media returns a flat ordered list. Each item contains an opaque reference, ready-to-use descriptive text and typed image/audio content holding the original bytes. It contains no State reader, Action declaration, schema or tree traversal requirement.

State is app-owned and shared across Agents. A reader takes no scope, session or Agent identifier. mount.context() needs no context binding, and no State grant list is accepted by the mount. Loading a node includes its current States for every consumer; invocation grants remain a separate Action execution concern.

```swift
let context = try await mount.context(language: "zh-Hans")
let text: any ActionTextContext = context
let attachments: any ActionMultimodalContext = context
// Consumer appends text.toMarkdown() and routes attachments.media by image/audio content.
```

The context is assembled from one sampled mounted view. Reading its text and media does not sample again. References use owner path, modality and array position to avoid collisions when separate producers reuse a media ID. Markdown and media descriptions carry the same reference; consumers treat it as opaque. These are sequential per-State observations, not a cross-service atomic transaction. Unloaded States contribute neither values nor media on the next read.

All existing granular APIs remain available: tree views, actions, states, samples, schemas, individual readers and the grouped multimodalStates projection. They support inspection and specialized callers. New Agent prompt assembly uses only the two final context protocols. Low-level ActionCapabilityPrompt.sampled still supports callers explicitly managing sampling and inspection.

There is no serialized State envelope or media encoding layer. JSON/Base64 export and provider-specific content parts belong to Agent/provider adapters. Markdown contains text and media IDs, not bytes. The consumer pairs the State path and descriptions with its raw attachments; no Markdown parsing is needed to recover media. Text-only States do not produce multimodal entries.

The app/service owns current media and facts. State properties use ActionStateProjection to convert Encodable values to textual facts or preserve MultimodalContextSnapshot unchanged. An asynchronous instance State method may return the stored snapshot without arguments; inject the proper service context into the Node. Reading State does not initiate hardware or capture. A capture Action updates the app's stored snapshot.

@State supports an instance property or a no-argument instance method returning MultimodalContextSnapshot. Static readers, per-reader scope parameters, media ownership tokens and conversation-reset adapters are removed. Media arrays expose all currently held attachments; model limits and request filtering belong to the consumer. Single images use an array with one element and an empty array means no current image.

Prompt sampling reads each visible State once. If a reader throws, its error description becomes a string value at that State path and sampling continues with its siblings. Cancelling the sampling task or exceeding the Markdown byte budget fails the request. Metadata-only rendering skips these reads. Callers that need images or audio retain the sampled context for the request. Each media identity includes the State path, modality and current observation. Keep the raw attachments out of automatic logs.

## Capability directory

[ActionCapabilityNode and ActionCapabilityMount](ActionCapabilityTree.swift) store an immutable tree and a separate value-type mount per caller. The shared module builder groups host-bound declarations by app and module, including State-only branches. Most shipped Apps use empty member.module addresses, so this builder creates direct App.member leaves. Artifacts.Files owns file operations. Speech.Playback and Speech.Detection own playback and diagnostic observations. Settings.Bluetooth, Settings.Models and Settings.Provider own peripheral connections, model inventory and confirmed cloud settings. Each business Action or State reader is a terminal node at its canonical path. System commands and the GlobalState dictionary reader live directly at the root. Read a single State with getState(path:) whether its node is loaded or unloaded.

Loading a shipped App exposes its direct Action and State leaves. The general tree also supports arbitrary deeper Nodes when explicitly declared. An exact Action or State path opens its ancestors and required children while using unexpanded ancestors as path context. Unloading releases the exact dynamic selection by default. Passing recursive: true also releases dynamic descendants. Members inherited from another selection stay visible. Required children follow the mounted parent. The root validates host startup paths during configuration. Each mount pins the host selections alongside its own explicit startup paths, their ancestors and initially included content. Restoring a mount retains surviving presentation paths. All lookups resolve complete dot-separated components before changing visibility.

Role mounts can limit dynamic selections. Explicit Node and member loads each consume one selection. Startup paths remain resident and navigation-only ancestors consume no selection. The mount ranks recent admitted Action hits over eight Actions context publications, using recency and path to break ties, and removes idle selections before publishing a new snapshot. Metadata inspection and sampling an already published snapshot do not advance this window. [ActionCapabilitySessions](ActionCapabilitySessions.swift) owns the bounded caller/session registry, configuration validation, directory command receipts and immutable snapshots. Its Configuration accepts startup paths and an optional maximumDynamicLoads value, defaulting to eight and restricted to 1...128. Startup paths identify Nodes or exact members and remain resident for the session. The Shell captures an admission hit before asynchronous scheduling and commits it once after acceptance using the request admission ticket. A hit belongs to its original session generation and selection instance; failed admissions and direct Tools do not count. The service permits 64 sessions and 16 callers per session and rejects overflow. Explicit unload and automatic replacement use the same selection-release operation. When a child is independently loaded, its catalog and expanded prompt survive eviction of its parent. The parent heading, summary and load hint provide navigation to that child.

A mount's `snapshot(language:translations:options:maximumBytes:)` freezes its load selections, presentation and one pass of State samples. Managed callers obtain the same type from `ActionCapabilitySessions.promptSnapshot`, optionally using their prepared publication. The full Markdown is cached. A query returns visible paths in tree order; duplicate or overlapping subtree requests render once. A visible collapsed Node returns its load hint. A hidden or unknown subtree throws unknownNode, an empty subtree list returns empty text, and the empty root path selects System. Removing loads simulates releasing only the named selections, including on an unbounded mount. Known paths with no dynamic selection have no effect, and unknown paths throw. Subtree and removal queries preserve the snapshot's language, options and byte budget.

```swift
let snapshot = try await mount.snapshot()
let full = snapshot.prompt()
let selected = try snapshot.prompt(.subtrees(["Speech", "UI"]))
let remaining = try snapshot.measure(.removingLoads(["UI"])).utf8Bytes
```

`measure` uses the same renderer in counting mode. Counts include UTF-8 text, indentation, separators and textual media references. The caller can pass the returned Markdown to its model tokenizer when an exact token count is needed.

The optional caller configuration `pressureTieBreak` accepts `recency` (default) and `promptBytes`. Both rank by recent reference count first. At capacity, `promptBytes` compares tied victims by the UTF-8 size of the remaining localized Markdown with the incoming selection already present. The regular projection preserves shared ancestors, independently loaded descendants, exact members and required content. The metadata renderer accounts for headings, load hints and instructions. The most recent accepted prompt sample supplies integer lengths for State value and attachment-reference lines; unknown values add zero bytes to the estimate. Measurements belong to the role and session. A superseded publication cannot overwrite current measurements. No State reads or business calls occur during comparison. Equal estimates use last reference generation and then lexical path order. This work scales with the number of tied candidates (bounded by configured capacity) and the visible directory size.

ActionCapabilityNode stores immutable actionCount/stateCount totals including its direct declarations and every descendant; stateCount also includes the root session State when present. The mount carries the same subtree totals as the immutable tree, including for collapsed children. State readers, fields and media are never evaluated for counting. Load/unload changes visibility, not the available subtree inventory.

[ActionCapabilityPrompt](ActionCapabilityPrompt.swift) traverses one mounted view in deterministic depth-first order. Each explicitly expanded node groups its local Actions, States and Instructions with recursive child headings. A direct deep load projects the ancestor path with its summary. Missing or whitespace-only guides produce no Instructions section; unloaded children contribute no workflow text. The action group includes structural return types, optional result prose and supported execution controls. Children use their own localized summaries. Rendering returns the same visible Action identifiers and bound State readers without invoking the readers. The view selects optional workflow text with exact-language selection and English fallback, Action translations and the corresponding State schemas for the request language, with English fallback. The sampled(view:) entry point reads mounted States once for the request, inserts UTF-8 facts and attachment IDs under each State, and retains typed images/audio by path. A bound reader keeps the same owner across languages. The caller can select a UTF-8 output budget; invocation examples always use canonical paths. Overflow throws before returning a partial directory.

The mount view projects the directory directly for Markdown rendering. System exposes its free-form cache as State; the directory hierarchy has no duplicate State reader.

## Validation and bounds

[Config.swift](Config.swift) defines the shared limits. ActionInvocationSnapshot checks its own argument count and the encoded JSON dictionary plus the function path. The inline snapshot threshold controls archival, independently of function argument validation.

Address segments are ASCII identifiers, at most 64 UTF-8 bytes; first character is a letter/underscore, later characters may include digits, underscore and hyphen. Resource names may include dots. Construction alone does not mean validation has occurred.

Declarations require a valid address, nonempty description up to 2,048 bytes, at most 32 distinct parameters and bounded descriptions/constraints. Enum lists have at most 32 unique entries. Native schemas encode transport arguments as strings while retaining required/enumerated constraints; semantic integer/number/boolean parsing remains explicit. Function display name is nonempty up to 256 bytes, completion description up to 512 bytes, resource sets at most eight and timeout in (0, 86,400] seconds. CapabilityCatalog accepts at most 32 modules and 256 canonical functions and rejects duplicates.

validateInput checks path, at most 32 arguments, keys up to 64 bytes, without a generic argument-value byte ceiling. The combined parameter declaration supplies reflection metadata. Each lifecycle method enforces required inputs, enumerations and types for the parameters it consumes, before effects. Extra parameters may be ignored. Explicit low-level input validators remain supported, but macros do not generate them.

Budget resolution validates the definition and uses dynamicTimeout before static/default timeout. The default is 30 seconds; expected duration is nonnegative and timeout positive, at least expected and at most 86,400 seconds. Serial budgets sum; parallel budgets take maxima; empty composition uses zero expected and a 100-ms timeout. Budget values do not themselves stop work.

## Completion, failure and ownership

The execution context owns the source, session ID, input ID and sequence. The envelope exposes the first three through computed properties. ScheduledAction reads its owner from the function invocation. The caller supplies the execution owner.

ScheduledAction carries a scheduling scope and optional start/end boundary. Its owning node path identifies the channel. Root members use the source main. The declaration supplies the accepted tag forms. Start and end execute under one logical invocation with distinct one-use credentials. Lexical ancestor IDs identify which instance may temporarily override its parent. A ToolRequest carries an ID, path and arguments and enters direct execution. Both paths preserve owner identity for terminal delivery.

`ExecutionScope` identifies an implicit group or an explicitly opened batch. Each accepts up to 120 logical Actions. Batch settlement joins result delivery for its exact endpoint, incarnation and session. A local host uses its own source identity. Call IDs correlate requests and execution IDs identify individual invocations.

Scheduled calls return admission and deliver ExecutionResult through the bound callbacks. Tools return their completion or throw directly.

ActionReport holds at most 256 entries. Paths are nonempty up to 128 bytes; details hold at most 16 pairs, keys up to 64 bytes and values up to 512 bytes. Entry states are succeeded, failed, cancelled and notStarted. Independent execution failure is retained alongside prior child results. Producer failure codes are nonempty up to 64 bytes and some value initializers enforce preconditions; callers must provide valid identifiers.

A dependencyFailed leaf is notStarted because an earlier prerequisite failed; the earlier failure retains its original code and details. Successful stored child evidence does not replace a finite value receipt; failed/cancelled evidence takes precedence.

Failure classification prefers actual producer/report failure over pure cancellation. Real failures with successes are partialFailure; real failure without success is failed; cancellation-only is cancelled. ExecutionFailurePreserving prevents resource/scheduling cancellation checks from replacing a real failed report. NativeCleanupFailure retains original errors. Both scoped closeResources methods throw after joining their selected cleanup. Action batch settlement joins both scheduled work and terminal delivery, including when end fails or the caller requests silent feedback. Execution reports preserve unconfirmed cleanup, and owner-scoped cancel returns whether its selected work finished native cleanup.

ActionRequestSlot admits only matching request/session once. Completion is rejected before admission, after closure or after a prior result. take consumes the result/failure and closes; close releases retained content.

Prepared credentials are opaque to callers even though they travel as value types: only the owning root can resolve the retained UUID/catalog revision, and execution consumes it once. Cancellation/rejection/stop discards retained data. Actions uses resource descriptors for arbitration and rechecks live permits and business conditions. Result retries never reuse execution credentials.

[Support algorithms](../README.md) · [Actions root](../../README.md) · [overall chain](../../../README.md)

Connection and recovery fact enums expose stable raw values and finite cases for State metadata. Connection facts describe link workflow, independently from physical motion outcomes.

VoicePerceptionHandling.setListening accepts an explicit enabled flag and session, and returns SpeechActions.ListeningPolicy with enabled, paused and revision. The perception owner updates consent and returns a snapshot. The caller applies the native change directly. The default implementation throws listeningUnavailable. VoiceOutputHandling.listeningPolicy exposes the applied enabled, paused and revision values. VoiceOutputHandling.setListening exposes native execution with the completion contract in Actions/Apps/Speech/Listening. stopListening(sessionID:) revokes consent and publishes internal policy.

WindowCapabilities defines neutral WindowOperation and WindowControlCapability. CameraCommandReceipt includes optional windowID; CameraControlCapability exposes an asynchronous identity read with nil default for hosts without window presentation. Native lifecycle ownership stays in Actions, not these value contracts.

CameraControlCapability distinguishes photo setEnabled/flip from setPerceptionEnabled/flipPerception; each Action binds a fixed branch without accepting a caller-provided authority field. lensNotOwned reports a denied switch. CameraCommandReceipt still describes the requested completed branch operation; actual native facts belong to PlatformKit.

## Capture configuration and movie receipts

[CameraCaptureLimits](CameraCapabilities.swift) defines the shared business ranges for countdown, recording duration and zoom. Camera Actions use them in declarations and runtime checks. CameraCaptureSettings validates the complete settings value and defaults the recording duration to 600 seconds. The default and the allowed duration range are defined independently. CameraCaptureSettings.Update carries only provided fields. CameraControlCapability includes partial configuration, takePhoto(delaySeconds:invocation:) with an optional per-shot 0…30-second override (nil preserves the configured countdown), and typed recording start/stop/save/ignore. Photo capture does not open the window or persist the override; setEnabled owns opening independently. Start accepts an optional validated duration override; its domain owner prepares video mode and otherwise preserves current capture preferences. CameraVideoReceipt separates recording, ready, saved and ignored, carrying recordingID, optional mediaID/duration/stopReason/fileName (a display basename, never a file URL). These values contain no native device or UI implementation. Defaults on capability test adapters reject unavailable operations rather than fabricating a recording.


ArtifactStreaming continues an admitted edit for a matching streamID and editorID. Append applies backpressure, complete finishes one write, and snapshot returns the rendered image. Revoke closes ordinary admission and requests cancellation without waiting for cleanup. An abort already in progress retains its own lifetime, saves the interrupted draft and closes the stream. Concurrent release calls share a cleanup barrier that joins outstanding operations before releasing editor resources and preserves failure. Resumption requires fresh Tool admission and a new stream identity. The port is independent of model and role implementations. [Artifact service capacity and shutdown](../../Apps/Artifacts/README.md#editing-lifecycle)

ArtifactEditPreparation is the Codable edit admission receipt. It contains the stream identity, path, original instruction, selected and adjacent text or project file list, and correlated fragments with versions and ranges. Writer presents these facts in its own request format.

ProviderSettings.writerThinking is a private Boolean with a default of false. Staging and presentation ports carry the value independently of model enumeration and credential serialization. The Actions business assembly selects the production Writer lease policy.

VoicePresentationHandling receives transcript and reply presentation separately. setTranscript and finishTranscript update the transcript slot. beginReplyTurn opens the reply slot using trusted call context.

ToolResponse preserves complete value results without a generic payload-length rejection. Caller identity, batch correlation, return policy and completion/report validity are checked independently.

WindowControlCapability takes a readable window_N string. The owning UI WindowState maps it to native identity inside the Window execution service; generic contracts do not allocate or interpret UI identities.

MultimodalContextSnapshot carries facts, revision and immutable ContextImage attachments separately from ordinary Codable inspection. Images carry identity/source/MIME/dimensions/bytes. PreviewImageID is temporary; photo receipts use previewID, with a distinct mediaID only after persistent save. CameraControlCapability returns preview metadata on single or batch load and completes unload with Void. Batch save reports committed photos and per-photo failures. The current selection is available in State.

PreviewImageID validates canonical positive numeric preview_N values for live calls and State. History decodes images exclusively from model request logs and does not resolve preview identifiers through live caches.

Multimodal State contains no ownership bindings. Images and audio are app-owned raw data, shared by all consumers of a loaded node. Native leases and execution fencing do not restrict State reads.

CameraPhotoCommandReceipt represents a saved preview and optional feedback issues; CameraControlCapability exposes photo saving, with session expiry owned by Camera.

ArtifactFilePath validates paths for both Writer creation and Artifacts file operations. It accepts HTML, Markdown and plain-text file paths.

ProviderSettings carries decisionUsesLocal, decisionProviderID and decisionModel together through the private settings port. The cloud Decision binding uses the stable Provider identity and credentials. A nil ID and empty model represent an unconfigured cloud binding. On restoration the Provider settings service resolves the legacy nil mode.

Actions.Web supplies the current screenshot through MultimodalContextSnapshot. CameraControlCapability owns camera operations. Historical media lookup remains outside both interfaces.

ProviderSettings.writerUsesLocal distinguishes a local Writer selection from an unconfigured route. Decision’s local mode and model ID are mutually exclusive with its cloud Provider and model. The fields describe private settings. The owning services and Agents validate the selection and apply runtime policy.

ActionInvocationSnapshot in FunctionRequest.swift captures the canonical function and original arguments before effects. It validates at most 128 arguments and 4 MiB encoded input. Snapshots above 128 KiB are archived through an injected Storage port before dispatch; encoding stores the immutable reference while live execution retains raw arguments. Archived replay verifies function and encoded byte count. No attachment bytes, credentials objects or service handles are added. Legacy missing snapshots remain nil.

ActionTagPhases is the internal start/end adapter. ActionTagRuntime exposes matching execution identity and ancestors; business values belong to private Node class storage. ActionFunction.supportingCallbacks registers pause/resume with the existing execution controller and restores the invocation context when those callbacks run.

Markdown reflection uses the mount directly. Composition binds the packaged Action translations once to the tree. Both context accessors select the requested language and fall back to English. By default the full text is returned. An explicit maximumBytes counts UTF-8 bytes including formatting and raises promptCapacity on overflow. Call load or unload, then toMarkdown. Visible Nodes use recursive Markdown headings. An unexpanded Node shows its documentation and exact load command followed by `Actions: N, States: M.` for the available authorized subtree. Options.subtreeCounts controls this suffix independently of descriptions and invocation details. Zero counts remain explicit for State-only Nodes. Action attributes use one consistent XML invocation template. State fields default to key names and descriptions. Empty return values and controls are omitted. ActionCapabilityPrompt.Options independently selects descriptions, invocation syntax, parameter details, returns, controls, State schemas, access labels, fields, values and instructions. Use sampled(view:options:) to include current State values and preserve typed attachments.

Use synchronous toMarkdown() for directory metadata and await context() for complete current text and media. Call sampled(view:) for granular inspection. State field names and explanations have independent stateFields and stateFieldDescriptions options. Fields and Parameters use nested Markdown lists.

State declarations and bound readers use canonical paths. Agent-specific contextAlias and resetSession hooks are removed from this contract; the owning app manages its observation lifetime. Business session identities and resource fencing remain explicit in the owning service and are distinct from State reflection.

## Observing installed State

ActionsContainer.observeState(paths:) returns a cancellable observation alongside the existing getState(path:) reader. An App attaches an ActionStateChanges source to a BoundAppState with observing(_:), then publishes after committing data. Observers receive a sequence counter and at most one pending wake signal. A consumer subscribes before the initial read and rereads its dependencies when the counter advances. The stream carries no State value or media.

The subscription uses installed App paths independently of a prompt mount. Unknown paths, paths without a source and capacity failures are distinct errors. The registry allows up to 64 active observations and 64 paths per observation. The returned handle detaches on cancellation and the container detaches all handles on stop. Readers own the State, and the notification registry holds only observation bindings.

## Canonical reflection and authoring

Nodes supply member addresses; prompt invocation examples use those canonical paths directly. App Instructions teach combinations, while ActionDeclaration contains atomic metadata. Every Action supports an ordinary call; start/end additionally advertise paired calls. The macro derives this from callback registration. There is no paired-only declaration, prompt alias map, ActionDeclaration JSON/alias exporter or provider-tool schema builder. Consumers inspect the retained declarations, parameter metadata and State schemas directly, or consume the complete ActionsContext. Provider message construction belongs to the caller.

### Root global-variable projection

The root binds its dictionary reader to an immutable snapshot of the caller’s mount. Each view counts that reader once. The common State renderer displays its name and schema, and sampling supplies its JSON value. Later set/unset calls affect subsequent views.
