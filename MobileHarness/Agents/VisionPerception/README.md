# Camera requests and visual perception

[Resources/VisionPerception.bundle](Resources/VisionPerception.bundle/) contains the role configuration and localized public descriptions.

VisionPerception receives camera and album requests, consumes native frames and publishes visual observations. Its camera transaction issues authorized tools and checks the actual execution result. A camera or album request can run without a pose model.

[Input](Input/) selects camera requests and frames. [Workflow](Workflow/) owns capture transactions and pose inference. [Output](Output/) dispatches tools, album requests and pose presentation.

```mermaid
flowchart LR
    Request["Camera request"] --> Tx["Camera transaction"] --> Tool["Authorized tool"]
    Frame["Latest frame"] --> Model["Pose inference"]
    Model --> Overlay["Frame-matched overlay"]
    Model --> Signal["Published observation"]
```

Inference workers replace pending frames with the latest eligible input. Frame and capture identities tie pose and gaze to their source. NexArm in Actions consumes pose observations and owns person following. Suspending vision closes intake and joins workers before a replacement capture can publish results.

VisionPerception dispatches Tools through the Actions execution adapter and processes their correlated completions. Fixed tasks arrive on `agent.task.v1` and report through `agent.task.events.v1`. The role publishes `perception.vision.pose.v1`, including image geometry, capture sequence and COCO-17 joints.

<a id="输入订阅与输出契约"></a>

## Input, workers and freshness

Retain one active inference and one latest pending image. Validate session, strictly increasing sequence, nondecreasing time, geometry and expiry. ImageInput.attachment retains CameraFrame directly; conversion to ModelKit.ImageFrame happens only after cadence admission. Only CameraFrame enters media processing; there is no RGB compatibility ingress or secondary sample wrapper. Native geometry permits dimensions 1–4096 and ≤4,194,304 pixels. CameraFrame.gray64 is a fixed 4096-byte sample.

Default cadence minimum/initial/maximum is 0/100/250 ms, with 750 ms maximum observation latency. Intervals must be finite ordered values within one second; latency is in (0,1] seconds. Future/expired/too-old inputs do not start. Stale results update only latency/cost feedback and expired counters, never pose association/ROI/publication/UI. Zero interval means immediate newest-frame processing after the single active inference finishes, not guaranteed FPS.

## Image-motion evidence

FrameMotionAnalyzer compares current gray64 against the inference reference, retaining a fixed global sample and ROI union. Subtract global luminance shift and adaptive noise before accumulating excess. ROI covers current/previous people expanded by 20%; accept only meaningful point support. Global support requires 16 changed points; ROI requires at least 16 samples and three changed points. Stable low-motion evidence updates noise at 10%, constrained to 1–6.

```text
G = sum(global excess) / 4096 / (0.08 * 16)
R = sum(ROI excess) / ROI samples / (0.2 * 12)
rateScale = clamp(0.1 / max(0.05, deltaTime), 0.5, 2)
A = min(1, max(G, R) * rateScale)
u = clamp((A - 0.1) / 0.4, 0, 1)  // applied when A >= 0.1
image demand = initialInterval * (1-u) + minimumInterval * u
```

A is normalized motion evidence, not changed-pixel percentage or a user threshold. The inference reference is replaced when inference starts; merely receiving a frame does not reset it.

## Pose demand and computation budget

Retain first-six COCO-17 person snapshots and total count. Nearest-centroid one-to-one geometry avoids array-order artifacts, without identity tracking. Reliable candidates require at least four in-image points with confidence ≥0.45 and mean ≥0.6. Association gate is max(0.08, prior span×0.6), normalized by image diagonal. Count changes, failed matching, confidence drop ≥0.15, loss of ≥4 visible points or fewer than four common points request fastest detection.

Compute common-joint body-relative speed after subtracting 0.003 diagonal jitter, using span floor 0.08. Speed ≤0.08 span/s becomes stable; ≥0.35 requests fastest detection; interpolate between. After 600 ms stability request slowest cadence. Newly lost targets search fastest for 500 ms, then approach 200 ms periodic search.

