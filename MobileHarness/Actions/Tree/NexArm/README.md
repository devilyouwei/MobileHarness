# NexArm execution

[Development guide](../../AGENTS.md)

This directory owns [DeviceConnectionFacts](Connection/DeviceConnectionFacts.swift). Tracking consumes [PoseObservation](../Vision/Pose/PoseObservation.swift) from Vision. These public contracts compile in FunctionContracts.

## Public interface and ownership

Assembly supplies the authorized manual motor controller IDs. NexArm uses those identities to arbitrate access and preemption of its tracking owner.

NexArmActionApp is the only public Node for this App. Its annotated instance methods expose direct `NexArm.member` addresses. Loading `NexArm` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[NexArmActionApp]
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

Actions: `NexArm.reset`, `NexArm.shakeBase`, `NexArm.moveMotor`, `NexArm.resetMotor`, `NexArm.nodHead`, `NexArm.shakeHead`, `NexArm.waveWrist`, `NexArm.tiltWrist`, `NexArm.lookAround`, `NexArm.celebrate`, `NexArm.dance`, `NexArm.control`, `NexArm.setTracking`, `NexArm.aim`.

States: `NexArm.connection`.

[Resources](Resources/) contains the single NexArm.xcstrings catalog with root member keys. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

[Tracking](Tracking/) — Tracking owns session policy and submits motion through the shared control owner.

[Motion](Motion/) — Motion planning and execution use the control service for ownership, cancellation and completion.

[Connection](Connection/) — Connection workflows retain discovery and recovery state and project connection facts.

All Swift files live directly in this App directory. NexArmActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Business contracts

NexArmActionApp collects the generated functions from NexArmMotion, ArmGestures and NexArmTracking. NexArmManual binds manual device operations directly. Each Node owns instance Action methods and injected ports; partial host selections live in Actions test fixtures rather than production compatibility modules.

NexArmControlService coordinates connection generations, exclusive control modes and the lifetime of finite actions, jogging and tracking. Person tracking reuses one local execution handle across pose updates. PlatformKit owns the connection, device limits, encoding and native feedback. The Shell checks declared motor resources before dispatch.

```mermaid
flowchart LR
    Actions["Motion or tracking request"] --> Owner["NexArmControlService"]
    Owner --> Driver["PlatformKit connection"]
    Driver --> Feedback["Measured motor positions"]
    Feedback --> Owner
    Owner --> Report["Per-motor execution report"]
```

