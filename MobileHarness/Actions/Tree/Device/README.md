# Local Device facts app

[Development guide](../../AGENTS.md)

## Public interface and ownership

The applicationLanguage State projects the current optional selection from the bound locale source without starting observation.

DeviceActionApp is the only public Node for this App. Its annotated instance methods expose direct `Device.member` addresses. Loading `Device` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[DeviceActionApp]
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

Actions: None.

States: `Device.battery`, `Device.thermal`, `Device.locale`, `Device.applicationLanguage`, `Device.network`, `Device.permissions`, `Device.audio`, `Device.accessibility`, `Device.clock`.

[Resources](Resources/) contains the single Device.xcstrings catalog with root member keys. State interpretation is included in the localized Node/State documentation; this observation-only Node has no workflow guide. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

All Swift files live directly in this App directory. DeviceActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Business contracts

### Responsibility and interfaces

Device exposes read-only local host facts through the typed NativeDeviceCapabilities public interface. PlatformKit owns native observations and lifecycle. Device owns typed State schemas, localized explanations and formatting and interpretation. It neither configures hardware nor requests permission. Robot control remains in NexArm.

```mermaid
flowchart LR
    Consumer[Mounted context consumer] --> App[Device app]
    Host[Composition] -->|native operations and app language| App
    App --> Platform[PlatformKit native facts]
```

### Internal flow

```mermaid
flowchart TD
    Entry[DeviceActionApp] --> Readers[Clock / Locale / Power / Network / Permissions / Audio / Accessibility]
    Readers --> Native[Typed native readings]
    Native --> Facts[App-owned projection structs]
    Facts --> State[Annotated read-only State]
```

| Reader | Canonical State | Meaning |
| --- | --- | --- |
| [Clock](DeviceClockReadings.swift) | Device.clock | Local date/time, weekday and time zone |
| [Locale](DeviceLocaleReadings.swift) | Device.locale; Device.applicationLanguage | System locale and selected application language, kept separate |
| [Power](DevicePowerReadings.swift) | Device.battery; Device.thermal | Battery/low-power and thermal classifications |
| [Network](DeviceNetworkReadings.swift) | Device.network | Latest native path observation and timestamp |
| [Permissions](DevicePermissionsReadings.swift) | Device.permissions | Existing authorization status only |
| [Audio](DeviceAudioReadings.swift) | Device.audio | Native route, mute and interruption facts |
| [Accessibility](DeviceAccessibilityReadings.swift) | Device.accessibility | Accessibility settings without mutation |

Each observation file co-locates its implementation service and reflected projection structs. [DeviceNativeProjection.swift](DeviceNativeProjection.swift) formats one native Date/TimeZone pair into a coherent local time, offset and weekday. [Resources](Resources) provides bilingual descriptions of all exposed fields. Interpretation and unknown values are explained in the State catalog; no workflow guide is required.

### Lifetime and failure

Constructing the app reads nothing. Unloaded Nodes contribute no samples. Loading changes context visibility only; it does not start a monitor or extend PlatformKit's lifetime. State may be loaded without any callable Action grant. Unknown native values remain null/unknown. Missing application-language injection yields null rather than copying the system language. Native read and projection errors propagate; no partial successful context is fabricated. The app declares no startup paths, required modules or resident loading policy.
