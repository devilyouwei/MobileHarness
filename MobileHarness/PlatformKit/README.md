# PlatformKit — Native capabilities and system facts

[Development guide](AGENTS.md)

## Responsibilities and boundaries

PlatformKit is an independent foundation SDK using system frameworks only. It owns native audio, camera, connectivity, typed observations, platform admission, native errors and passive system facts. It imports no Agent, Gateway, Actions, UI, Storage, ModelKit or application composition code. App constructs its single scoped root and controls lifetime; business consent, resource arbitration, interpretation and execution policy remain above the SDK.

## Upstream and downstream

```mermaid
flowchart LR
    App["App"] -.->|root lifecycle and adapters| P["PlatformKit"]
    Actions["Actions"] -->|device and native operations| P
    P -->|native outcomes and joined cleanup| Actions
    P -->|read-only PCM, frames and device facts| Agents["Agents"]
    P -->|passive system status| App
    P <-->|permissions, native handles and callbacks| OS["Apple frameworks · camera, audio, Bluetooth and OS"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Public relationships and components

| Component | Capabilities and owner |
| --- | --- |
| PlatformContainer | Root admission, lifecycle/failure projection and the typed NativeDeviceCapabilities operations. Constructor creates capabilities without starting observations or devices. |
| [Core](Core/README.md) | Native background allowance, bounded observation primitives, typed native device result contract and system time/power/thermal/locale/accessibility reads. |
| [Audio](Audio/README.md) | Native capture/playback, cues/haptics, numerical processing, native session events and application audio/permission facts. |
| [Vision](Vision/README.md) | Camera/immutable frames/photo and audio-video file access, bounded media preparation; camera/Photos authorization queries. |
| [Connectivity](Connectivity/README.md) | NexArm device constraints and bounded USB/BLE writes, protocol values, connection observations, passive IP path monitoring and Bluetooth authorization queries. |

Native observation capabilities are injected directly into their responsible Agent or execution owner. They never generate business Signals. Read-only capture subscription does not start hardware; capture control stays with its owner. PCM remains ordered and bounded, while camera/native state observations retain newest values under the owning contracts. `PlatformContainer.listenMemoryWarnings()` supplies a root-lifetime native event stream. App composition connects it to model release. See [Core](Core/README.md#memory-warnings).

## Internal flow

```mermaid
flowchart TB
    Root["PlatformContainer · admission and lifecycle"] --> Audio["AudioContainer · capture, playback, feedback"]
    Root --> Vision["VisionContainer · capture, media"]
    Root --> Connection["ConnectivityContainer · NexArm and IP path"]
    Core["Core · bounded observation and system facts"] --> Root
    Audio -->|resident permission and audio facts| Values["Typed native readings"]
    Vision -->|camera and Photos permission facts| Values
    Connection -->|path and Bluetooth permission facts| Values
    Core -->|time, power, thermal, locale, accessibility| Values
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Native State port

PlatformContainer implements NativeDeviceCapabilities: readClock, readBattery, readThermalPressure, readLocale, readNetworkPath, readPermissions, readAudioRoute and readAccessibility return typed native values. Clock returns one Date/TimeZone pair. Native permission reads never request authorization. Battery monitoring, passive audio notifications and the network monitor follow root lifetime. Reads check admission; native unknown values remain optional or explicit unknown classifications.

These operations expose no model State schemas, context paths, JSON envelopes, registries or prompt metadata. Actions owns all public State Nodes and interpretation. See [Core](Core/README.md) and the [Device app](../Actions/Tree/Device/README.md).

## Root lifetime, observation and cleanup

start opens native admission and installs battery monitoring, passive audio observers and a network monitor. It does not request permissions, activate capture/playback, scan Bluetooth or probe network endpoints. Clock, locale and authorization operations return current native values; there is no generic State refresh timer or collection worker. Network retains one latest generation-fenced callback. Unknown native observations remain unknown.

invalidate closes admission, retires native observation generations and requests shutdown. Foreground suspension and stop join child cleanup; stale callbacks cannot publish into a replacement. Battery monitoring restores its prior value. Repeated stop shares its joined outcome and retains cleanup failure. A stopped root cannot reopen. Audio/Vision/Connectivity own actual native completion; physical safety cannot depend on background execution.

## Native observation boundary

There is no module-level State exporter. Local lifecycle flags and native operation results support host lifecycle and feature adapters. VisionContainer.currentCameraTelemetry returns an optional existing camera reading without creating AppleCamera. NexArmBluetoothLink.currentTelemetry returns a copied native telemetry value; its cache is private. Native event listeners retain their original bounded delivery and cancellation contracts. Actions' Camera and NexArm apps define the corresponding public States.

## Camera/audio cooperation

PlatformContainer injects AudioContainer's native owner reservation into VisionContainer's AppleCamera. One capture session supplies preview plus photo or movie output; movie microphone use is mutually exclusive with other native audio owners. Native start/terminal callbacks define recording completion. VisionContainer owns a single joined photo/video Photos-import slot. These are foundation capability constraints; listening intent, window behavior, recording duration choice and media collection remain with callers.

Audio reports media-services reset as a native event and terminates affected PCM/playback waits with the original error. Full native stop joins work and replaces audio engines/connections; the execution owner decides whether and when to request a fresh capture. This SDK neither cancels model replies nor replays business actions. See [Audio lifecycle](Audio/README.md#playback-completion-and-failure).

Voice capture and playback share the native voice-processing graph during listening. Capture stop releases the microphone and moves any continuing playback to an output-only graph. The mono conversation path fails explicitly if the required processing cannot be enabled.

Audio reports the active echo-cancellation path. Full duplex requires voice processing on both input and output with bypass disabled. Route changes invalidate the affected graph. [Audio](Audio/README.md)

Native external inputs use the module-owned [SignalListener family](Core/README.md#module-owned-signallistener). Audio/Vision producers expose MediaSignalListener, native fact producers expose StateSignalListener, and typed scalar/vector sensors use SensorSignalListener with explicit validity metadata. Agents and execution owners consume these directly. Listener cancellation detaches one subscription; device control and capture lifetime remain source-owned.
