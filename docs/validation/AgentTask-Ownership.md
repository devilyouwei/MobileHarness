# AgentTask ownership checks

2026-12-18 · macOS 27.2.1 arm64 · Xcode 27.2 (27B52) · Swift 6.4.2

## Scope

[AgentTask ownership](../requirements/technical/AgentTask-Ownership.md) moves database transitions and interruption recovery into the Actions installation. These checks use synthetic caller types, scripted Agents, temporary SQLite databases and explicit memory repositories.

- [ContainerContextTests](../../Tests/Agents/Core/ContainerContextTests.swift) exercises a real Shell and owner credentials, repeated startup, two sessions, a failed aggregate-size check, observer revisions, grant replacement, stale cleanup and installation shutdown. The memory test checks the 64-session limit, denied identities, Assistant and Writer isolation, peer correlation, stale delegation rejection and the combined presentation. A suspended database receipt verifies that the replacement grant cannot write while busy, the stale caller gets an error and the replacement sees the committed requirement exactly once.
- [AgentTaskSkillTests](../../Tests/Agents/Core/AgentTaskSkillTests.swift) drives scheduled Assistant calls and [WriterAgentTests](../../Tests/Agents/Writer/WriterAgentTests.swift) drives direct Tools against the same Node implementation. [HistoryIntentTests](../../Tests/Agents/Assistant/HistoryIntentTests.swift) checks cross-page request boundaries and history after reopening the database.
- [StorageRuntimeTests](../../Tests/Storage/Core/StorageRuntimeTests.swift) and [SQLiteRecordTests](../../Tests/Storage/Database/SQLiteRecordTests.swift) check that database startup recovers messages independently and that the separate task interruption transaction is idempotent.

## Findings and corrections

- An initial focused run exposed four interruption cases where a fixture mounted Camera before acquiring the owner credential. The fixture now binds that credential first. Two assertions still expected SQLite startup to fail tasks. The storage test now checks the running record before explicit task recovery, then verifies the terminal record on repeated recovery. All seven targeted tests passed on rerun.
- The first boundary check rejected the new StorageTasks dependency. The updated check permits it only for Actions composition, AgentTask and History, and rejects direct task storage access and the retired write ports in Agents.
- The first full run found one more fixture, sqliteEmptyUserIdentityDoesNotPoisonContext, that assumed message recovery also settled tasks. It now checks the running row before the separate interruption transaction. The focused rerun and ordinary test phase both passed.

## Verification

- The final `./scripts/check.sh` exited 0. Boundary checks, 29 Python engineering tests, strict Swift formatting and project and plist validation passed. Swift Testing reported passing runs for 2,169 ordinary cases and 224 LiveRuntimeTests. These totals include 39 ordinary and 12 runtime skips under the configured gates.
- The combined native presentation run stopped reporting during cameraNativeMetalDrawStopAndLayerHandoff. Two whole-suite SwiftPM xUnit attempts exited 1 with an XML parsing error after that test started. The SwiftPM helper completed the other 13 cases in one run. The isolated Metal test then passed under SwiftPM with a complete xUnit record. All 14 cases have passing results across separate runs. An uninterrupted native suite remains unverified.
- Five simulator schemes passed with signing disabled through `./scripts/build-ios.sh` including the App resource checks. The schemes were MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM.
- Offline research tooling passed all 54 Assistant runner tests with `python3 -m unittest discover -s experiments/assistant -p 'test_*.py'`.
- No live model, interactive UI session, physical-device build or installation was used. The Island assertions cover the presentation projection. They do not establish on-device rendering.

## Conversation replacement · 2026-12-19

The first boundary check found an obsolete AssistantTaskActions.swift reference in the Xcode navigator. Removing the reference restored the boundary checks. No source remains for the former authorization callback.

Ten focused IntegrationTests passed. The mounted Actions test sends an authenticated new-conversation request twice, verifies one cancelled Assistant row and one State revision, then confirms a model cancellation without an active task still fails. The owner tests preserve another Assistant session, the Writer in the same session and its foreground projection. A revoked credential cannot cancel a replacement's work. [AssistantChatTests](../../Tests/Agents/Assistant/AssistantChatTests.swift) verifies retained work on model protocol failure, pause, interruption and host session cancellation. Writer coverage includes registration, revisions and history across runs.

