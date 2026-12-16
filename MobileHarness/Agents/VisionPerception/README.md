# Camera requests and visual perception

[Resources/VisionPerception.bundle](Resources/VisionPerception.bundle/) contains role configuration and localized descriptions. [Input](Input/) selects camera requests and receives paired semantic observations from [Vision](../../Actions/Tree/Vision/README.md). [Workflow](Workflow/) owns capture transactions. [Output](Output/) dispatches authorized requests.

```mermaid
flowchart LR
    Request["Camera request"] --> Tx["Camera transaction"] --> Tool["Authorized Tool"]
    Vision["Vision session"] --> Pair["VisionEventInput"]
    Pair --> Overlay["Camera and Avatar Tools"]
    Pair --> Signal["Gateway pose publication"]
```

CameraCaptureWorkflow maps each validated intent to its generated Camera request and preserves its incoming call ID through node.call. Saving a photo requires its preview ID. VisionPerception dispatches Tools through the Actions execution adapter and processes their correlated completions. Fixed tasks arrive on `agent.task.v1` and report through `agent.task.events.v1`. The role publishes `perception.vision.pose.v1`, including image geometry, capture sequence and COCO-17 joints.

<a id="输入订阅与输出契约"></a>
## Pose and presentation contracts

[VisionAgentSession](VisionAgentSession.swift) brackets capture with personPose opened and closed, joins scoped output and reports health. [VisionEventInput](Input/VisionEventInput.swift) correlates each accepted observation with the original capture deadline, sequence and an opaque presentation handle. Only Camera can read the frame. Public observers can subscribe independently through [Pose](../../Actions/Tree/Vision/Pose/README.md) and [Gaze](../../Actions/Tree/Vision/Gaze/README.md).

`perception.vision.pose.v1` on channel `perception.vision.pose` permits up to 300 people, each exactly 17 COCO joints, upright/unmirrored pixel coordinates, finite x/y (possibly outside frame), confidence 0–1, sequence/time/rotation and dimensions 1–4096. Encoded limit is 256 KiB, validity one second capped by parent. Empty people is an observed empty frame. One independent publisher retains one latest pending pose. Local presentation continues if a subscriber rejects delivery.

The bound role consumer calls `Camera.showPose` and `Avatar.moveEyes` through the direct execution adapter, and the session consumes the returned completions. The session records non-cancellation failures for media presentation health.

OutputMailbox has 18 total slots shared by discrete output and the overlay/gaze/pose-publication replacement keys; there is no per-kind reservation. Same-key state replaces its pending predecessor with counted coalescing. New entries at full capacity reject explicitly; accepted discrete entries are never replaced. Evidence retains 256 summaries. The role joins its independent latest publication worker and closes receipts on stop.

## Execution ownership and lifecycle

VisionAgentSession publishes health notices on the owning actor. Pose and gaze effects still use the authenticated execution port.

Camera/device execution and CameraInteractionWorkflow belong to ActionsContainer. VisionPerception receives narrow App-bound access interfaces and UI-owned controls, owns camera authorization and cancels its execution scopes explicitly. Private album attachments validate request/session independently of role permission.

## Private context

CameraRequestContext derives phase from the scoped request ledger, work transitions and photo ownership. Only the requester tracks user interactions.

[CameraRequestContext](Workflow/CameraRequestContext.swift) retains request identity, photo ownership and fixed-task evidence for [camera requests](Workflow/CameraRequestExecution.swift). VisionPublicationContext stores only bounded outgoing evidence. Frame ordering and inference lifetime stay in Actions. Camera and Album own the reflected business State. VisionPerception consumes user shutter and album requests. Camera manages the camera Island independently of this role’s lifecycle.

The fixed camera input workflow includes takePhoto for the window shutter. Its authorized Tool is Camera.takePhoto, sharing the existing capture/receipt/ownership pipeline. Camera window management is handled by ApplicationControl; VisionPerception retains camera and album business requests.

Typed camera intent also includes perceptionOpen/perceptionClose/perceptionFlip/perceptionRetry, mapped to fixed Camera.openVision, Camera.closeVision, Camera.flipVision, and Camera.retryVision calls. The same bounded request workflow and execution identity checks apply. The vision capture scope is independent of the photo window. Its closure retires that generation in Actions. Root model requirements include vision only while background visual demand is enabled.

## Capture enhancement requests

CameraInput maps to a bounded CameraCaptureIntent. The role validates camera settings and canonical recording_N references before direct Tool calls. Start acknowledges native startup. Stop uses the returned ID and joins finalization.
