# Actions public State ownership

Date: 2026-12-04. Scope: the exclusive public State producer boundary described in [the app package plan](../requirements/technical/Action-App-Packages.md#actions-as-the-exclusive-public-state-owner). This report supersedes the native State interface description in the earlier [ownership split evidence](Actions-App-Ownership-Split.md).

## Implemented boundary

PlatformKit, UI, ModelKit, Storage, Gateway and Agents no longer export module StateSnapshot/Reader trees, classified context envelopes or generic source registries. PlatformKit supplies typed native device operations and copied existing telemetry. Other owners supply ordinary lifecycle/activity/statistics values. Native device streams, internal UI observation and role-private reasoning state remain with their owners.

Actions owns schemas, localized documentation, paths and context assembly. Device exposes system facts; Expression/Avatar/Camera/Bluetooth/History/Album/Web/Settings/UI expose their own retained observations. Camera retains raw preview State and native capture/runtime observations. NexArm retains connection/feedback validity and per-motor command/result observations. No public State read activates capture, requests permission, creates a transport, opens storage or prepares a model.

The approved Diagnostics package has Model, Storage, Gateway, Application and Agents children. App composition injects typed Actions-owned inputs using existing root instances and weak external-owner references. Unknown observations remain optional; missing callbacks omit bindings and disappeared owners fail explicitly. Role diagnostics expose activity, not private goals, variables or reasoning context. No startup loading policy was added.

Agents consumes the bound Actions tree and complete Markdown/raw-media context. The previous App registry and independent Agent producer adapters are removed. Optional granular reads remain consumer inspection over mounted Actions States.

## Static evidence

| Check | Result | Boundary |
| --- | --- | --- |
| Source-index/resource/State-ownership Python tests | Passed, 7 tests | No Swift execution. |
| Swift source syntax | Passed, 993 production/test files; final edited sources reparsed | Parse only; no type checking or macro expansion. |
| Exclusive-State rule extracted from the boundary checker | Passed, zero violations | Full checker deliberately not invoked because it typechecks Swift. |
| Localized catalog packaging | Passed, 47 catalogs / 94 language tables | In-memory packaging validation; no app bundle built. |
| Diagnostics DTO fields/initializers | No mismatches | Static field/parameter/assignment comparison. |
| Documentation links | Passed, 771 checked before adding this report | Filesystem targets only. |
| Xcode project plist and diff formatting | Passed | No Xcode build. |

## Swift coverage changes and deferred execution

Added or revised source cases for lazy/state-only Diagnostics binding, explicit owner failures, fresh loaded values, unload stopping reads, missing mounts and closed sessions, typed native clock errors, DST offset formatting and network/interruption generation fencing. Native transport/storage assertions now use their operational statistics rather than removed State envelopes.

Swift suites, full check.sh, build-ios.sh, cross-module integration, real-model requests, native GUI and physical-device acceptance were not run, as explicitly requested for this staged refactor. Syntax and static rules do not establish that the entire application compiles or that runtime/device behavior passes. Existing Agent resource/grant migration and older cross-module media fixtures require their later integration pass; no compatibility layer is retained to support their old APIs.
