# Native system capabilities and bounded listeners

[Development guide](../AGENTS.md)

Core owns platform admission, native system values and bounded native event mechanisms. It depends only on system frameworks.

## Typed native device operations

[NativeSystemCapabilities.swift](NativeSystemCapabilities.swift) defines NativeDeviceCapabilities and its typed clock, battery, locale, network, permission, route and accessibility results. The internal system adapter returns one Date/TimeZone pair without formatting it for a model. The Device app owns human-readable time, State paths, schemas and localized documentation. Nonfinite time rejects explicitly; monotonic deadlines remain separate from wall-clock reads.

Root start enables battery monitoring and stop restores its prior value. Battery level is optional; unavailable values never become zero. Native reads do not request permission, activate audio, start capture or create a Bluetooth driver. The network owner retains its latest generation-fenced callback; audio owns passive interruption notifications. No timer, generic State cache, source selector, field-classification map or JSON context encoder exists here.

## Broadcast and cancellation

[NativeInputBroadcast.swift](NativeInputBroadcast.swift) permits at most 16 subscriptions. latest retains one value per subscriber with replacement counters; ordered uses a 64-value buffer and advertises that same capacity on both listener types. Overflow terminates only the affected subscriber with an explicit error. finish closes current subscriptions, without executing native stop or replaying data. Capture generations and native device cleanup remain owned by Audio/Vision/Connectivity.

[PlatformKit](../README.md) · [State read path](../../Agents/Support/Context/README.md#container-context-read-path)

## Module-owned SignalListener

SignalListener.swift defines native SignalSource identity/generation and delivery policy. MediaSignalListener, StateSignalListener and SensorSignalListener retain the producer's existing bounded stream, without a forwarding task or a second payload buffer. A listener allows one iterator across all value copies; another iterator fails explicitly. The consumer owns its iteration/processing task. cancel/join idempotently detach only that subscription, while the consumer separately cancels and joins processing. Native capture/control owners retain hardware stop authority.

NativeInputBroadcast.listen exposes state listeners; listenMedia exposes native media listeners. The producer owns latest/ordered admission, maximum 16 subscribers, explicit failure and generation termination. SensorMeasurement carries optional value, unit, sample time, validity, optional typed range, frequency and calibration identity. Unavailable values remain nil; these contracts do not add unimplemented physical sensors.

## Memory warnings

NativeMemoryWarnings observes the iOS memory-warning notification from PlatformContainer.start until stop and publishes `MemoryWarning` through a latest-policy NativeInputBroadcast; warnings that arrive before a subscriber consumes the previous one coalesce. PlatformContainer.listenMemoryWarnings returns a StateSignalListener (producer `platform.system.memory`) and fails with PlatformError.unavailable before start or after stop. Observation is deliberately independent of foreground invalidation because warnings also arrive in the background. The warning carries no response: the subscriber decides what to release. Hosts without the iOS notification deliver nothing.
