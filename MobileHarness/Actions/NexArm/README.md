# NexArm execution

NexArmControlService coordinates connection generations, exclusive control modes and the lifetime of finite actions, jogging and tracking. PlatformKit owns the connection, device limits, encoding and native feedback. The Shell checks declared motor resources before dispatch.

```mermaid
flowchart LR
    Actions["Motion or tracking request"] --> Owner["NexArmControlService"]
    Owner --> Driver["PlatformKit connection"]
    Driver --> Feedback["Measured motor positions"]
    Feedback --> Owner
    Owner --> Report["Per-motor execution report"]
```

[Connection](Connection/README.md) projects connection and recovery state. [Motion](Motion/README.md) executes finite plans and owns jog planning. [Tracking](Tracking/README.md) retains the latest target. [Support](Support/README.md) supplies shared request and result types. Finite moves use fresh position feedback to determine arrival. A tracking publication acknowledges a target update. Cancellation joins the software session and preserves the last measured outcome.

Motor Actions expose absolute encoder targets or relative encoder-space degrees. Actions acquires the fresh starting measurement and owns the move; PlatformKit owns conversion and final target bounds. RobotInteraction teaches axis selection and composition using these declarations.

## Reflexive business facts

NexArmControlService owns connection/recovery intent and jogging/tracking phases. Its local passive State includes the latest connected-session native positions in motor-ID order, receipt age in seconds, two-second freshness and connection identity. It never queries hardware; null positions are unknown and stale values are historical. Control availability retains its existing execution conditions and is not fabricated from target positions.

stateSnapshot() async throws reads only service-owned connection/tracking/position facts and returns a motion index. Motion and six axis nodes have independent exact readers bound to the already-owned controller, separating active target counts, last target, last observed result and result revision. Target registration follows the existing per-step execution scope and is cleared when that scope exits; completion results remain controller-owned. Tracking base/pitch goals are separate business targets. This view changes no device completion, arrival, cancellation or safety policy.

actions.robot.motion independently exposes controller busy/locks/revision in Runtime and active targetCounts in Business without device I/O; reading actions.robot does not sample that controller. Assistant selects domain targets and measurements, excluding motionBusy/recovery/session identity. Targets are keyed by motor ID; trackingTargetCounts is ordered [motor 1/base, motor 4/pitch], in encoder counts. A connection-generation change discards the sampled controller target instead of combining it with a replacement connection. Unknown positions, age and goals encode explicit null.

Business holds connection/control availability, jogging/tracking, measured positions with receipt age/freshness, active targets and per-axis outcomes. Runtime holds controller busy/locks/result revision, recovery stage, connection identity, foreground and cleanup. These are separate classifications in one State read, with no model-specific convenience snapshot.

Each axis Business.lastResult has a finite outcome vocabulary: arrived, notReached, timedOut, cancelled or unconfirmed. Runtime.lastFailure retains the original native/admission/transport code. Unconfirmed establishes neither arrival nor physical damage. This projection does not alter the controller, motion, cancellation or recovery policies. Connection phase and control eligibility are separately described in State metadata.

NexArmBluetoothLink.listenUpdates returns PlatformKit.StateSignalListener with latest-one delivery, producer identity and generation. The native driver writes the existing NativeInputBroadcast directly. Actions registers the listener before reading the existing reflected status cache, then owns consumption and cancellation/join; replacing the consumer never consumes another observer's packets. Listener shutdown does not disconnect hardware; connection execution retains that authority.
