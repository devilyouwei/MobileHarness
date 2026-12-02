# Camera — Capture and media execution

CameraCoordinator owns the camera session and its captured media. Requests reach it through CameraExecutionEndpoint. A preview, a capture receipt and a collected album record have separate identities and lifetimes.

## Responsibilities and relationships

Camera owns capture, cached previews and disposition. CameraModule binds eleven Capture functions, four Video functions, four Perception functions and private Album.perform. CameraExecutionEndpoint validates invocation scope; CameraCoordinator owns native capture and CameraPreviewStore owns temporary image state.

Gateway delivers calls to registered functions. Agents chooses requests and policy, and App injects the foundation capabilities and manages the root lifecycle. Camera consumes FunctionContracts and selected foundation interfaces. Its implementation compiles in the Actions target.

## Files

| File | Responsibility |
| --- | --- |
| [ActionNamespaces.swift](../Support/Contracts/ActionNamespaces.swift) | Shared CameraActions namespace only; callable implementations remain in the domain files below |
| [CameraCapabilities.swift](../Support/Contracts/CameraCapabilities.swift) | Camera interface, capture argument ranges, lens types, receipts and failures |
| [PerceptionActions.swift](Perception/PerceptionActions.swift) | Background vision and tracking commands openVision, closeVision, retryVision and flipVision, exposed through Vision.* aliases |
| [CameraCoordinator.swift](CameraCoordinator.swift) | Coordinator for capture, resource leases, previews, pose and public facts |
| [CameraExecutionEndpoint.swift](CameraExecutionEndpoint.swift) | Invocation identity, session admission and typed receipts |
| [CameraInteractionWorkflow.swift](Runtime/CameraInteractionWorkflow.swift) | Single-slot UI submission, busy state and actual errors |
| [CameraModule.swift](CameraModule.swift) | Bindings for camera and album functions |
| [CameraRecordingSession.swift](Video/CameraRecordingSession.swift) | Recording startup, completion and disposition, with native configuration and rollback shared with settings |
| [CameraPhotoSession.swift](Capture/CameraPhotoSession.swift) | Photo capture and disposition tasks, preview identity, presentation acknowledgment and feedback scopes |
| [CameraPreviewStore.swift](Preview/CameraPreviewStore.swift) | Original image catalog, latest and explicit selections, analysis image preparation and batch save |
| [CameraRuntimePorts.swift](Runtime/CameraRuntimePorts.swift) | Injected resource arbitration interface and runtime dependencies; perception connections are supplied by App composition |
| [CameraStorageFactory.swift](Preview/CameraStorageFactory.swift) | Repository injection and photo retention policy selection |
| [CameraCaptureWorkflow.swift](Capture/CameraCaptureWorkflow.swift) | PhotoDispositionWorkflow preserves committed saves alongside cue failures. Recording reuses the canonical open Action, stops on preparation failure and returns the actual recording receipt. |
| [CaptureActions.swift](Capture/CaptureActions.swift) | Argument validation, capability calls and completion values |

## Directory ownership

CameraModule, CameraCoordinator and CameraExecutionEndpoint live at the Camera root. Capability files are grouped by responsibility.

| Directory | Responsibility |
| --- | --- |
| [Capture](Capture/) | Photo and capture Actions, single-shot composition, photo sessions and activity events |
| [Video](Video/) | Recording Actions and sessions |
| [Perception](Perception/) | Background vision and tracking Actions |
| [Album](Album/) | Private album service |
| [Preview](Preview/) | Preview caching and photo retention policy |
| [Runtime](Runtime/) | Injected resource arbitration, execution bindings and the single-slot interaction workflow |

## State, completion and cleanup

CameraCoordinator owns native demand/leases; CameraPhotoSession joins capture and display feedback. CameraPreviewStore owns temporary bytes/selections/disposition. Persistent album storage remains1024 files/2GiB and cannot evict collected media. Background joins native work without deleting cached previews.

## Interface and completion

Capture exposes twelve functions under `Camera.Capture`. Album admission is described below.

