# Camera presentation

UICameraContainer owns the presentation state for camera frames, overlays, settings, captured photos and movies. The view submits typed requests. Actions owns capture transactions and supplies the frame and media results that the UI displays.

```mermaid
flowchart LR
    Input["Frame and capture facts"] --> Container["UICameraContainer"]
    Container --> State["CameraState"]
    State --> View["CameraConversationSurface"]
    View --> Intent["Typed control request"]
    View --> Mounted["Presentation or geometry receipt"]
```

<a id="镜头切换准入"></a>

## Frame and lens admission

Video and skeletons carry frame identity, orientation and dimensions. The renderer uses the current matching geometry, and draws live video even when no matching pose is available. GPU completion and view mounting have distinct receipts. Switching cameras or retiring a generation invalidates stale geometry.

The gallery consumes the session catalog and scoped image reads. Selection and zoom are presentation state. Eviction, saving and device cleanup remain with the capture owner.

## Direct container contract

UI-owned typed request/reply capabilities have one consumer and at most 64 outstanding requests, including accepted work. Acceptance does not complete a request. Cancellation, consumer exit, root invalidation and late replies are generation-fenced. Foundation dependencies remain empty. Current cross-module ownership is defined by the [overall design](../../README.md).

## Agent-owned UI inputs

UICameraContainer owns CameraInput requests and terminal receipts. The injected consumer listens directly; UI does not route camera events through a business adapter. Native preview and effect completion remain separate from request acceptance. Existing root/frame/photo generation fences still control presentation.

## Native validation preconditions

The macOS GPU regression creates a real hosted layer with explicit bounds and a visible test window before requesting drawables. A fully occluded WindowServer surface is a failed prerequisite, not a passed or skipped GPU result. The renderer's existing lifetime and completion contract remain unchanged; device/native evidence is tracked separately.

## Passive state observation

The owning stateSnapshot entry point reads current local business/capability values and runtime admission/work facts in the owner's isolation domain. It performs no action, acquisition or device activation. The module root composes the explicitly selected fields; unknown diagnostic coverage is not healthy evidence. Domain-specific completion and failure contracts above remain authoritative.

## Interface-based preview geometry

CameraVideoFrame retains the native portrait sensor reference independently of its gravity-upright source rotation/size. CameraPreviewBasis and CameraPreviewGeometry convert model-space joints and camera texture sampling into the actual window interface coordinates before aspect-fill and display-axis mirroring. Metal image and skeleton use the same display dimensions/crop; capture gravity changes do not swap the framing of a portrait-locked interface. Mailbox equality and mesh cache keys include source reference and interface orientation. Frames without a sensor reference preserve the supplied upright-frame geometry.

CameraFrameSurface reads UIWindowScene.effectiveGeometry.interfaceOrientation during layout/submission, without enabling interface autorotation or using physical-device gravity as UI orientation. A single coalesced view-owned task reports discrete changes outside the UIViewRepresentable update transaction; renderer replacement/detachment cancels it and epoch checks reject late reports. CameraState keeps a small source basis only when it changes, so ordinary video updates do not invalidate gaze content every frame. Existing already-mirrored attention vectors are converted to display axes, mirroring once after the rotation. Capture/source matching, 750 ms freshness, independent media expiry and joined GPU retirement retain their existing contracts; changed sensor references clear old skeletons and reject mismatched pose attachments.

## Independent camera surfaces

Both renderers retain the same immutable CameraVideoFrame; only the background passes skeleton data. Each renderer owns its native completion and its own failure surface; a failed photo renderer cannot clear shared frames or disable background rendering. Background renderer unmounts when Face is hidden or completely covered; photo renderer unmounts while minimized or fully covered. Neither unmount changes device demand.

Photo rendering uses aspect-fill across the full content surface, with a separate interface-orientation report. photoAspect derives from native frame dimensions and the sensor-to-interface transform; it drives window sizing with zero reserved controls height. The140pt translucent control band overlays live pixels. Preview crop does not change original capture dimensions. Background keeps its common video/pose/gaze geometry.

Background vision presents status, system-permission settings and explicit retry controls inside Face. These use the typed request chain without opening a photo window.

photoAspect is a retained scalar updated only when geometry changes. Root window layout observes this value rather than the per-frame video reference, so new pixels do not rebuild root window content.

## Capture settings and movie presentation

The Home Settings button opens the native navigation stack through its SwiftUI handler. Only controls inside the camera window register for model-driven coordinate activation. Window capture uses the camera's mounted preview in the App hierarchy. Photo and movie capture continue through the typed camera controls. [Presentation capture and input](../Shared/README.md#presentation-capture-and-input)

CameraSettings carries full mode/countdown/flash/zoom/duration selections plus actual capability bounds. The140pt translucent overlay offers photo/video selection, a settings menu, bounded zoom choices and one shutter/stop location. Configuration, start/stop and video disposition go through typed CameraInput; no view invokes native capture. The countdown displays the remaining seconds and disables the shutter. Recording uses startedAt for SwiftUI's timer display, a red indicator, listening-paused text and explicit stop.

CameraRecordingPresentation separates idle/starting/recording/finishing/ready/failed. Ready clips use a local URL and LocalVideoPlayer; save/ignore remains available on a retained failed clip. Busy states disable incompatible controls. Both visual surfaces disable lens switching throughout recording startup/active/finalization, including minimized recording. Window aspect follows real preview dimensions plus140pt controls and52pt chrome. Hidden content does not retain preview/player rendering; business recording continues under its domain owner.

CameraState.photoCaptureRotation and CameraPresentationSnapshot expose the current photo window’s sensor-to-interface quarter-turn angle as a read-only scalar. It combines the native portrait sensor reference with photoOrientation, independently of Face orientation and gravity. Without a fresh admitted frame/basis (less than750ms old) it is nil. CameraPresenting.waitForPhotoCaptureRotation waits on real frame admission with one bounded waiter per root, rejects overflow, and returns the current rotation. A10-second maximum deadline fails explicitly; cancellation, generation changes, root/background shutdown and photo renderer failures release the waiter, and the deadline task is cancelled and joined. Frame admission does not publish per-frame Facts. This confirms display geometry, not GPU completion. Actions awaits it after opening and again at the shutter or recording start; the UI does not reorient existing encoded media when the device moves.

CameraInput uses previewID for temporary photo disposition. savedPreviewID and savedMediaID separately identify the committed preview operation and persistent album image, including later request-completion failure. Model image loading does not switch UI. CameraInput captures previewSession before queuing; gallery metadata and scoped byte reads stay separate from model selection.

The recording timer and pending-video save/ignore overlay sit above the140-point shutter region, preserving their visibility over the full-height live preview.
