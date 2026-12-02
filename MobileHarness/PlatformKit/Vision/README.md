# Platform Camera and Photo I/O


Acquire camera preview, transport immutable native frames, capture bounded JPEG or audio/video files and export bounded media resources into Photos.

## Ownership and boundaries

Photo capture uses AVCapturePhotoOutput's built-in shutter sound with its default suppression disabled. No synthetic sound is layered over it; audibility remains subject to system sound/silent settings. The shared audio setup permits system sounds during microphone recording. This is not an assertion that a particular device produced audible feedback. See Apple's [recording sound policy](https://developer.apple.com/documentation/avfaudio/avaudiosession/setallowhapticsandsystemsoundsduringrecording(_:)).

AppleCamera owns AVCaptureSession mutation on its actor. Actions owns foreground capture demand and failure policy; UI owns display projection. This directory performs no model inference or pose policy. Movie audio uses the same native graph and the PlatformKit audio owner fence.

## External relationships and data flow

Runtime arrows show data or capability calls; dashed arrows show injection.

```mermaid
flowchart LR
 Actions -->|start, switch, capture, stop| Camera[AppleCamera]
 Camera <--> Native[AVFoundation camera]
 Camera -->|preview source| Actions
 Camera -->|read-only newest frames| Vision[VisionPerception]
 Actions --> Photos[ApplePhotoLibrary]
 Photos -->|add-only authorization and joined import| Library[System Photos]
```

## Graph and preview

The graph has one front/back wide-angle input and bounded preview video. Photo mode uses the photo preset and JPEG output; video mode uses1080p and AVCaptureMovieFileOutput. Mode changes remove the alternate capture output, validate canAddOutput/hardwareCost and roll back on failure. Microphone input exists only during recording. Application audio-session auto-configuration stays disabled. CameraCaptureOrientation supplies gravity-upright observation metadata independently of UI; photo/movie calls supply their frozen output rotation. UI owns image/pose crop and mirroring in the same render pass.

A healthy `switchCamera(facing:)` replaces only the input inside begin/commit configuration, restores the old input on admission failure, drains/renews the frame stream and reapplies unmirrored sensor settings. It does not restart the session. Permission, running state and no photo/recording/preparation in flight are required. Stop closes frames; interruption/error notifications use newest-one status storage.

## Frame contract

Serial AVCaptureVideoDataOutput discards late frames. `CameraFrame` retains private read-only BGRA pixels, upright dimensions, rotation quarter-turn, sequence, media time, monotonic callback instant and a 64×64 gray sample. Consumers use synchronous `withPixelBuffer`; pointers must not escape or mutate storage. The unchecked Sendable wrapper protects lifetime, not arbitrary mutation.

The capacity-one newest stream replaces obsolete observations. A mutex fences stream generation; cancellation affects only its matching generation, and replacement drains the delegate queue. Frames beyond 4096 per side or 4194304 pixels fail. `CameraGraySampler` samples through inverse rotation directly from native pixels, without full-frame rotation/resize or a task per frame. Callback-to-result latency excludes sensor exposure latency.

## Photo lifecycle

One active photo operation owns native capture and any required encoding. The native delegate has a ten-second terminal bound; processing and terminal errors retain their original error identity, and only the terminal callback resumes the caller. Cancellation checks occur again before native request. Native callbacks are joined before delegate release; old callbacks cannot complete a new photo. After native completion, a JPEG within 4 MiB is returned unchanged. A larger JPEG is accepted only up to 32 MiB, 4096 per side and 16777216 pixels, then prepared through the same bounded Image I/O encoder to at most 4 MiB. This is one shutter operation; there is no retry capture. Oversized preparation normalizes EXIF orientation without cropping, trying quality adjustments before reducing dimensions. Unchanged originals retain metadata; re-encoded images retain the displayed image but do not copy source metadata. The encoding worker stays inside photoTask and is cancelled and joined. The native capture deadline does not stop a completed capture during encoding; cancellation in that phase does not stop shared preview. Explicit stopAndWait still stops the device and joins the entire operation.

`ApplePhotoLibrary.savePhoto` validates JPEG/HEIC/PNG up to 32 MiB/100 million pixels, then performs add-only authorization and PHAsset creation with the actual file format. `saveJPEG` retains its 4 MiB compatibility bound. It checks cancellation before authorization and commit. Once issued, import is joined and cannot be rolled back by caller cancellation. It returns technical permission/image failures; photo selection/export receipts belong to Actions.

Foreground camera, native preview/frame transport, healthy input switch, JPEG capture and Photos import.

## Related design

[Parent design](../README.md)

## Native image compression

NativeImageCompression.swift exposes async jpeg(from:limits:) and caller-owned dimension/pixel/byte limits. Image I/O creates a transformed thumbnail directly from encoded data with source caching disabled, then encodes JPEG from the reduced CGImage. This avoids a full-size UIImage decode/redraw and keeps output oriented, aspect-preserving and unscaled above source size. One detached task runs outside MainActor; cancellation is checked before/after native work and between bounded attempts, and the parent always joins it. There is no queue or persistent cache.

Input is one JPEG/PNG with explicit InputLimits: the default remains 4 MiB, 65535 per side and 268435456 pixels; explicit requests may admit at most 32 MiB and tighten the dimension/pixel limits. Camera uses 32 MiB, 4096 per side and 16777216 pixels for its native encoded output only; other callers retain their existing input budgets. Upright JPEG data already within all budgets is reused without decoding/re-encoding; output uses at most four descending thumbnail sizes and three quality attempts per size (initial quality then bounded lower qualities). Native failures and exhausted byte budgets throw; preparation errors never fall back to oversized/untransformed originals. Each attempt releases intermediate allocations through autoreleasepool. Pixels/bytes must satisfy the caller budget. Original input Data is immutable and never written.

[Apple memory guidance](https://developer.apple.com/documentation/xcode/making-changes-to-reduce-memory-use) recommends Image I/O transforms to minimize image memory impact; [thumbnail API](https://developer.apple.com/documentation/imageio/cgimagesourcecreatethumbnailatindex(_:_:_:)) supports bounded native downsampling/orientation, and [destination API](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/ImageIOGuide/ikpg_dest/ikpg_dest.html) supports JPEG quality selection. No claim that JPEG encoding always runs on a GPU or is the fastest on every device; native latency/quality acceptance remains separate.

CameraVisionRestartWorkflow retains one pending intent, a transition worker and the active task. A replacement cancels and joins old work before starting the latest intent. Stop clears the pending value and joins cleanup.

Physical camera/permission/latency evidence is tracked in [validation history](../../../docs/validation/Validation-History.md). Background capture is not offered.

## Camera capability injection

CameraCapturing defines native operations and errors. AppleCamera implements permission checks, frame subscriptions, start, stop, switching, capture, status and orientation.

## Direct container contract

Native data/observation capabilities remain independent of business and transport modules. Capture control stays with execution owners; read-only observation never requests permission or opens a device. Current cross-module ownership is defined by the [overall design](../../README.md).

## Photo library export

The native export path validates format and dimensions, requests add-only Photos access and waits for the system completion callback. Photo inputs support JPEG, HEIC and PNG with bounds of 32 MiB and 100 million pixels.

## Passive native authorization facts

NativeVisionAuthorization queries camera and Photos add-only/read-write statuses without requesting permission, starting a camera or presenting a picker. PlatformContainer collects these with the other permission facts at start, permission-operation completion and foreground resume. VisionContainer and the native State port read that shared resident sample; they do not query authorization while serializing State. Denied/restricted/notDetermined/limited are observed values; they do not become a business execution grant. Each actual camera/photo operation continues to enforce current platform permissions under its own lifecycle.

## Passive state observation

The owning stateSnapshot entry point reads current local business/capability values and runtime admission/work facts in the owner's isolation domain. It performs no action, acquisition or device activation. The module root composes the explicitly selected fields; unknown diagnostic coverage is not healthy evidence. Domain-specific completion and failure contracts above remain authoritative.

State classifies authorization as Business; camera allocation, import task existence and admission as Runtime.

Permission State projections read cached observations only. Unavailable owner scope remains unknown; an admitted cached-source/schema failure propagates through the standard throwing snapshot method instead of being converted to unknown.

## Capture and preview orientation

CameraFrame.rotation/width/height and gray64 describe the gravity-upright observation used by perception. Photo and movie output connections take the caller’s frozen rotation, validated as finite and natively supported. The application uses the active window preview angle at shutter/recording start, so a gravity change alone cannot rotate the result away from that view. AVFoundation records orientation through photo metadata or movie track transforms; consumers respect those native values. During native camera graph configuration on iOS 27, RotationCoordinator.videoRotationAngleRelative(toDeviceOrientation: .portrait) supplies a separate sensor-to-portrait quarter-turn reference, published as optional CameraFrame.portraitRotation alongside the existing immutable frame. The reference is captured under the same frame-state mutex/generation as rotation, never inferred from the device's current physical pose. This avoids treating gravity-level capture as fixed-interface preview geometry. Lens changes bind the new camera reference before starting the replacement stream. Older SDK clients without the static API publish nil and retain their original upright-frame contract; the complete app requires iOS 27. No pixel copy, capture connection rotation, second stream or per-frame Task is added. UI owns the interface-to-preview transform.

## Native geometry and authoritative Camera facts

AppleCamera configures unrotated, unmirrored video and explicitly enables native preview-sized buffers after disabling automatic buffer-size configuration. It requests BGRA without custom width/height keys: AVFoundation owns preview downscaling and its active-format/orientation constraints. It reads the resulting native preview and source dimensions after configuration, using dynamicDimensions for formats supporting dynamic aspect ratio and formatDescription otherwise; CameraOutputDimensions requires positive dimensions, matching source aspect up to the native output’s quarter-turn orientation, at most 4096 per preview side and 4194304 preview pixels. Photo dimensions select the smallest supported size with that aspect and no side above 4096. Missing dimensions, incompatible aspect or exceeded budgets fail configuration explicitly. Start and healthy lens switch use the same configuration path. Preview stabilization is disabled to avoid a video-only field-of-view crop. JPEG uses the selected maxPhotoDimensions, native capture rotation and front-lens mirroring, retaining the 4 MiB output limit. Video mode validates its preview against the active video dimensions; it does not configure a photo output. No full-resolution continuous BGRA or synthetic image stretching is used.

CameraHardwareSnapshot is resident native state protected by a mutex. Graph operations and native interruption/error callbacks update phase, actual running, actual input facing and selected photo dimensions. VisionContainer.cameraStateSnapshot projects this into platform.vision.camera without creating AppleCamera, querying hardware or performing effects. An uncreated camera is stopped with unknown facing/dimensions. platform.vision indexes the child; PlatformContainer registers its exact reader. UI/Actions intent does not determine these facts.

One capture receiver broadcasts immutable frames to independent read-only subscribers, while the primary stream feeds presentation. Stopping a subscriber does not stop the device; only explicit native control does. Business demand and lens priority remain outside this module.

Photo settings request native JPEG quality 0.85 using AVVideoCompressionPropertiesKey/AVVideoQualityKey, as supported by the SDK's AVCapturePhotoSettings format contract. The 4 MiB returned-image bound remains strict. Native codec quality is not a byte-size guarantee, so cameraPhotoJPEG performs bounded preparation when the native image exceeds that bound; invalid input or exhausted encoding budgets fail explicitly.

The native preview configuration follows [Apple preview-buffer documentation](https://developer.apple.com/documentation/avfoundation/avcapturevideodataoutput/deliverspreviewsizedoutputbuffers) and [videoSettings constraints](https://developer.apple.com/documentation/avfoundation/avcapturevideodataoutput/videosettings). Invalid custom width/height can throw an Objective-C exception outside Swift error handling; the capability does not pass those keys. Frame admission independently enforces the same preview pixel budget.

In -direct-input-diagnostics mode, photo callbacks report processing/terminal error domains and codes, dimensions, and input/output byte counts only. Photos are never written or logged by this diagnostic path.

## Settings, movies and native audio ownership

photoConfiguration reads actual device zoom, maximumZoom capped at6, and supportedFlashModes. configurePhoto checks finite/ranged zoom and actual flash support before locking the device. Photos use native flash/shutter behavior; video mode supports flash=off. Lens replacement resets flash and reports the new device zoom capabilities.

beginRecording(durationSeconds:rotation:) accepts the frozen output angle, requests microphone authorization, rechecks cancellation/root/camera epoch, reserves AudioContainer's camera owner and installs audio input on the same AVCaptureSession. It retains one delegate until native terminal completion. didStart is the start receipt; didFinish is the file receipt. Usable native limit/interruption results retain stopReason; unusable errors preserve original error identity and remove failed output. Limits are600 seconds,512MiB and64MiB free disk reserve. Native rotation/front mirroring and disabled stabilization match preview geometry; no second video session is opened. Cancellation requests native stop and joins the delegate; stopAndWait joins photo and recording work. There is no synthetic success timer.

Native terminal cleanup removes the microphone input and releases its audio scope before returning the movie. Hardware facts publish actual recording and zoom; photo dimensions are unknown in video mode. Actions owns recording intent, listening policy and final disposition. Temporary .mov files use the OS temporary area and do not imply cross-process window/session recovery.

NativeAlbumMovie validates a bounded local asset, duration up to605 seconds and dimensions up to4096, and creates a320px JPEG thumbnail up to1MiB. ApplePhotoLibrary.saveVideo uses add-only permission and file-backed PHAsset resource creation; it joins the actual Photos transaction. VisionContainer serializes image/video imports in one root-owned cancellable task; submitted imports are joined before shutdown.

Output orientation follows Apple’s [RotationCoordinator capture contract](https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator/videorotationangleforhorizonlevelcapture): the output connection owns native photo metadata/movie transform. Preview geometry and gravity-level perception remain separate inputs; Actions chooses the requested output angle.

CameraCapturing.start/switchCamera and CameraFrameObserving.listenFrames return MediaSignalListener<CameraFrame>. The native latest-frame source owns buffering; the handle adds no forwarding task or frame copy. Explicit cancellation detaches the matching preview/subscription generation and joins its source cleanup without stopping unrelated camera observers. The execution owner separately owns capture stop and joins the consuming task.