| Function | Arguments | Result and budget |
| --- | --- | --- |
| open | None | Void/completed once the window and first frame are ready, 60 seconds |
| close | None | operation/enabled after clearing temporary photos and closing the window, 60 seconds |
| flip | facing=front/back | operation/facing after the injected lens switch completes, default 30 seconds |
| retry | None | Void/completed after the endpoint retry completes, default 30 seconds |
| takePhoto | optional delaySeconds 0…30 | JSON: previewID, width, height, mimeType; 50 seconds including countdown/capture |
| savePhoto | previewID | JSON: saved, previewID, mediaID, alreadySaved, optional feedbackIssues; 60 seconds |
| saveAllPhotos | None | JSON with saved, failures and optional feedbackIssues, 120 seconds |
| configure | mode, delaySeconds, flash, zoom, durationSeconds | Applies supplied fields and preserves the rest. Void/completed, default 30 seconds |
| loadPreviewImage | previewID or previewIDs JSON array | Appends one image or atomically replaces the selection with 1–5 images. Returns current metadata, 30 seconds |
| unloadPreviewImage | previewID | Removes the caller’s explicit selection. Void/completed, 30 seconds |

All entries reject unknown parameters. Single-photo disposition requires an exact previewID, at most 64 bytes. Native work owns cancellation/cleanup; committed saves are not undone by presentation failure.

## Data flow and failures

Functions encode receipts after the endpoint returns. The completed operation supplies close’s enabled value and flip’s facing value. Preview pixels travel in typed State attachments. Selection uses the trusted invocation session. Actions.Web owns the current web screenshot and its read interface.

cancelCapture returns Void after joining countdown cancellation. Camera state supplies countdown progress. Failures use the original execution result route.

Disposition works by cached preview identity, including non-displayed images. Save returns a durable mediaID and optional feedback issues; repeated committed saves return alreadySaved. Batch save snapshots all pending entries in the current session and holds the same single disposition slot across the operation. Per-photo errors leave pending originals and return alongside successful media IDs. Retrying the batch writes only remaining pending photos. One feedback cue follows a batch that committed at least one photo.

open independently opens, restores or focuses the window and waits for preview readiness. takePhoto requires an open, visible camera with capture permission and lensOwner=capture both at entry and after the countdown. Minimized and occluded windows reject capture. Switching to photo mode preserves zoom, flash, countdown and duration, and a failed configuration joins rollback. An optional delaySeconds overrides the current countdown for one shot. Omission uses the current setting and zero captures immediately. openCamera and takePhoto can run in the same response in Camera Channel FIFO order without an intervening ReAct step. takePhoto returns the final photo JSON. The queue advances after an individual Action fails, and capture rechecks its prerequisites and fails explicitly. startRecording composes the canonical open Action. Preparation failure marks recording notStarted, and successful subreports preserve the final recording JSON.

CameraCoordinator owns the capture and lease worker. It merges updates with current settings within its exclusive section before invoking native configuration and rollback. An empty update performs no hardware writes. Typed failures report permission denial, busy or disabled state, background state and unavailable photos. Endpoint state and receipts provide evidence of partial effects.

[Actions design](../README.md) · [Shared function contracts](../Support/Contracts/README.md)

## Album collection

savePhoto collects the original in the app album. The album service owns paging, originals, thumbnails and mutation admission. Export to Photos uses a separate operation.

## Album execution and request attachments

PhotoAlbumService uses MediaStore for paging, reads, import and deletion, and injected platform capabilities for export. PhotoAlbumInvocation binds a UI-owned typed request and private result slot to the root session and request ID, and rejects duplicate execution. Agents validates role and Task permission. VisionPerception dispatches Camera.Album.perform directly for the album UI. Calls supply an empty parameter dictionary and carry media through attachments.

The service admits up to two active original reads, four thumbnail reads and one mutation. Overlapping mutations report busy. VisionPerception handles ordinary requests serially, which can reduce UI read concurrency. Batch import validates and saves at most 20 images individually, preserving successes and reporting each failure. Requests have a 120-second deadline and join cancellation at root stop. Photos export waits for native completion after submission. Completed copies survive cancellation. Retries require a new request.

Worker tasks use bounded Image I/O downsampling for thumbnails and store originals separately. Preview cache entries, app collection and system copies are independent facts.

A deletion receipt distinguishes logical deletion from file cleanup. The UI removes the item after logical commit, reports cleanup failure and preserves recovery state.

## Container context

CameraCoordinator.stateSnapshot reports capture and vision intent, lens control ownership, work and permission conditions, and photo facts. PlatformKit publishes native running, phase, facing and photo dimensions through platform.vision.camera. Both reads are passive.

## Execution ownership and lifecycle

