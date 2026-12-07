# Contract tests

Tests exercise function contracts and business capabilities through public interfaces and explicit fixtures. They cover observable behavior, failures, cancellation and cleanup. Model and physical-device cases use separate acceptance runs.

## Files

- [Functions](Functions/README.md) owns the independent contract and capability tree suites.
- [ActionAuthoringTests.swift](ActionAuthoringTests.swift) covers node paths, local member names, typed instance actions, property readers, the System root instance inventory and unbound-session rejection, instance lifecycle callbacks, pause/resume metadata and original invocation context, raw multimodal property conversion no-argument shared State readers, every compiled App Node’s annotated Actions in its expanded prompt and callable view, and Device State visibility without startup residency or Action grants. A per-App prompt budget bounds the static UTF-8 size that loading each App adds in English and Simplified Chinese; production State readers are not bound, so sampled State values are outside it. Device cases preserve unknown values and native/decode failures.
- [ActionContractTests.swift](ActionContractTests.swift) covers finite effects and cleanup, generated ExpressionActionApp start/end binding, nearest-ancestor restoration and failed-opening release.
- [ActionDeclarationTests.swift](ActionDeclarationTests.swift) covers the real Editor/Editor.Files and Settings/Settings.Bluetooth metadata, parent/child Action discovery and State visibility, repeated and exact loads, load receipts, completion-only unload, unload failures and exact-selection and recursive unload through the System command, instruction isolation and grant-pruned counts; it also checks separate child documentation tables, packaged Action/parameter language selection from the mount, real bilingual guide lookup and optional-guide absence, canonical declaration metadata and Codable round trips, independently of former Skill/alias JSON exporters.
- [UnifiedCapabilityTests.swift](UnifiedCapabilityTests.swift)
