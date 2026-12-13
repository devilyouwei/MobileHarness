# Contract tests

Tests exercise function contracts and business capabilities through public interfaces and explicit fixtures. They cover observable behavior, failures, cancellation and cleanup. Model and physical-device cases use separate acceptance runs.

## Files

- [Functions](Functions/README.md) owns the independent contract and capability tree suites.
- [ActionAuthoringTests.swift](ActionAuthoringTests.swift) covers typed and dynamic Event subscriptions, instance isolation, listener limits, cancellation, overflow, container shutdown, node paths, local member names, typed instance actions, property readers, the System root instance inventory and unbound-session rejection, instance lifecycle callbacks, pause/resume metadata and original invocation context, raw multimodal property conversion no-argument shared State readers, every compiled App Node’s annotated Actions in its expanded prompt and callable view, and Device State visibility without startup residency or Action grants. A per-App prompt budget bounds the static UTF-8 size that loading each App adds in English and Simplified Chinese; production State readers are not bound, so sampled State values are outside it. Device cases preserve unknown values and native/decode failures.
- [ActionContractTests.swift](ActionContractTests.swift) covers finite effects and cleanup, generated ExpressionActionApp start/end binding, nearest-ancestor restoration and failed-opening release.
- [ActionDeclarationTests.swift](ActionDeclarationTests.swift) covers the real Editor/Editor.Files and Settings/Settings.Bluetooth metadata, parent/child Action discovery and State visibility for overlapping and exact selections, instruction isolation and grant-pruned counts. A recording `SystemSession` checks that session commands validate arguments before any effect, return load/set/unset receipts and completion-only unload, and forward the recursive option; GlobalState renders only the values the caller supplies. It also checks separate child documentation tables, packaged Action/parameter language selection, real bilingual guide lookup and optional-guide absence, canonical declaration metadata and Codable round trips, independently of former Skill/alias JSON exporters.
- [UnifiedCapabilityTests.swift](UnifiedCapabilityTests.swift)

ActionAuthoringTests exercises grouped typed events, FIFO ordering across payload types, overflow, listener release and container shutdown.