ActionsContainer retains the camera and native cleanup. CameraExecutionEndpoint checks business/session state, not role names. CameraInteractionWorkflow is an Actions-owned UI request facade with one worker; shutdown closes admission, cancels and joins it. CaptureActivityEvent remains a camera-owned event. App supplies resource/perception collaboration through neutral ports. Album attachments use the generic per-request slot; Agents authorizes the caller before Gateway admission.

## Passive inspection

ActionsBusinessAssembly only includes an already-created camera owner; the absent owner is an explicit uncreated node. Inspection does not evaluate lazy camera/cue construction. Business holds enabled/perceptionEnabled/lensOwner, photo activity, permission requirements, displayed/saved identity and local failure. Vision connection, foreground and worker existence are Runtime. No native running/facing mirror is published by Actions.

Preview frame adaptation forwards the native optional portrait sensor reference into CameraVideoFrame without changing gravity-upright capture dimensions, pose coordinates or JPEG orientation. UI owns scene orientation and final preview/skeleton/gaze projection; Actions does not query interface geometry or reorient inference input.

CameraResourceAccess.isSettled asks whether resource handoff has reached a stable holding; a new stable lease can satisfy it. It does not imply that the resource is unowned. The Actions Shell owns the holding interpretation through the App protocol adapter.

## Camera window lifecycle

CameraCoordinator implements WindowContentLifecycle using the root WindowState injected by ActionsBusinessAssembly. Camera.Capture.open presents/restores the unique Camera window then awaits native capture and an admitted fresh preview frame through CameraPresenting.waitForPhotoCaptureRotation; it completes without a business value. Window commands obtain the camera window identity from ui.windows. Failure keeps the window and existing camera failure/retry interface. Photo opening never enables the independent Face visual/following branch. Camera.Perception.openVision enables only that branch.

Minimize rejects conflicting photo work and hides rendering, retaining the photo branch and its capture demand. Restore mounts before confirming readiness. The shared capture composition restores a minimized window and awaits native readiness before photo/video work. Closing directly clears temporary photo previews. closeCamera returns pendingVideo without presenting a dialog when a clip needs explicit saveVideo or ignoreVideo. The window button offers save/discard/cancel for pending video. Photo and visual demand are independent: a healthy existing capture/lease is reused when adding or removing either branch. Only zero demand releases the lease and joins native stop. Background clears both demands and joins pose/preview/photo cleanup; foreground does not restart solely because a window exists.

The preview worker feeds one immutable display frame shared by both surfaces. A separate pose task exists only for visual demand. Enabling/disabling pose joins only that task, without cancelling preview or restarting hardware. Native lens changes invalidate old pose/gaze and join the perception/tracking scope before renewing frames; old mechanical targets cannot survive that scope. Model failure preserves preview. Photo and video modes share this graph; video installs a movie output without removing the preview source.

Lens control is admitted by the same UI presentation projection used by buttons: the visible expanded Camera window takes priority; minimized/closed/fully covered camera windows yield to enabled visible Face vision. Other windows never acquire control. No visible camera surface means no holder. Capture.flip and Perception.flipVision have fixed sources; caller parameters cannot choose a more privileged source. Native switching stays in CameraCapturing. Requested facing is distinct from displayed actual facing and is published only after successful native completion.

Window lifecycle begin/end gates lens requests across real presentation completion. Beginning a transition joins an admitted native worker; closing cancels and joins photo work, while minimize/open/settings keep their explicit busy checks. At most one demand mutation and one native worker are admitted; excess requests fail rather than queue. Cancellation/background invalidates capture revision and UI generation. Presentation does not acknowledge photo success.

CameraInteractionWorkflow maps typed UI intent through VisionPerception and Gateway into fixed Capture, Video or Perception functions. No UI callback directly starts/stops/switches native capture.

System permission prompts can invalidate the active scene's request generation. The interaction facade reports cancelled/stale/unavailable requests as explicit retry guidance, preserves committed photo saves, and never exposes UI request enum codes as user-facing errors. It does not automatically replay the interrupted operation.

### Shared capture and photo completion

