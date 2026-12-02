# FunctionContracts — Neutral execution and host interfaces

FunctionContracts defines what crosses the execution boundary, including function declarations, validated requests, resource permits and completion records. Callers can use these types independently of the Shell implementation.

## Dependency and consumers

This target imports Foundation and Synchronization only, with no project-target dependency. Actions, Agents/AgentCore and App consume its values without importing one another's implementation. Values describe facts and capability ports; they do not perform role authorization, device orchestration or lifecycle lookup.

## Contract groups

| Contracts | Responsibility |
| --- | --- |
| ActionIdentifier / FunctionRequest / ActionArguments | Canonical three-part address, string arguments and pure decoding/constraints. |
| ActionDeclaration / ActionParameter / ActionFunction | One canonical metadata source, implementation, pure input validator, dynamic resources and budget. |
| FunctionInput / FunctionInvocation / ActionExecutionContext | Request and execution identity, result reporting, optional batch and attachment. The host supplies reply presentation keys, an optional workspace editor grant and explicit session-control authority. |
| ActionExecutionDescriptor / ActionCatalogSnapshot | Immutable descriptions, call protocols and execution/return policies; no handler or mutation API. |
| PreparedAction / ActionsExecutionPort | Effect-free prepare, one-use revision-bound credential, resources/budget, execute and discard. Root instances retain actual invocations privately. |
| ActionExecutionEngine / ActionSignalBinding / ScheduledAction / ExecutionStart / ExecutionResult / ActionSchedulingError | Neutral Agent → Action invocation and Action → Agent feedback boundary: Agents binds the Actions receiver and caller result handlers on startup. The Actions Shell owns execution and provides the management interface. |
| ActionCallSignal / ToolCallSignal / CallReply / CallResultSignal | Per-lane call and batch boundaries share an acknowledgment shape. Their terminal payloads select separate contracts, `action.call.result.v1` and `tool.call.result.v1`. |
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

## Validation and bounds

[Config.swift](Config.swift) defines the shared limits. ActionInvocationSnapshot checks its own argument count and the encoded JSON dictionary plus the function path. The inline snapshot threshold controls archival, independently of function argument validation.

Address segments are ASCII identifiers, at most 64 UTF-8 bytes; first character is a letter/underscore, later characters may include digits, underscore and hyphen. Resource names may include dots. Construction alone does not mean validation has occurred.

Declarations require a valid address, nonempty description up to 2,048 bytes, at most 32 distinct parameters and bounded descriptions/constraints. Enum lists have at most 32 unique entries. Native schemas encode transport arguments as strings while retaining required/enumerated constraints; semantic integer/number/boolean parsing remains explicit. Function display name is nonempty up to 256 bytes, completion description up to 512 bytes, resource sets at most eight and timeout in (0, 86,400] seconds. CapabilityCatalog accepts at most 32 modules and 256 canonical functions and rejects duplicates.

validateInput checks path, at most 32 arguments, keys up to 64 bytes, without a generic argument-value byte ceiling. Declared parameters enforce allowed keys, required values, enumerations and scalar types. Definitions without declared parameters rely on their pure validator for domain decoding. Macro-generated validators reuse the leading pure argument-validation block; authors keep effects after injected capability use. The same validator runs during preparation and execution.

Budget resolution validates the definition and uses dynamicTimeout before static/default timeout. The default is 30 seconds; expected duration is nonnegative and timeout positive, at least expected and at most 86,400 seconds. Serial budgets sum; parallel budgets take maxima; empty composition uses zero expected and a 100-ms timeout. Budget values do not themselves stop work.

## Completion, failure and ownership

The execution context owns the source, session ID, input ID and sequence. The envelope exposes the first three through computed properties. ScheduledAction reads its owner from the function invocation. Gateway authenticates the endpoint independently.

ScheduledAction carries its configured business channel or the source main, its scheduling scope and an optional start/end boundary. The declaration supplies the accepted tag forms. Start and end execute under one logical invocation with distinct one-use credentials. Lexical ancestor IDs identify which instance may temporarily override its parent. A ToolRequest carries an ID, path and arguments and enters direct execution. Both paths preserve owner identity for terminal delivery.

