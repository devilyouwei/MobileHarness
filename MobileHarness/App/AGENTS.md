# App development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and each affected capability README. Application composition and lifecycle.

## Ownership

| Area | Responsibility |
| --- | --- |
| [MobileHarnessApp](MobileHarnessApp.swift) | Application entry, root view and scene/system event forwarding. |
| [Composition](Composition/README.md) | Unique roots, explicit public ports, dependency/lifecycle wiring and native interface adaptation. |
| [Lifecycle](Lifecycle/README.md) | Startup, rollback, replacement, system events and stop; AppLifecycle remains independent. |

## Development boundaries

- Construct/cache module roots at the scope composition root. Factory aliases reference existing owners; do not create second roots, connections or stores for a view, Action, Agent or adapter.
- Composition constructs, binds, converts typed values and forwards lifecycle. Business validation, role decisions, provider-selection policy, Signal payload construction and frame processing belong to their owning module.
- Keep construction separate from startup. Open upstream admission after dependencies are ready; join reverse-order rollback and replacement cleanup. Preserve old native ports until cleanup and fence stale receipts by generation/scope.
- Scene visibility may forward lifecycle requests. Do not start modules from page appearance, treat page disappearance as global cancellation or activate services during diagnostic reads.
- Bind Actions-owned typed DiagnosticsSources to existing operational interfaces. Do not define public State schemas, native source selectors, cross-module State registries or context serializers. Actions owns all public States.

## Example

Bind PlatformKit battery/network native readings to UI-defined IslandDeviceStatus for native presentation. Sampling belongs to PlatformKit, layout to UI and Agent State reflection to Actions. Verify root identity, rollback and stop ordering in [App tests](../../Tests/App/README.md).
