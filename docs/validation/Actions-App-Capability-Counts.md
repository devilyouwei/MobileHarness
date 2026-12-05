# App capability counts and unexpanded prompt hints

Date: 2026-12-04. Scope: [recursive capability counts](../requirements/technical/Action-App-Packages.md#capability-counts-for-unexpanded-nodes).

## Published source inventory

Counts below describe source-built declarations published by each App entry, assuming all optional host bindings exist. They exclude native-only handlers, including all Settings Actions, History's native presentation command and Bluetooth's native settings refresh. Start/end/pause callbacks do not add Actions; reflected structure fields and images do not add States. Runtime prompt totals reflect the actual host-bound, authorized tree and may be smaller.

| App | Actions | States | Direct Node distribution (Actions/States) |
| --- | ---: | ---: | --- |
| Album | 7 | 2 | Catalog: 0/1; Library: 1/0; Window: 6/1 |
| Artifacts | 21 | 0 | Workspace: 21/0 |
| Avatar | 8 | 1 | Caption: 4/0; Conversation: 0/1; Feedback: 2/0; Gaze: 1/0; VoiceState: 1/0 |
| Bluetooth | 3 | 1 | Connection: 2/0; Presentation: 1/0; View: 0/1 |
| Camera | 20 | 4 | Capture: 11/1; Execution: 0/1; Hardware: 0/1; Perception: 4/0; Pose: 1/0; Video: 4/0; View: 0/1 |
| Device | 0 | 9 | Accessibility: 0/1; Audio: 0/1; Clock: 0/1; Locale: 0/2; Network: 0/1; Permissions: 0/1; Power: 0/2 |
| Diagnostics | 0 | 5 | Agents: 0/1; Application: 0/1; Gateway: 0/1; Model: 0/1; Storage: 0/1 |
| Expression | 4 | 1 | root: 4/1 |
| History | 6 | 1 | Conversation: 6/0; View: 0/1 |
| NexArm | 13 | 1 | Connection: 0/1; Gesture: 7/0; Manual: 1/0; Motion: 4/0; Tracking: 1/0 |
| Settings | 0 | 3 | ResourcesView: 0/1; SpeechCheck: 0/1; View: 0/1 |
| Speech | 5 | 1 | Detection: 0/1; Listening: 3/0; Playback: 2/0 |
| UI | 18 | 6 | Island: 3/1; Presentation: 0/2; Toast: 3/1; Window: 12/2 |
| Web | 5 | 2 | Page: 5/1; View: 0/1 |
| App total | 110 | 37 | Excludes System |
| System | 5 | 1 | Five direct root controls and GlobalState |

## Prompt format and implementation

An unexpanded Node retains its canonical heading and summary. The load hint now includes recursive counts, for example:

```markdown
## Diagnostics

Inspect existing execution, resource, transport and application diagnostics.
Unexpanded. Call `<load path="Diagnostics"/>` to load. Actions: 0, States: 5.
```

The immutable tree computes totals bottom-up at construction. Authorization rebuilds the retained tree and totals; its mount View forwards them even when child views remain unexpanded. The Markdown renderer uses these totals and the existing output byte budget. Options.subtreeCounts disables only the suffix. Loading, unloading and sampling do not mutate capability inventory or invoke additional readers for counting.

## Validation

ActionCapabilityTreeTests adds direct/root/recursive counts, Action-grant pruning, State-only branches, deep loads, unload stability and count-option cases. Existing byte-budget cases include the suffix automatically. Swift test execution, compilation and cross-module integration remain deferred by the user's staged-validation instruction.

| Check | Result | Limit |
| --- | --- | --- |
| Source-index, documentation and State-ownership Python tests | Passed, 7 tests | No Swift runtime execution. |
| Changed Swift source syntax | Passed, 3 files | No type checking, macro expansion or compilation. |
| Documentation links | Passed, 103 targets | Filesystem targets only. |
| Published inventory | 14 Apps, 110 Actions, 37 States; System adds 5/1 | Static declared inventory; runtime host availability and grants can reduce totals. |
| Diff whitespace | Passed | Includes the existing working-tree changes; no commit created. |

Swift unit suites, full check.sh/build-ios.sh, integration, real-model and physical-device acceptance were not run. The new tests describe required behavior and still need execution during the later compiled validation stage.