[Connection](#connection-implementation) projects connection and recovery state. [Motion](#motion-implementation) executes finite plans and owns jog planning. [Tracking](#tracking-implementation) retains the latest target. [Support](#support-implementation) supplies shared request and result types. Finite moves use fresh position feedback to determine arrival. A tracking publication acknowledges a target update. Cancellation joins the software session and preserves the last measured outcome.

Motor Actions expose absolute encoder targets or relative encoder-space degrees. Actions acquires the fresh starting measurement and owns the move; PlatformKit owns conversion and final target bounds. RobotInteraction teaches axis selection and composition using these declarations.

### Reflexive business facts

NexArmControlService owns connection/recovery intent and jogging/tracking phases. Its local passive State includes the latest connected-session native positions in motor-ID order, receipt age in seconds, two-second freshness and connection status. It never queries hardware; null positions are unknown and stale values are historical. Control availability retains its existing execution conditions and is not fabricated from target positions.

actions.robot.motion independently exposes controller busy/locks/revision in Runtime and active targetCounts in Business without device I/O; reading actions.robot does not sample that controller. Assistant selects domain targets and measurements, excluding motionBusy/recovery/session identity. Targets are keyed by motor ID; trackingTargetCounts is ordered [motor 1/base, motor 4/pitch], in encoder counts. A connection-generation change discards the sampled controller target instead of combining it with a replacement connection. Unknown positions, age and goals encode explicit null.

Business holds connection/control availability, jogging/tracking, measured positions with receipt age/freshness, active targets and per-axis outcomes. Runtime holds controller busy/locks/result revision, recovery stage, foreground and cleanup. These are separate classifications in one State read, with no model-specific convenience snapshot.

Each axis Business.lastResult has a finite outcome vocabulary: arrived, notReached, timedOut, cancelled or unconfirmed. Runtime.lastFailure retains the original native/admission/transport code. Unconfirmed establishes neither arrival nor physical damage. This projection does not alter the controller, motion, cancellation or recovery policies. Connection phase and control eligibility are separately described in State metadata.

NexArmBluetoothLink.listenUpdates returns PlatformKit.StateSignalListener with latest-one delivery, producer identity and generation. The native driver writes the existing NativeInputBroadcast directly. Actions registers the listener before reading the existing reflected status cache, then owns consumption and cancellation/join; replacing the consumer never consumes another observer's packets. Listener shutdown does not disconnect hardware; connection execution retains that authority.

NexArm.control handles arm feedback refresh, presets, motor velocity and stopping manual control. [Bluetooth](../Settings/Bluetooth/README.md) owns discovery and connection operations. Both use the injected device owner and its existing admission checks.

### Public State observations

NexArm.connection co-locates connection eligibility, observed encoder positions, feedback freshness, tracking targets and per-motor command/results. Native feedback is distinct from commanded targets and neither proves physical clearance. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

### Connection implementation

The connection workflow exposes value snapshots of native Bluetooth state. ApplicationControl observes these values and supplies updates to device settings. The UI owns its manual request queue and cancellation. A connection generation fences late callbacks. The service owns the remembered device, explicit disconnect intent and recovery task.

PlatformKit defines native recovery categories, backoff and limits. BluetoothRecoveryPresentation maps NexArmBluetoothRecoveryError outcomes for presentation. The interaction workflow keeps a separate stop path. Connected, eligible for control and measured arrival are distinct facts.

### Device read ownership

NexArmDeviceAdapter exposes typed control, specific Bluetooth status and deferred failure delivery. Application/Agent observation and last-result readers are outside this adapter; it has no generic environment callback. Status reads retain Bluetooth ownership and do not scan, connect, move hardware or prove physical completion.

The workflow forwards relative motor requests without converting units or guessing current position; the connection-owned executor obtains feedback before resolving the target.

### State projection

The business read projection exposes connection/recovery phase independently from native feedback. Native sample age comes from the monotonic receipt instant; disconnected sessions expose no current positions. Internal motion detail is read from the existing controller. State reads create no scan, connection, query or recovery work.

### Motion implementation

Motion planning keeps packets typed through admission. NexArmMotion and ArmGestures validate requests and pass finite plans to the active connection controller. The controller admits one physical execution at a time. Jogging uses a session with replaceable input and its own stop path.

The controller uses PlatformKit.NexArmPositionObservation and NexArmFeedbackConfiguration directly. The controller evaluates each motor against fresh position feedback after dispatch. Its deadline depends on the move and measured travel. A timeout or a stable position outside tolerance is recorded per motor. Cancellation stops subsequent steps and joins observation cleanup. The invocation report retains completed effects if a later step fails.

### Relative motor requests

`moveMotor` accepts exactly one of absolute `target` (encoder counts) or signed `deltaDegrees` (relative encoder-space degrees), plus native speed/acceleration. The executor holds its busy ownership across a fresh CMD11 exchange, SDK conversion/limit validation and finite feedback-observed execution. Read failure or an illegal final target produces no motion; no home/cached fallback, clamp or wrap is used. Canonical declarations expose axis anatomy and count limits. Base-right increases counts in the current arm convention.

### Passive motion observation

NexArmActionController.stateSnapshot reads busy/faulted, locked axes, active per-step targets and existing motor results/revision. It sends no packet. Targets are declared during the current execute step and cleared on exit; they are never measured positions. Retained results distinguish actual arrival, timeout, feedback loss, cancellation and unsent admission failure. Motor result Codable support preserves its explicit domain fields and failure enum.

NexArm.connection reads typed service observations, including the current motion owner and six per-motor target/result records. Targets, measured feedback and completion outcomes remain distinct. State reads do not query or move hardware, alter cancellation or change safety policy.

### Support implementation

Finite actions, jogging and tracking share request types, motor profiles and per-motor results. NexArmMotorProfiles resolves native parameters for a step. PlatformKit supplies the permissible ranges and NexArmFeedbackConfiguration directly, without a second Actions type name. NexArmMotorExecution preserves individual outcomes for the invocation report.

`GestureRequest` carries optional `target` (absolute counts) or `deltaDegrees` (relative degrees) for a motor move; the Action validates their exclusive choice before dispatch. Neither field is used to guess a reset home.

### State result encoding

NexArmMotorResult encodes step/motor/target/observed/failure/started as its existing explicit fields. Its serialized failure preserves admission, feedback, timeout and cancellation distinctions. Encoding introduces no alternative execution ledger.

NexArmMotorResult.outcome is a stable domain interpretation of the retained operation result. Technical failures map to unconfirmed while their original failure codes remain available to engineering consumers; a result without started evidence cannot report arrived.

### Tracking implementation

NexArmTracking submits an aim target to the control service. NexArmTrackingSession keeps the newest target and the last command accepted by the native session. NexArmAimCommand uses that history to propose a bounded position update.

NexArm.setTracking enables or disables following; the initial setting is off. The supported target is person. Face and hand are reserved for future detector integration. Gateway delivers VisionPerception pose publications with capture identity and monotonic capture time. NexArm uses the first person’s confident nose or visible joint centroid and derives finite pan and tilt targets. Closing capture or disabling following joins the writer. Explicit motions take over and invalidate previous observations. While enabled, following resumes on fresh observations after motion completes.

A new target replaces a pending proposal. Backpressure leaves the accepted history untouched. The worker checks freshness, connection identity and permission before writing. Closing the tracking session joins cleanup. Only measured feedback establishes the physical position.

[NexArmAimCommand](Motion/NexArmAimCommand.swift) keeps the proposed target separate from accepted history. The default dead zone is three encoder counts. The first accepted packet also prepares the shoulder and elbow. Later packets address pan and tilt. A received target or accepted packet does not establish arrival.