Fuse the shorter image/pose/latency demand. Shortening is immediate; lengthening uses alpha=1−exp(−min(deltaTime,1)/0.5). Total latency ≥75% of freshness budget caps demand at initial interval. Cost floor applies only when inference ≥75% of budget or dominates at least half of pressured latency: inference×1.5 capped by maximumInterval. Cost growth is immediate; decline uses 80/20 smoothing; no pressure clears the floor.

```text
interval = min(maximumInterval, max(minimumInterval, demandInterval, inferenceCost))
```

Geometry/rotation changes reset gray/ROI/noise/association/stability state but retain cost feedback; new sessions reset everything. Fixed state is 4096 gray bytes, 4096 ROI entries, six person snapshots and scalar counters; there is no image history or extra inference worker.

## Pose and presentation contracts

`perception.vision.pose.v1` on channel `perception.vision.pose` permits up to 300 people, each exactly 17 COCO joints, upright/unmirrored pixel coordinates, finite x/y (possibly outside frame), confidence 0–1, sequence/time/rotation and dimensions 1–4096. Encoded limit is 256 KiB, validity one second capped by parent. Empty people is an observed empty frame. One independent publisher retains one latest pending pose. Local presentation continues if a subscriber rejects delivery.

The bound role consumer calls `Camera.showPose` and `Avatar.moveEyes` through the direct execution adapter, and the session consumes the returned completions. The session records non-cancellation failures for media presentation health.

showPose payload is ≤3000 UTF-8 bytes with at most six full COCO-17 people. Coordinates are integer normalized×10000, bounded −10000…20000; confidence is integer×1000 and out-of-frame confidence becomes zero. Optional same-frame statistics carry wait/inference/total latency, actual FPS, replacement count, next cadence and motion evidence. UI handles crop/mirroring and rejects stale sequence.

FaceGazeTracker requires two confident nose/eye points, prefers large reliable central faces and maintains a nearest spatial lock. Brief occlusion holds; recenter begins at 350 ms and lock releases at 550 ms. Deadband/adaptive smoothing and 20% gain produce x/y in [−1,1]. Crossing faces can exchange association; no identity model exists. No new result means no timeout-driven display change; camera cleanup resets gaze/overlay.

OutputMailbox has 18 total slots shared by discrete output and the overlay/gaze/pose-publication replacement keys; there is no per-kind reservation. Same-key state replaces its pending predecessor with counted coalescing. New entries at full capacity reject explicitly; accepted discrete entries are never replaced. Evidence retains 256 summaries. Stop cancels/joins inference and publication, closes receipts and never restores inference on restart.

## Execution ownership and lifecycle

Camera/device execution and CameraInteractionWorkflow belong to ActionsContainer. VisionPerception receives narrow App-bound access interfaces and UI-owned controls, owns camera authorization and cancels its execution scopes explicitly. Private album attachments validate request/session independently of role permission.

## Private context

[CameraRequestContext](Workflow/CameraRequestContext.swift) retains request identity, photo ownership and fixed-task evidence for [camera requests](Workflow/CameraRequestExecution.swift). [PoseInferenceContext](Workflow/PoseInferenceContext.swift) retains frame order and the perception session for [pose inference](Workflow/PoseInferenceWorkflow.swift). Their owners recover active work independently. Camera and Album own the reflected business State. VisionPerception consumes user shutter and album requests. Camera manages the camera Island independently of this role’s lifecycle.

The fixed camera input workflow includes takePhoto for the window shutter. Its authorized Tool is Camera.takePhoto, sharing the existing capture/receipt/ownership pipeline. Camera window management is handled by ApplicationControl; VisionPerception retains camera and album business requests.

Typed camera intent also includes perceptionOpen/perceptionClose/perceptionFlip/perceptionRetry, mapped to fixed Camera.openVision, Camera.closeVision, Camera.flipVision, and Camera.retryVision calls. The same bounded request workflow and execution identity checks apply. The vision capture scope is independent of the photo window. Its closure retires that generation in Actions. Root model requirements include vision only while background visual demand is enabled.

## Capture enhancement requests

CameraInput maps to a bounded CameraCaptureIntent. The role validates camera settings and canonical recording_N references before direct Tool calls. Start acknowledges native startup. Stop uses the returned ID and joins finalization.
