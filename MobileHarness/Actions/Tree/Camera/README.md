# Camera — Capture and media execution

CameraAssembly constructs the native album handler and attaches the capture window to the binding for the same coordinator.

[Development guide](../../AGENTS.md)

This directory owns [CameraCapabilities](CameraCapabilities.swift). These public contracts compile in FunctionContracts. CameraAssembly supplies the capture lease definition and native stop callback.

The capture guide distinguishes opening the preview from requesting a photo. For a photo, the caller queues open and a single timed capture on the Camera channel in one response, or just capture when the preview is ready. The guide suggests three seconds unless the user specifies another delay. Review and save use the capture receipt.

## Public interface and ownership

The finite photo task retains the capture owner during execution. Presentation completion holds a weak reference and checks the preview ID before updating the receipt.

CameraActionApp is the only public Node for this App. Its annotated instance methods expose direct `Camera.member` addresses. Loading `Camera` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[CameraActionApp]
    Host[Composition] -->|Injected existing owners| App
    App --> Native[Foundation capability ports]
```

## Internal flow

```mermaid
flowchart TD
    Entry[App instance] --> Metadata[Annotated Actions and States]
    Metadata --> Commands[Ordinary command services]
    Metadata --> Observations[Ordinary observation services]
    Commands --> Owners[App-owned business services]
    Observations --> Owners
    Metadata --> Context[Shared tree and context reflection]
