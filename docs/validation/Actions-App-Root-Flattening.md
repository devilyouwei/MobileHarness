# App-root Actions and State consolidation

Date: 2026-12-04. Scope: [App-root capability consolidation](../requirements/technical/Action-App-Packages.md#app-root-capability-consolidation).

## Implemented interface

Each of the 14 shipped Apps now has one root Node. Its annotated AppActionApp class exposes direct App.member addresses and delegates to ordinary command/observation services. Internal services publish no additional Node or member metadata. Loading the App exposes its bound direct members and App Instructions. Generic nested-tree support and exact member loads remain available in the shared contracts.

Examples are Camera.takePhoto, Camera.preview, Album.openPhoto, Album.selection, Device.clock, Diagnostics.model and UI.inspectToast. Repeated current States use semantic names rather than another Module layer. UI toast and activity commands have explicit names where the removed scope previously supplied context. No old address aliases are registered.

The model-discoverable inventory remains 110 Actions and 37 App States; System adds its five bare controls and GlobalState. Native-only Settings, Bluetooth and History commands remain excluded from model discovery. Camera, Speech and History retain their private native attachment handlers. Speech retains pause/resume/cancel controls. UI retains per-operation optional-host availability. Root dispatch policies preserve returning versus completion-only behavior, and the existing UI.Window startup selection now selects UI.

## Source and resource layout

Every App's Swift files now live directly in its existing directory: 167 files across the 14 Apps. The root owns annotations, binding and public metadata; Commands.swift and Readings.swift files own ordinary implementation services. CameraModule.swift, SpeechModule.swift, HistoryModule.swift and NexArmModule.swift were removed after moving their remaining binding responsibilities into App entries.

Only Resources remains as a subdirectory in each App. Catalogs were merged to App.xcstrings, with member-relative atomic/parameter/return/field keys and explicit English/Simplified Chinese translations. Native presentation text remains localized. Module workflows were combined into App Instructions. Leaf guides were consolidated into their App READMEs; current source/document/project/checker references were updated. No compiled-target boundary or macro API changed.

## Static validation

| Check | Result | Boundary |
| --- | --- | --- |
| Source-index, resource, ownership and flat-App Python checks | Passed, 9 tests | Static source inspection only. |
| Flat source layout | 14 root Nodes, one catalog per App, only Resources subdirectories | No dynamic host construction. |
| Published source inventory | 110 Actions / 37 States preserved | Actual host availability and grants can reduce the prompt inventory. |
| Migrated Action attributes | 123 matched; no parameter/resource/budget/control mismatches | Expression's already-flat paired Actions remain unchanged. |
| Migrated atomic documentation | 787 entries preserved; zero missing | Checks key relocation, independent of runtime lookup. |
| Swift syntax | Passed, 296 Actions/test files | Parse only; no type checking or macro expansion. |
| Localization packaging | Passed, 15 catalogs / 30 language tables including System | In-memory packaging, no app bundle built. |
| Exclusive-State boundary rule | Passed, zero violations | Extracted static rule; full checker includes deferred typechecking. |
| Current code/test documentation links | Passed, 1,291 targets | File targets, not anchor or rendered-layout validation. |
| Project plist / diff whitespace | Passed | No Xcode build or commit. |

## Deferred execution and integration

Added a generic contract case for loading a flat App without another module while preserving direct member visibility, individual unload and subtree totals. Updated Actions-owned fixtures and declaration checks to the new addresses and App owners. These Swift cases were not executed.

Compilation, full check.sh/build-ios.sh, Swift suites, cross-module integration, real-model requests, native GUI and physical-device acceptance remain deferred at the user's request. Agent resource/grant/caller migration is still a separate staged task; existing external callers using old paths must be updated rather than supported through compatibility aliases. Static evidence does not establish that the entire application compiles or passes runtime acceptance.
