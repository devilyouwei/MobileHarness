# PlatformKit development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and each affected capability README. Native capabilities and system observations.

## Ownership

| Area | Responsibility |
| --- | --- |
| Root and [Core](Core/README.md) | Native admission, typed device readings and bounded observation mechanisms. |
| [Audio](Audio/README.md) | Capture/playback, native sessions, feedback and audio observations. |
| [Vision](Vision/README.md) | Cameras, frame sources, photo/video I/O and native permissions. |
| [Connectivity](Connectivity/README.md) | Bluetooth/network capabilities, device communication and native constraints. |

## Development boundaries

- Use system frameworks only. Never import another project module, wrap business Signals, interpret Agent intent or implement application resource policy.
- Expose ordinary typed native operation results. Do not declare or serialize public Agent/App States, metadata, paths, classifications or registries. Actions owns that surface.
- Use public platform APIs and report actual permission, capability, operation and interruption outcomes. Passive reads/subscriptions must not start hardware or request authorization.
- Native owners retain capture, playback, connection and observation lifetime. Specify byte/frame ownership, bounded queues, overflow and cancellation/join; fence stale callbacks after cleanup or replacement.
- Keep device limits, connection backpressure and native errors here. Business targets, tracking policies, alert interpretation and retry decisions belong to callers. Physical safety cannot depend on iOS background execution.

## Example

Return one native Date/TimeZone pair from readClock. The Device app formats it and declares State metadata. Camera telemetry reads an existing capture owner without creating one. Verify native refusal, failure, cancellation and late callbacks in [PlatformKit tests](../../Tests/PlatformKit/README.md).