`ExecutionScope` identifies an implicit group or an explicitly opened batch. Each accepts up to 120 logical Actions. Batch settlement joins result delivery for its exact endpoint, incarnation and session. A local host uses its own source identity. Call IDs correlate requests and execution IDs identify individual invocations.

`CallResultSignal` carries an `ExecutionResult` from the scheduled ledger or a `ToolExecutionResult` with the actual value or execution error. Both retain the execution ID and owner. Result delivery acknowledgment and execution status are separate. `ActionExecutionEventSignal` carries starts and instance control events through a separate contract.

ActionReport holds at most 256 entries. Paths are nonempty up to 128 bytes; details hold at most 16 pairs, keys up to 64 bytes and values up to 512 bytes. Entry states are succeeded, failed, cancelled and notStarted. Independent execution failure is retained alongside prior child results. Producer failure codes are nonempty up to 64 bytes and some value initializers enforce preconditions; callers must provide valid identifiers.

A dependencyFailed leaf is notStarted because an earlier prerequisite failed; the earlier failure retains its original code and details. Successful stored child evidence does not replace a finite value receipt; failed/cancelled evidence takes precedence.

Failure classification prefers actual producer/report failure over pure cancellation. Real failures with successes are partialFailure; real failure without success is failed; cancellation-only is cancelled. ExecutionFailurePreserving prevents resource/scheduling cancellation checks from replacing a real failed report. NativeCleanupFailure retains original errors. Both scoped closeResources methods throw after joining their selected cleanup. Action batch settlement joins both scheduled work and terminal delivery, including when end fails or the caller requests silent feedback. Execution reports preserve unconfirmed cleanup, and owner-scoped cancel returns whether its selected work finished native cleanup.

ActionRequestSlot admits only matching request/session once. Completion is rejected before admission, after closure or after a prior result. take consumes the result/failure and closes; close releases retained content. Role permission is checked before Gateway, independently of this attachment's business scope.

Prepared credentials are opaque to callers even though they travel as value types: only the owning root can resolve the retained UUID/catalog revision, and execution consumes it once. Cancellation/rejection/stop discards retained data. Actions uses resource descriptors for arbitration and rechecks live permits and business conditions. Result retries never reuse execution credentials.

[Support algorithms](../README.md) · [Actions root](../../README.md) · [overall chain](../../../README.md)

Connection and recovery fact enums expose stable raw values and finite cases for State metadata. Connection facts describe link workflow, independently from physical motion outcomes.

VoicePerceptionHandling.setListening accepts an explicit enabled flag and session, and returns SpeechActions.ListeningPolicy with enabled, paused and revision. The perception owner updates consent and returns a snapshot. The caller applies the native change directly. The default implementation throws listeningUnavailable. VoiceOutputHandling.setListening exposes native execution with the completion contract in Actions/Speech/Listening. stopListening(sessionID:) revokes consent and publishes internal policy.

WindowCapabilities defines neutral WindowOperation and WindowControlCapability. CameraCommandReceipt includes optional windowID; CameraControlCapability exposes an asynchronous identity read with nil default for hosts without window presentation. Native lifecycle ownership stays in Actions, not these value contracts.

CameraControlCapability distinguishes photo setEnabled/flip from setPerceptionEnabled/flipPerception; each Action binds a fixed branch without accepting a caller-provided authority field. lensNotOwned reports a denied switch. CameraCommandReceipt still describes the requested completed branch operation; actual native facts belong to PlatformKit.

## Capture configuration and movie receipts

[CameraCaptureLimits](CameraCapabilities.swift) defines the shared business ranges for countdown, recording duration and zoom. Camera Actions use them in declarations and runtime checks. CameraCaptureSettings validates the complete settings value and defaults the recording duration to 600 seconds. The default and the allowed duration range are defined independently. CameraCaptureSettings.Update carries only provided fields. CameraControlCapability includes partial configure/cancel, takePhoto(delaySeconds:invocation:) with an optional per-shot 0…30-second override (nil preserves the configured countdown), and typed recording start/wait/stop/save/ignore. Photo capture does not open the window or persist the override; setEnabled owns opening independently. Start accepts an optional validated duration override; its domain owner prepares video mode and otherwise preserves current capture preferences. CameraVideoReceipt separates recording, ready, saved and ignored, carrying recordingID, optional mediaID/duration/stopReason/fileName (a display basename, never a file URL). These values contain no native device or UI implementation. Defaults on capability test adapters reject unavailable operations rather than fabricating a recording.