```mermaid
flowchart TB
    Photo["Photo / video window demand"] --> Capture["CameraCoordinator · shared capture demand"]
    Visual["Face perception demand"] --> Capture
    Capture --> Native["Reuse healthy capture or start native generation"]
    Native --> Frames["Preview / pose frame consumers"]
    Frames --> Geometry["Photo branch · fresh geometry receipt"]
    Shutter["Photo request · countdown and admission"] --> Geometry
    Geometry --> Still["Capture and validate still"]
    Still --> Cache["Publish temporary preview_N"]
    Cache -->|explicit save| Album["Publish original and media_N album row"]
    Capture -->|both demands end| Stop["Release capture lease and join native stop"]
```

## Capture settings and recording

[CameraCaptureLimits](../Support/Contracts/CameraCapabilities.swift) defines the Actions ranges for photo countdown (0–30 whole seconds), recording duration (1–600 whole seconds) and zoom (1–6×). Action declarations format their numeric constraints from those ranges. Argument decoding, complete settings validation, the capture override and countdown, and recording startup each validate at their own entry point. PlatformKit enforces native recording and device-specific zoom limits. UI owns the presented choices.

Capture.configure applies supplied mode, countdown, flash, zoom and recording duration updates. Validation is pure; native capability checks remain in CameraCapturing. Failed mode/settings changes join rollback before reporting failure. Settings and supportedFlash/maximumZoom are exposed by actions.camera. Capture.cancelCapture cancels and joins only the owned countdown. CameraCountdown uses monotonic absolute deadlines inside photoTask; cancellation/background prevents the subsequent shutter and clears the display.

VideoActions.swift owns Camera.Video.startRecording/stopRecording/saveVideo/ignoreVideo; CameraModule binds all explicitly. startRecording defaults waitForCompletion=true: it waits for native didStart and the recording's single joined completion, returning state=ready/mediaID/fileName/actual duration/stopReason only after file preparation and audio handback. Its budget is780 seconds (60 for opening plus720 for at most600 seconds recording and startup/finalization). Explicit false has a120-second budget (60 for opening plus60 for startup) and returns only recordingID/state=recording at didStart, with no later result from that invocation. VisionPerception's fixed interactive Tool supplies false so the UI/role request slot remains available for stop. Business code does not branch on call protocol. A model's scheduled start remains pending while the UI stop Tool executes independently of ChannelScheduler. Cancellation of the terminal waiter stops only the matching recording, joins its completion and cancellation worker, then propagates cancellation; actual finalization failure is preserved. Stop joins didFinish, validates the file and publishes an uncollected video before state=ready; neither receipt means album collection. Native duration/size completion follows the same path. Stop/save/ignore use a real UUID recordingID. Invalid identity, permission, busy, file validation and cleanup failures propagate.

The coordinator recording primitive consumes the ready Camera surface supplied by the Action composition and accepts either photo or video mode. Optional durationSeconds (1–600 seconds) overrides the current limit. Omission preserves the current setting, which starts at 600 seconds. Within the owned startup task it prepares video mode and flash=off, preserving lens, zoom and photo delay. Already matching video settings skip configuration. CameraCaptureConfiguration in CameraRecordingSession.swift is shared with configureCapture and photo-mode preparation: native mode/settings changes finish before presentation commits; failure/cancellation joins rollback and retains both original and cleanup failures. Pending photo/video blocks startup. Coordinator holds its mutation gate through preparation and didStart; microphone handoff follows successful configuration. Window opening belongs to the preceding canonical open step; the recording primitive never disposes of media.

CameraRecordingSession owns one start task, one joined completion and at most one pending clip; no page owns them. It joins listening pause and full native audio-owner release before native start, and waits for native audio release and pending-file validation/publication before attempting to resume the original valid listening generation. Failed startup releases the hold. Minimize preserves recording and presents a generic activity label; recording blocks both surfaces' lens controls. Close stops and asks save/ignore/cancel. Background synchronously invalidates the recording’s listening-resume permit, joins stop/finalization, retains the clip for later decisions and never automatically reopens capture/listening, even after a quick foreground return. Window transitions reject startup/finalization/disposition conflicts.

Raw native movie files remain owned until explicit save/ignore. The store publishes a bounded file copy and keeps a pending mediaID. Save removes the source before album commit, then clears preview; repeated confirmed save returns the cached receipt. Ignore removes the uncollected copy and source; collected media cannot be discarded through this endpoint. Failed preparation retains the source and identity for explicit retry or ignore. Active capture/recording and an undisposed video clip block overlapping capture; retained photo-cache entries do not. Duration limit is600 seconds and movie size512MiB; App album total remains2GiB/1024 files.