The initial full run failed three history archive cases with unavailableTarget. The fixture registered an inactive Assistant with no grant or execution host. The revised fixture starts the Assistant with the installation credential. The dialogue test now opens a scheduled task and requests a new conversation through ApplicationControl, checking the cancelled row, private list and archived turns.

All four archive cases passed together after the fixture change. The final `./scripts/check.sh` exited 0. The boundary checks, 29 Python engineering tests, strict formatting, project and plist validation passed. Swift Testing reported 2,169 ordinary tests including 39 skips and 224 LiveRuntimeTests including 12 skips.

The native run stopped reporting at cameraNativeMetalDrawStopAndLayerHandoff. The other 13 native presentation cases passed separately. The helper emitted an incomplete XML file for the isolated Metal case. Two isolated SwiftPM runs exited 1 with an XML parsing error. This case has no confirmed result for this revision.

All five unsigned simulator builds passed. The offline Assistant runner passed 54 tests. No live model, interactive UI or physical device was used.

## Owner-scoped recovery · 2026-12-19

The [runtime scope audit](../../MobileHarness/README.md#runtime-sessions-and-durable-identities) distinguishes the owner, live credential, context scope, execution session, dialog and request. Task storage and history no longer use a runtime session selector. This section supersedes the earlier expectations for session partitioning and interrupted Assistant work.

- The first focused run passed 16 cases including simulated interruption, grant replacement, first-prompt visibility, reopening a temporary SQLite database, two Channels for one type, native cancellation and independent Writer settlement. The migration fixture retains request anchors and history when two older running rows conflict. The history fixture changes or omits session metadata during a task.
- The first full engineering run found a standalone Tool-to-Channel transition rejected as stale. The two routes had different endpoint labels but shared the same authenticated domain. Standalone ledgers now keep their first display label. Production composition still checks the mapped type and the calling endpoint.
- These are synthetic interruption and process-reconstruction tests. They do not simulate a physical power failure or claim an on-device upgrade.
- After the standalone fix all 17 focused cases passed, including directTaskAccessRequiresTheIssuedCredential and aggregate-size failure after recovery. The earlier failed run's duplicate runtime phase was stopped while it was waiting for SwiftPM. The fresh full `./scripts/check.sh` exited 0. Boundary checks, 29 Python engineering tests, strict formatting, project and plist validation passed. Swift Testing reported 2,170 ordinary cases including 39 skips and 224 LiveRuntimeTests including 12 skips.
- The combined native presentation run again stopped reporting at cameraNativeMetalDrawStopAndLayerHandoff. Separate SwiftPM helper runs produced complete passing xUnit records for that case and the other 13 native cases.
- All five unsigned simulator schemes passed via `./scripts/build-ios.sh`. All 54 offline Assistant runner tests passed. No interactive UI, live model or physical-device acceptance was performed.

## Runtime session cleanup · 2026-12-19

- Eleven focused integration tests passed. They cover grant rejection when the session changes, duplicate submission, parent and child communication, retired publishers, cross-registry publication rejection, Assistant replacement, SQLite previews and history continuity through successful and failed Action calls.
- The final `./scripts/check.sh` exited 0. The boundary checks, 29 Python engineering tests, formatting, project and plist checks passed. Swift Testing reported 2,170 ordinary tests including 39 skips and 224 LiveRuntimeTests including 12 skips.
- Native presentation reporting stopped at cameraNativeMetalDrawStopAndLayerHandoff. The other 13 cases passed separately with complete xUnit evidence. Isolated helper runs ended without a terminal result for the Metal case. The separate SwiftPM xUnit export exited 1 on incomplete XML. The Metal case is unverified in this run.
- All five unsigned simulator builds and 54 offline Assistant runner regressions passed. No real model, interactive UI or physical-device run was performed.

### Assistant editor continuity

[Shared Camera and editor validation](Camera-Session-Gallery.md#shared-camera-state-and-sampled-video--2026-12-19) covers one Assistant opening and browsing the same workspace across distinct interaction sessions. Writer continues to use an independent editor and grant. Actions service shutdown clears the open selection.