ArtifactStreaming continues an admitted edit for a matching streamID and editorID. Append applies backpressure, complete finishes one write, and snapshot returns the rendered image. Revoke closes ordinary admission and requests cancellation without waiting for cleanup. An abort already in progress retains its own lifetime, saves the interrupted draft and closes the stream. Concurrent release calls share a cleanup barrier that joins outstanding operations before releasing editor resources and preserves failure. Resumption requires fresh Tool admission and a new stream identity. The port is independent of model and role implementations. [Artifact service capacity and shutdown](../../Artifacts/README.md#editing-lifecycle)

ArtifactEditPreparation is the Codable edit admission receipt. It contains the stream identity, path, original instruction, selected and adjacent text or project file list, and correlated fragments with versions and ranges. Writer presents these facts in its own request format.

ProviderSettings.writerThinking is a private Boolean with a default of false. Staging and presentation ports carry the value independently of model enumeration and credential serialization. The Actions business assembly selects the production Writer lease policy.

VoicePresentationHandling receives transcript and reply presentation separately. setTranscript and finishTranscript update the transcript slot. beginReplyTurn opens the reply slot using trusted call context.

ToolResponse preserves complete value results without a generic payload-length rejection. Caller identity, batch correlation, return policy and completion/report validity are checked independently.

WindowControlCapability takes a readable window_N string. The owning UI WindowState maps it to native identity inside the Window execution service; generic contracts do not allocate or interpret UI identities.

MultimodalContextSnapshot carries facts, revision and immutable ContextImage attachments separately from ordinary Codable inspection. Images carry identity/source/MIME/dimensions/bytes. PreviewImageID is temporary; photo receipts use previewID, with a distinct mediaID only after persistent save. CameraControlCapability returns preview metadata on single or batch load and completes unload with Void. Batch save reports committed photos and per-photo failures. The current selection is available in State.

PreviewImageID validates canonical positive numeric preview_N values for live calls and State. History decodes images exclusively from model request logs and does not resolve preview identifiers through live caches.

MultimodalContextSnapshot.resourceBindings and ContextImage.resourceScope are private ownership metadata, distinct from model-facing facts/IDs. ActionExecutionContext carries resource bindings unchanged for domain validation. Camera live photo calls require a matching window-session scope; short preview labels alone are not authorization.

CameraPhotoCommandReceipt represents a saved preview and optional feedback issues; CameraControlCapability exposes photo saving, with session expiry owned by Camera.

ArtifactFilePath validates paths for both Writer creation and Artifacts file operations. It accepts HTML, Markdown and plain-text file paths.

ProviderSettings carries decisionUsesLocal, decisionProviderID and decisionModel together through the private settings port. The cloud Decision binding uses the stable Provider identity and credentials. A nil ID and empty model represent an unconfigured cloud binding. On restoration the Provider settings service resolves the legacy nil mode.

Actions.Web supplies the current screenshot through MultimodalContextSnapshot. CameraControlCapability owns camera operations. Historical media lookup remains outside both interfaces.

ProviderSettings.writerUsesLocal distinguishes a local Writer selection from an unconfigured route. Decision’s local mode and model ID are mutually exclusive with its cloud Provider and model. The fields describe private settings. The owning services and Agents validate the selection and apply runtime policy.

ActionInvocationSnapshot in FunctionRequest.swift captures the canonical function and original arguments before effects. It validates at most 128 arguments and 4 MiB encoded input. Snapshots above 128 KiB are archived through an injected Storage port before dispatch; encoding stores the immutable reference while live execution retains raw arguments. Archived replay verifies function and encoded byte count. No attachment bytes, credentials objects or service handles are added. Legacy missing snapshots remain nil.