PhotoAlbumService routes video thumbnails through NativeAlbumMovie and returns validated local URLs for playback/export; it never loads a whole movie into Data. Native export uses VisionContainer's root-owned joined import slot. Image/model reads retain image-only budgets. The same album supports collection, playback, export and deletion; duration is derived from the native asset rather than a new SQL schema.

Photo capture freezes presentation.snapshot.photoCaptureRotation after countdown/readiness checks, immediately before the native shutter. Recording freezes the same window-derived angle after audio handoff and before beginRecording. Missing live geometry rejects unavailable; gravity-only rotation and Face orientation do not override the photo window. Native JPEG metadata and movie transforms remain authoritative for thumbnail, playback and storage; Actions does not rotate or crop encoded media after capture.

VisionPerception uses camera facts to present countdown, capture, recording and pending disposition on the Live Activity through Gateway. Camera owns native transactions, window changes and cues. Tapping the Live Activity opens the current app page. Countdown cancellation, recording stop and save route from UICameraContainer through VisionPerception and Gateway to Camera Actions. Stop binds the recordingID.

Opening and native session running are not interchangeable with capture geometry readiness. The explicit open Action (also used internally by startRecording) awaits fresh preview geometry before completing. PhotoSession rechecks after the countdown; RecordingSession rechecks after mode configuration and microphone handoff. Both revalidate foreground/cancellation after the wait before calling Foundation. Missing initial frames wait for admission rather than immediately returning unavailable; a bounded timeout or root invalidation fails the current Action and never fabricates a capture result. The UI owns frame waiting only; Actions retains device/lifecycle authority.

CameraCoordinator supplies UI.WindowIcon.emoji("📷") when it creates the Camera window. The UI Window component owns icon validation and card sizing.

## Session previews, State and gallery

CameraPreviewStore owns the open-window image session and model selections over StorageCache.cameraImages. Local preview_N IDs start at1 in each session and stay unchanged when the oldest of20 images is evicted. Storage owns original/analysis bytes and Camera-written disposition facts; Camera owns prepare/load/unload/save policy. One preparation/disposition is admitted; endSession invalidates pending work, joins it, then clears memory. PhotoSession separately cancels/joins capture and presentation. Root close seals the business owner; a new camera window opens a fresh scope.

New captures automatically load the latest image. Each context can explicitly select up to five cached images, including saved images. The latest image fills a free slot and is included at most once. A new capture displaces the first explicit selection when all five slots are occupied. Model-image preparation is bounded to1568px/1MP/1MiB; failure retains the original and explicit analysisFailure. New capture replaces the default slot; explicit selections survive until unload, save, FIFO expiry or session close. Dialog reset drops explicit selections only. Minimized, occluded and background windows retain memory but withhold model facts/images; restoring visible Camera restores selected images. Background Vision does not own or extend this image session.

Save passes bytes without preview/session identity to MediaStore under generic album ownership (source=album, empty session/input), publishes an independent media_N, marks saved and unloads all matching State selections without deleting the cached original. Repeat save returns the same media_N. New captures retain earlier originals for later loading until FIFO eviction or session close. Feedback failures preserve committed results. Gallery browsing changes no model State and starts no inference.

Model snapshots carry private resource bindings outside facts/manifest. Camera operations require the request's actions.camera.preview scope to match the current cache; UI requests capture that scope before queuing. History reads actual submitted bytes only from full request logs, independently of Camera, with no preview-to-album mapping or cache fallback. Scope IDs are not model-facing identifiers.

The gallery receives typed metadata and scoped read access through CameraInteractionWorkflow. Its stack counts all cached images irrespective of status. Capture presentation is one acknowledged arrival transaction; saves update catalog flags and cue feedback without removing gallery entries. Closing prompts once if unreviewed images remain, then clears the session after joined work. Video disposition remains independent.

CameraPreviewStore owns a cancellable image-preparation task. Closing cancels it and joins completion before clearing bytes; non-cooperative callbacks remain generation-fenced. Window transitions reject new preview operations. Batch disposition and analysis preparation share the same single operation slot.

History prompt images come from request logs. Camera and album reads are independent of log deletion.

Camera runtime ports carry PlatformKit.MediaSignalListener<CameraFrame> from native capture. Camera execution retains hardware authority; perception consumers own listener iteration, detachment and joined processing. Returning a preview handle confirms native capture admission, while photo/video calls retain their existing terminal completion semantics.
