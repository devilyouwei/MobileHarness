# Operational Diagnostics app

[Development guide](../../AGENTS.md)

## Public interface and ownership

DiagnosticsActionApp is the only public Node for this App. Its annotated instance methods expose direct `Diagnostics.member` addresses. Loading `Diagnostics` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[DiagnosticsActionApp]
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

States: `Diagnostics.agents`, `Diagnostics.storage`, `Diagnostics.model`, `Diagnostics.application`, `Diagnostics.gateway`.

[Resources](Resources/) contains the single Diagnostics.xcstrings catalog with root member keys. State interpretation is included in the localized Node/State documentation; this observation-only Node has no workflow guide. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

All Swift files live directly in this App directory. DiagnosticsActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Observation contract

| State | Reader implementation | Existing source |
| --- | --- | --- |
| Diagnostics.model | [DiagnosticsModelReadings.swift](DiagnosticsModelReadings.swift) | Model lifecycle, resource phases and artifact transfer statistics. |
| Diagnostics.storage | [DiagnosticsStorageReadings.swift](DiagnosticsStorageReadings.swift) | Storage lifecycle, open file handles, document count and native database phase. |
| Diagnostics.gateway | [DiagnosticsGatewayReadings.swift](DiagnosticsGatewayReadings.swift) | Transport endpoints, deliveries and event facility counts. |
| Diagnostics.application | [DiagnosticsApplicationReadings.swift](DiagnosticsApplicationReadings.swift) | Platform/UI/Actions lifecycle, native audio reservations and execution counts. |
| Diagnostics.agents | [DiagnosticsAgentsReadings.swift](DiagnosticsAgentsReadings.swift) | Role installation, lifecycle and queue counts; no private reasoning context. |

DiagnosticsSources is the App-owned injection contract. Composition weakly captures existing external owners and converts their typed values into these fact structures. The root binds only supplied sources. Discovery and counting perform no read. Sampling never prepares a model, opens storage, creates a transport or starts an Agent. Unknown values remain optional; disappeared owners fail explicitly with DiagnosticsReadError.unavailable. Counters do not prove effect completion, physical safety or readiness. Unload removes visibility without stopping another module.
