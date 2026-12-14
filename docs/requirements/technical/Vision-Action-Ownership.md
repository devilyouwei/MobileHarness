# Vision Action ownership

## Scope and owners

Move visual inference from Agents/VisionPerception to Actions/Tree/Vision, with Pose and Gaze Nodes and localized catalogs. Camera keeps device permission, preview, recording, capture leases, foreground and lens changes. Vision owns one single-flight native reader, pose inference, sampling, health, retry and cleanup. Gaze derives attention from the same observation. Move PoseObservation from NexArm tracking to Pose without changing encoding. Move overlay quantization to Camera/Preview. Keep presentation and device authorization with the existing owners.

## Flow

```mermaid
flowchart LR
  Agent[VisionPerception] -->|Camera Tool| Camera
  Camera -->|active generation| Vision
  PlatformKit -->|native frame| Vision
  Vision -->|admitted pixel buffer| ModelKit
  ModelKit -->|COCO joints| Vision
  Vision -->|latest events| Observers
  Vision -->|paired semantic delivery| Agent
  Agent -->|showPose Tool with private frame handle| Camera
  Agent -->|moveEyes Tool| Avatar
  Agent -->|perception.vision.pose.v1| Gateway --> Runtime --> NexArm
```

Inject existing platform.vision.camera and model.vision in ActionsBusinessAssembly. Remove App's connectVision callback and AgentContainer's native frame/model handles. Bind the resident role as a scoped consumer before capture. Stop intake, cancel and join workers, close consumer and retire the session before a replacement. Preserve lifecycle cancellation on scene changes, shutdown and model maintenance. Keep agent.task and album workflows independent. Remove PoseInferenceContext, the decision builder and per-frame repository work. Persist only bounded outgoing evidence in the role. Preserve request, capture, sequence, deadline and generation checks. Transport the matching frame as a private opaque presentation handle. Exclude pixels from public events and Gateway.

## Interface

Vision.Pose.start accepts a current sourceID and returns a sessionID. Stop requires the matching sessionID. Camera demand automatically starts the first session. No source may be opened by a Pose command. Expose passive status, statistics and people summary, ordered started, failed and stopped events and latest detected. Vision.Gaze exposes status and target, latest changed and ordered lost. Use generated Nodes, typed native requests and granted Tools. A separate still-image detect operation requires an image-source authorization design and is outside this live migration. Keep Agent-driven Camera and Avatar Tools and Gateway delivery to NexArm.

## Acceptance

Preserve one active and one pending frame, native conversion after admission, 0/100/250 ms cadence, 750 ms freshness, three-failure termination, 250 ms retry, 3 s diagnostics, latest publication and 18-slot keyed mailbox. Test capture order, replacement, stale results, foreground cancellation, rendering, pose publication, follow lifecycle, authorization and failure propagation. Compare the same scoped Swift fixtures with elapsed time, CPU and peak memory before and after. Separate host fixtures from device FPS, camera, real-model and UI acceptance. Update the project index, boundary checker, Actions, Camera, NexArm, Agents, VisionPerception, App composition, architecture and test READMEs and record evidence in docs/validation.

## Lifecycle detail

Publish started after the native listener attaches and before reading the first frame. Resume opens a fresh session inside the inference actor before enabling admission. A paused source discards incoming frames while keeping the existing capture subscription. Keep frame order across resume, reset sampling and session metrics, and cancel the reader when the consumer exits. Actions shutdown joins Vision even if the role has already released its binding. Preserve opt-in Camera.Admit timing without payloads.