```

## Published members

The native performAlbum Tool consumes an attached album operation. PhotoAlbumInvocation completes it through the installed album service.

Actions: `Camera.savePhoto`, `Camera.saveAllPhotos`, `Camera.takePhoto`, `Camera.retry`, `Camera.open`, `Camera.close`, `Camera.flip`, `Camera.configure`, `Camera.loadPreviewImage`, `Camera.unloadPreviewImage`, `Camera.startRecording`, `Camera.stopRecording`, `Camera.saveVideo`, `Camera.ignoreVideo`, `Camera.openVision`, `Camera.closeVision`, `Camera.retryVision`, `Camera.flipVision`, `Camera.showPose`.

States include `Camera.hardware`, `Camera.presentation`, `Camera.execution`, `Camera.preview` and `Camera.video`.

[Resources](Resources/) contains the single Camera.xcstrings catalog with root member keys. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

[Media](Media/) — Output handlers validate media and use injected storage and album interfaces.

[Preview](Preview/) — Preview and pose presentation own display projections and consume native observations.

[Capture](Capture/) — Photo and movie transactions validate readiness, coordinate capture and join completion.

All Swift files live directly in this App directory. CameraActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Business contracts

CameraActionApp delegates capture configuration and preview selection to its bound CameraCapture instance. CameraCoordinator owns the camera session and its captured media. Requests reach it through CameraExecutionEndpoint. A preview, a capture receipt and a collected album record have separate identities and lifetimes.

### Responsibilities and relationships

Camera owns capture, cached previews and disposition. CameraActionApp binds capture, recording, vision and pose Actions under `Camera`, alongside the private `Camera.performAlbum` Tool. CameraExecutionEndpoint validates invocation scope; CameraCoordinator owns native capture and CameraPreviewStore owns temporary image state.

The Actions execution port dispatches registered calls. Agents choose requests and policy, and App injects the foundation capabilities and manages the root lifecycle. Camera consumes FunctionContracts and selected foundation interfaces. Its implementation compiles in the Actions target.

### Files

| File | Responsibility |
| --- | --- |
| [CameraCapabilities.swift](CameraCapabilities.swift) | Shared lens/type namespace; callable implementations belong to the ordinary services below |
| [CameraCapabilities.swift](CameraCapabilities.swift) | Camera interface, capture argument ranges, lens types, receipts and failures |
| [CameraPerceptionCommands.swift](Preview/CameraPerceptionCommands.swift) | Background vision and tracking commands openVision, closeVision, retryVision and flipVision, published directly under Camera |
| [CameraCoordinator.swift](CameraCoordinator.swift) | Coordinator for capture, resource leases, previews, pose and public facts |
| [CameraExecutionEndpoint.swift](CameraExecutionEndpoint.swift) | Live invocation admission and typed receipts |
| [CameraInteractionWorkflow.swift](Capture/CameraInteractionWorkflow.swift) | Single-slot UI submission, busy state and actual errors |
| [CameraActionApp.swift](CameraActionApp.swift) | Bindings for camera and album functions |
| [CameraRecordingSession.swift](Capture/CameraRecordingSession.swift) | Recording startup, completion and disposition, with native configuration and rollback shared with settings |
| [CameraPhotoSession.swift](Capture/CameraPhotoSession.swift) | Photo capture and disposition tasks, preview identity, presentation acknowledgment and feedback scopes |
| [CameraPreviewStore.swift](Preview/CameraPreviewStore.swift) | Original image catalog, shared image selection and batch save |
| [CameraRuntimePorts.swift](CameraRuntimePorts.swift) | Injected resource arbitration interface and runtime dependencies; perception connections are supplied by App composition |
| [CameraStorageFactory.swift](Media/CameraStorageFactory.swift) | Repository injection and photo retention policy selection |
| [CameraCaptureWorkflow.swift](Capture/CameraCaptureWorkflow.swift) | Capture uses the generated Camera open request. PhotoDispositionWorkflow preserves committed saves alongside cue failures. Recording reuses the canonical open Action, stops on preparation failure and returns the actual recording receipt. |
| [CameraCaptureCommands.swift](Capture/CameraCaptureCommands.swift) | Argument validation, capability calls and completion values |
| [CameraVideoCommands.swift](Capture/CameraVideoCommands.swift) | Recording, disposition, video State schema and bounded frame selection |
| [PhotoAlbumService.swift](Media/PhotoAlbumService.swift) | Private album request binding and service |

### State, completion and cleanup

CameraCoordinator owns native demand/leases; CameraPhotoSession joins capture and display feedback and uses the generated Avatar playCue request for save feedback. CameraPreviewStore owns temporary bytes/selections/disposition. Persistent album storage is bounded to 1,024 files and 2 GiB and cannot evict collected media. Background joins native work without deleting shared previews.

### Interface and completion

The following capture and preview commands belong to `Camera`. `Camera.savePhoto` validates the exact preview ID before it invokes the camera service. Album admission is described below.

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
| loadPreviewImage | previewID or previewIDs JSON array | Appends one image or atomically replaces the selection with a nonempty array of unique cached images. Returns current metadata, 30 seconds |
| unloadPreviewImage | previewID | Removes an image from shared State. Void/completed, 30 seconds |

The generated takePhoto adapter decodes the optional integer delay and injects the original invocation. Capture validates the supported delay range before accessing the camera. All entries reject unknown parameters. Single-photo disposition requires an exact previewID, at most 64 bytes. Native work owns cancellation/cleanup; committed saves are not undone by presentation failure.

### Data flow and failures

Functions encode receipts after the endpoint returns. The completed operation supplies close’s enabled value and flip’s facing value. Preview pixels travel in typed State attachments. Selection is shared across invocations for the lifetime of the Camera cache. Actions.Web owns the current web screenshot and its read interface.

The countdown occupies the Camera lane until capture finishes. Agent interruption cancels and joins the owning task.

Disposition works by cached preview identity, including non-displayed images. Save returns a durable mediaID and optional feedback issues; repeated committed saves return alreadySaved. Batch save snapshots all pending entries in the open Camera cache and holds the same single disposition slot across the operation. Per-photo errors leave pending originals and return alongside successful media IDs. Retrying the batch writes only remaining pending photos. One feedback cue follows a batch that committed at least one photo.

open independently opens, restores or focuses the window and waits for preview readiness. takePhoto requires an open, visible camera with capture permission and lensOwner=capture both at entry and after the countdown. Minimized and occluded windows reject capture. Switching to photo mode preserves zoom, flash, countdown and duration, and a failed configuration joins rollback. An optional delaySeconds overrides the current countdown for one shot. Omission uses the current setting and zero captures immediately. openCamera and takePhoto can run in the same response in Camera Channel FIFO order without an intervening ReAct step. takePhoto returns the final photo JSON. The queue advances after an individual Action fails, and capture rechecks its prerequisites and fails explicitly. startRecording composes the canonical open Action. Preparation failure marks recording notStarted, and successful subreports preserve the final recording JSON.

CameraCoordinator owns the capture and lease worker. It reuses one local execution handle for the capture resource regardless of the requesting interaction. It merges updates with current settings within its exclusive section before invoking native configuration and rollback. An empty update performs no hardware writes. Typed failures report permission denial, busy or disabled state, background state and unavailable photos. Endpoint state and receipts provide evidence of partial effects.

[Actions design](../../README.md) · [Shared function contracts](../../Support/Contracts/README.md)

### Album collection

savePhoto collects the original in the app album. The album service owns paging, originals, thumbnails and mutation admission. Export to Photos uses a separate operation.

### Album execution and request attachments

PhotoAlbumService uses MediaStore for paging, reads, import and deletion, and injected platform capabilities for export. PhotoAlbumInvocation binds a UI-owned typed request and private result slot to the root session and request ID, and rejects duplicate execution. Agents validates role and Task permission. VisionPerception dispatches Camera.performAlbum directly for the album UI. Calls supply an empty parameter dictionary and carry media through attachments.

The service admits up to two active original reads, four thumbnail reads and one mutation. Overlapping mutations report busy. VisionPerception handles ordinary requests serially, which can reduce UI read concurrency. Batch import validates and saves at most 20 images individually, preserving successes and reporting each failure. Requests have a 120-second deadline and join cancellation at root stop. Photos export waits for native completion after submission. Completed copies survive cancellation. Retries require a new request.

Worker tasks use bounded Image I/O downsampling for thumbnails and store originals separately. App-owned preview State, app collection and system copies are independent facts.

A deletion receipt distinguishes logical deletion from file cleanup. The UI removes the item after logical commit, reports cleanup failure and preserves recovery state.

### Container context

CameraCoordinator.stateSnapshot reports capture and vision intent, lens control ownership, work and permission conditions, and photo facts. PlatformKit publishes native running, phase, facing and photo dimensions through platform.vision.camera. Both reads are passive.

### Execution ownership and lifecycle

ActionsContainer retains the camera and native cleanup. CameraExecutionEndpoint requires a live Actions invocation. No voice connection is required to authorize camera controls. The generated open step of a recording uses a bounded child invocation. It rechecks the parent lifetime and grant at the endpoint without obtaining its private State access. CameraInteractionWorkflow is an Actions-owned UI request facade with one worker; shutdown closes admission, cancels and joins it. CaptureActivityEvent remains a camera-owned event. App supplies resource/perception collaboration through neutral ports. Album attachments use the generic per-request slot; Agents authorizes the caller before Tool execution.

### Passive inspection

ActionsBusinessAssembly only includes an already-created camera owner; the absent owner is an explicit uncreated node. Inspection does not evaluate lazy camera/cue construction. Business holds enabled/perceptionEnabled/lensOwner, photo activity, permission requirements, displayed/saved identity and local failure. Vision connection, foreground and worker existence are Runtime. No native running/facing mirror is published by Actions.

Preview frame adaptation forwards the native optional portrait sensor reference into CameraVideoFrame without changing gravity-upright capture dimensions, pose coordinates or JPEG orientation. UI owns scene orientation and final preview/skeleton/gaze projection; Actions does not query interface geometry or reorient inference input.

CameraResourceAccess.isSettled asks whether resource handoff has reached a stable holding; a new stable lease can satisfy it. It does not imply that the resource is unowned. The Actions Shell owns the holding interpretation through the App protocol adapter.

### Camera window lifecycle

CameraCoordinator implements WindowContentLifecycle using the root WindowState injected by ActionsBusinessAssembly. Camera.open presents/restores the unique Camera window then awaits native capture and an admitted fresh preview frame through CameraPresenting.waitForPhotoCaptureRotation; it completes without a business value. Window commands obtain the camera window identity from ui.windows. Failure keeps the window and existing camera failure/retry interface. Photo opening never enables the independent Face visual/following branch. Camera.openVision enables only that branch.

Minimize rejects conflicting photo work and hides rendering, retaining the photo branch and its capture demand. Restore mounts before confirming readiness. The shared capture composition restores a minimized window and awaits native readiness before photo/video work. Camera.close joins recording completion, discards any unsaved clip and clears both preview States. The window button offers save/discard/cancel for pending video. Photo and visual demand are independent: a healthy existing capture/lease is reused when adding or removing either branch. Only zero demand releases the lease and joins native stop. Background clears both demands and joins pose/preview/photo cleanup; foreground does not restart solely because a window exists.

The preview worker feeds one immutable display frame shared by both surfaces. A separate pose task exists only for visual demand. Enabling/disabling pose joins only that task, without cancelling preview or restarting hardware. Native lens changes invalidate old pose/gaze and join the perception/tracking scope before renewing frames; old mechanical targets cannot survive that scope. Model failure preserves preview. Photo and video modes share this graph; video installs a movie output without removing the preview source.

Lens control is admitted by the same UI presentation projection used by buttons: the visible expanded Camera window takes priority; minimized/closed/fully covered camera windows yield to enabled visible Face vision. Other windows never acquire control. No visible camera surface means no holder. Camera.flip and Camera.flipVision have fixed sources; caller parameters cannot choose a more privileged source. Native switching stays in CameraCapturing. Requested facing is distinct from displayed actual facing and is published only after successful native completion.

Window lifecycle begin/end gates lens requests across real presentation completion. Beginning a transition joins an admitted native worker; closing rejects a busy photo session, while minimize/open/settings keep their explicit busy checks. At most one demand mutation and one native worker are admitted; excess requests fail rather than queue. Cancellation/background invalidates capture revision and UI generation. Presentation does not acknowledge photo success.

CameraInteractionWorkflow maps typed UI intent through VisionPerception into fixed Camera Tools for capture, video and perception. No UI callback directly starts/stops/switches native capture.

System permission prompts can invalidate the active scene's request generation. The interaction facade reports cancelled/stale/unavailable requests as explicit retry guidance, preserves committed photo saves, and never exposes UI request enum codes as user-facing errors. It does not automatically replay the interrupted operation.

#### Shared capture and photo completion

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

### Capture settings and recording

[CameraCaptureLimits](CameraCapabilities.swift) defines the Actions ranges for photo countdown (0–30 whole seconds), recording duration (1–600 whole seconds) and zoom (1–6×). Action declarations format their numeric constraints from those ranges. Argument decoding, complete settings validation, the capture override and countdown, and recording startup each validate at their own entry point. PlatformKit enforces native recording and device-specific zoom limits. UI owns the presented choices.

Camera.configure applies supplied mode, countdown, flash, zoom and recording duration updates. Validation is pure; native capability checks remain in CameraCapturing. Failed mode/settings changes join rollback before reporting failure. Settings and supportedFlash/maximumZoom are exposed by Camera.presentation. CameraCountdown uses monotonic absolute deadlines inside photoTask; cancellation/background prevents the subsequent shutter and clears the display.

Camera.startRecording returns the recording ID at native startup and releases its scheduled slot. The recording session keeps the camera until finalization. Camera.takePhoto reports resourceBusy while recording. Camera.stopRecording joins finalization and returns the ready clip for saveVideo or ignoreVideo.

The coordinator recording primitive consumes the ready Camera surface supplied by the Action composition and accepts either photo or video mode. Optional durationSeconds (1–600 seconds) overrides the current limit. Omission preserves the current setting, which starts at 600 seconds. Within the owned startup task it prepares video mode and flash=off, preserving lens, zoom and photo delay. Already matching video settings skip configuration. CameraCaptureConfiguration in CameraRecordingSession.swift is shared with configureCapture and photo-mode preparation: native mode/settings changes finish before presentation commits; failure/cancellation joins rollback and retains both original and cleanup failures. Pending photo/video blocks startup. Coordinator holds its mutation gate through preparation and didStart; microphone handoff follows successful configuration. Window opening belongs to the preceding canonical open step; the recording primitive never disposes of media.

CameraRecordingSession owns one start task, one joined completion and at most one pending clip; no page owns them. It joins listening pause and full native audio-owner release before native start, and waits for native audio release and temporary file validation and frame sampling before attempting to resume the original valid listening generation. Failed startup releases the hold. Minimize preserves recording and presents a generic activity label; recording blocks both surfaces' lens controls. Native close joins stop and asks whether to save, ignore or cancel. Explicit Camera.close joins stop and discards unsaved media. Background synchronously invalidates the recording’s listening-resume permit, joins stop/finalization, retains the clip for later decisions and never automatically reopens capture/listening, even after a quick foreground return. Window transitions reject startup/finalization/disposition conflicts.

Camera owns one original temporary movie up to 600 seconds and 512 MiB. Stop returns a ready recording ID. Only saveVideo imports the original into the App album and returns a media ID. Cleanup follows commit. Retry reuses a committed ID even after a cleanup error. Ignore deletes the unsaved source. Validation failures retain the source for retry or discard. A finalized clip allows photos but requires disposition before another recording.

Camera.video is null until finalization. Its shared value describes the entire recording with recording ID, MIME type, bytes, oriented dimensions, duration, nominal frame rate when available, audio presence, capture time, stop reason and optional saved media ID. The visualInput field explains that only sampled stills are supplied. sampledFrames pairs each image ID with its actual time in seconds. The prompt carries the same recording ID and time in each attachment description. Neither continuous video nor audio enters the request.

CameraFrameSelection distributes 4–24 candidate times across the clip at roughly two per second. [NativeAlbumMovie](../../../PlatformKit/Vision/README.md) returns ordered JPEG candidates and RGB grids. Start with the first decoded frame. For each remaining frame, find its minimum mean absolute RGB difference and minimum time distance from the chosen set, normalized by channel range and clip duration respectively. Exclude differences below 0.035 and maximize 70% visual difference plus 30% temporal distance. Stop at four or when no candidate remains. Return chronological stills. If none decode, expose the failure with the metadata and preserve save and discard. Repeated reads reuse cached samples. Saving preserves these samples. Ignore, close, shutdown and successful replacement clear them. Agents apply their request-wide image budget separately.

PhotoAlbumService routes video thumbnails through NativeAlbumMovie and returns validated local URLs for playback/export; it never loads a whole movie into Data. Native export uses VisionContainer's root-owned joined import slot. Image/model reads retain image-only budgets. The same album supports collection, playback, export and deletion; duration is derived from the native asset rather than a new SQL schema.

Photo capture freezes presentation.snapshot.photoCaptureRotation after countdown/readiness checks, immediately before the native shutter. Recording freezes the same window-derived angle after audio handoff and before beginRecording. Missing live geometry rejects unavailable; gravity-only rotation and Face orientation do not override the photo window. Native JPEG metadata and movie transforms remain authoritative for thumbnail, playback and storage; Actions does not rotate or crop encoded media after capture.

CameraActivityState owns countdown, occupancy and recording transitions on the main actor. Camera commands update that owner, which projects changes into the window and the dedicated Camera Island slot. Camera.presentation reads the same owner alongside UI visibility and selected preview. Camera.hardware reads PlatformKit telemetry. Camera.execution.recordingBlocksPhoto uses the recording session’s actual photo admission guard, including audio release and completion. Camera.presentation.busy describes command activity; recordingPhase distinguishes recording from idle. Camera hides its slot in the background and restores current activity on foreground return. Camera owns native transactions, window changes and cues. Tapping the Live Activity opens the current app page. Recording stop and save route from UICameraContainer through VisionPerception to Camera Tools. CameraRecordingSession assigns recording_N when recording begins and uses the native movie ID for hardware stop and completion. Stop, save and ignore take the same recording_N. Video receipts use the public media reference with a .mov suffix as their display name.

Opening and native session running are not interchangeable with capture geometry readiness. The explicit open Action (also used internally by startRecording) awaits fresh preview geometry before completing. PhotoSession rechecks after the countdown; RecordingSession rechecks after mode configuration and microphone handoff. Both revalidate foreground/cancellation after the wait before calling Foundation. Missing initial frames wait for admission rather than immediately returning unavailable; a bounded timeout or root invalidation fails the current Action and never fabricates a capture result. The UI owns frame waiting only; Actions retains device/lifecycle authority.

CameraCoordinator supplies UI.WindowIcon.emoji("📷") when it creates the Camera window. The UI Window component owns icon validation and card sizing.

### Shared previews, State and gallery

CameraPreviewStore owns originals, visible preview images and save metadata directly in Actions memory. Preview identities increase monotonically across window reopenings, and the native gallery retains its existing 20-original FIFO policy. This is app lifetime management; the State returns every image it currently holds without a five-image or per-Agent selection cap. Closing clears all originals, image attachments, reservations and catalog facts after joined save work. No Agent identity, session token, resource binding or conversation-reset callback is involved in reading these images.

Capture publishes the original bytes, their MIME type and dimensions directly into Camera.preview. There is no model-image preparation/compression step. A single-image load appends to the shared visible set, an array load replaces that set, and unload removes an image. These operations update the shared visible image array while retaining originals for gallery browsing or later save. Every Agent that loads the node observes the same current images. Background and minimization do not hide the shared preview State; closing the camera clears it. Background Vision does not retain photos on Camera's behalf.

Explicit save imports an original into MediaStore, records the returned media ID and preserves the current selection. The original stays cached until FIFO removal or close. Repeated saves return the committed media ID without importing a second copy. Batch save preserves individual failures and completed saves. Publishing or reading preview State never persists photos. Save feedback cannot undo a committed result.

The native gallery uses typed metadata and a generation reference for UI presentation only. Its image read does not authorize by that reference. Camera close still handles pending video disposition and presentation cleanup before releasing the capture owner. Photo/video capture, native resource leases, countdown cancellation and scene generation checks keep their existing execution semantics.

History prompt images come from request logs, independently of current preview State. Model-specific image encoding and request limits belong to Agent/provider adapters.

Camera runtime ports carry PlatformKit.MediaSignalListener<CameraFrame> from native capture. Camera execution retains hardware authority; perception consumers own listener iteration, detachment and joined processing. Returning a preview handle confirms native capture admission, while photo/video calls retain their existing terminal completion semantics.

Camera.showPose delegates to the Camera App’s pose presenter. UIActionApp does not register camera presentation.

### Public State observations

Camera.presentation projects retained controls, recording and lens presentation. Camera.hardware reads existing native camera telemetry without creating a camera. Camera.execution retains capture foreground/worker/vision-connection observations and explicit camera problems. Preview images remain Camera.preview raw image State. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

### Perception implementation

CameraPerception controls background visual demand. PoseDisplay sends camera-owned pose overlays through CameraPosePresenter. Gaze commands belong to the Avatar App. The receiving endpoint checks frame identity, session and sequence. Camera preview can continue when pose inference fails.

[PoseOverlayPayload](Preview/PoseOverlayPayload.swift) encodes overlays for [Vision](../Vision/README.md). CameraPosePresenter unwraps the matching opaque frame handle. PoseOverlay encodes each joint as three integers. Coordinates use ten-thousandths of the image dimensions and confidence uses thousandths. The action validates rotation, timestamp, payload size and the 17 joints per detected person. An empty people array clears the overlay. Timing statistics describe inference and queueing before the renderer receives the result.

[PoseDisplay.showPose](Preview/PoseDisplayCommands.swift) accepts at most 3,000 UTF-8 bytes and six people. Rotation must be a quarter-turn index from 0 to 3. Each coordinate must be within −10,000 to 20,000 and each confidence within 0 to 1,000. A malformed joint or invalid timing statistic rejects the entire update before presentation.
