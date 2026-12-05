# NexArm tests

## Supervised serial App/Agent acceptance

Serial acceptance calls the same explicit workflow connection operation as the list button and asserts matching native connectivity.

`NexArmSerialAcceptanceTests` supplies opt-in read-only preflight, Settings/Assistant motor control, Photographer Tool/Settings takeover and full preset trials. `SerialSettingsLink` is a test-only connection façade for App's currently BLE-specific injection seam; every write, query and position receipt goes through the real PlatformKit serial transport. It reuses the SDK's 30 ms budget, keeps one latest telemetry/snapshot/target and no command queue, rejects more than 512 writes or 1024 logged samples, and fences observation/live owners. No motor feedback, IK response, motion success or ATT acknowledgment is fabricated.

```mermaid
flowchart LR
    Manual[UI state and Settings intents] --> Workflow[Production BluetoothWorkflow]
    Model[Fixed model text fixture] --> Assistant[Real Assistant and parser]
    Pose[Injected pose observations] --> Photographer[Real Photographer]
    Assistant --> Output[Agent execution port]
    Photographer --> Output
    Output --> Runtime[Action or Tool runtime and resource coordinator]
    Runtime --> Bindings[Test composition bindings]
    Bindings --> Workflow
    Workflow --> Actions[Production shared Actions controller and planners]
    Actions --> Facade[Test serial connection façade]
    Facade --> SDK[PlatformKit NexArmSerial]
    SDK --> Arm[Physical arm]
    Arm --> SDK
    SDK --> Feedback[Actual timestamped position feedback]
    Feedback --> Facade
    Facade --> Workflow
```

Deadline and Bluetooth queue fixtures join the admitted group with its original endpoint, incarnation and session before checking results or issuing further operations.

Tests use the real Assistant and Actions Shell scheduler, canonical `NexArm` Action paths, production business workflow and shared Action recipes. The Assistant fixture mounts `NexArm` before submitting model output. Partial hosts register only the functions bound by their concrete NexArm App ports. Model text, pose observations and presentation handlers are explicit fixtures. Finite Agent success requires terminal execution records and measured movement. Person tracking uses the Actions switch and typed camera observations. The Bluetooth fixture checks explicit movement takeover, capture-time fencing and fresh-pose resumption. Serial acceptance checks measured tracking independently of pose admission. Manual submission, cancellation/replacement, an Agent lease bypass, release hold, invalid arguments and disconnected admission have separate checks. Trials use the existing gripper, torque, firmware and calibration settings. Failures stop software owners and close the port. Further movement, including a return home, requires a new explicit request.

Run one explicitly selected physical test per process with `NEXARM_PORT=/dev/cu.usbserial-110` and its gate: `NEXARM_SERIAL_PREFLIGHT`, `NEXARM_SERIAL_ACCEPTANCE`, `NEXARM_SERIAL_TRACKING_ACCEPTANCE`, or `NEXARM_SERIAL_PRESETS_ACCEPTANCE` set to `1`. Default repository checks leave all gates disabled. Stop phone control and clear the physical workspace first. Serial results do not certify CoreBluetooth, radio recovery, native UI hit-testing, real model decisions, YOLO perception or sustained tracking under load. Dated observations belong to [physical acceptance](../../../docs/validation/NexArm_Physical_Acceptance.md).

## Test files

- [NexArmAimTests.swift](NexArmAimTests.swift)
- [NexArmArrivalPolicyTests.swift](NexArmArrivalPolicyTests.swift)
- [NexArmCausalTests.swift](NexArmCausalTests.swift)
- [NexArmLegacyArrivalTracker.swift](NexArmLegacyArrivalTracker.swift)
- [NexArmLegacyDiagnosticController.swift](NexArmLegacyDiagnosticController.swift)
- [NexArmSerialAcceptanceTests.swift](NexArmSerialAcceptanceTests.swift)
- [NexArmTelemetryTests.swift](NexArmTelemetryTests.swift)
- [NexArmTests.swift](NexArmTests.swift)

## Test layers

| File | Scope |
| --- | --- |
| [NexArmConnectionPolicyTests.swift](NexArmConnectionPolicyTests.swift) | Unit tests for motion planning, speed and position limits, discovery, recovery and failure projection. |
| [NexArmBluetoothIntegrationTests.swift](NexArmBluetoothIntegrationTests.swift) | Serial `LiveRuntimeTests` use the production Bluetooth workflow, controller, Agent execution and SQLite with a simulated native link. |
| [PlatformKit BLE tests](../../PlatformKit/Connectivity/NexArmBluetoothTests.swift) | Unit tests for native packet and acknowledgement handling, write admission and connection budgets. |

The remaining files cover planning and feedback units and execution integration. Physical serial acceptance requires an explicit gate. Default engineering regressions use simulated hardware.
