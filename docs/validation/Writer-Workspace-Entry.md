# Writer Workspace Entry validation

This report covers [Writer Workspace Entry](../requirements/technical/Writer-Workspace-Entry.md) and [Workspace Rendering in Web](../requirements/technical/Workspace-Render-Web.md): the Writer layers driven by Actions State, the workspace catalog, rendering in Web, the Writer restructure, the records grouping and the rebuilt workspace schema. Run on macOS with Xcode on 2026-12-10.

## Engineering checks

| Check | Result |
| --- | --- |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed after its Writer ownership table was updated to the new Workflow subdirectories. |
| `./scripts/check.sh`, phase 1 (all suites except the runtime suites) | 1,298 tests; 3 failed. See below. |
| `./scripts/check.sh`, phase 2 (LiveRuntimeTests, including the Web workspace renderer tests ported from Editor) | 223 tests passed. |
| `./scripts/build-ios.sh` | Build succeeded. |
| `swift format lint --strict` on changed Swift files | Clean. |

Phase 1 failures:

- `loadingEachAppStaysWithinItsStaticPromptBudget` exceeded the Editor and Web budgets because Editor gained its catalog, context and selection States with `searchWorkspaceCatalog` and `leaveWorkspace`, and Web gained the four workspace render Actions and the `workspaces` State. The budgets were raised to Editor 4,400 and Web 3,250 bytes (measured 4,064 and 2,990 in English). The test then passed.
- `speechRecognitionFailureReportsAndNextUtteranceStillPublishes` failed under full-suite load and passed three consecutive isolated runs. No speech code changed; it is timing-sensitive.
- `cancellationPersistsReceivedTextBeforeStoppingProducer` (Assistant) failed before this change as well and is unrelated.

## Covered behavior

- Storage: numbered catalog pages, the four orders, date bounds, the ID tie-break, unknown content times last, content time changing only with the file index, descriptions, open times and multi-workspace delegation attribution.
- Editor: per-caller catalog views and the State reflecting selection and activity (`editorCatalogKeepsEachCallersViewAndReflectsSelectionAndActivity`).
- Writer: each request is assembled for the layer the sampled Actions State reports (`writerAssemblesEachRequestForTheLayerActionsReport`), plus the end-to-end Writer agent, workflow and Vim backend suites with fake Web renderers, render-evidence gating at finish, and the records grouping by delegation.

## Selection and per-workspace sessions (2026-12-11)

Covers decision D13: workspace selection replaces focus, each open workspace keeps its own editing session and source window, `Editor.openWorkspaces`, `deselectWorkspace`, and raising windows on selection.

| Check | Result |
| --- | --- |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed. |
| `./scripts/check.sh`, phase 1 | 1,298 tests; 4 failed, all in speech and Assistant timing tests. See below. |
| `./scripts/check.sh`, phase 2 (LiveRuntimeTests) | 223 tests passed. |
| `./scripts/build-ios.sh` | Build succeeded. |
| `swift format lint --strict` on changed Swift files | Clean. |

Phase 1 failures, none in code this change touched:

- `spokenStopUsesTheDecisionResult`, `speechRecognitionFailureReportsAndNextUtteranceStillPublishes` and `twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs` failed under full-suite load and passed in isolated runs.
- `cancellationPersistsReceivedTextBeforeStoppingProducer` is the known Assistant failure.

New and changed coverage:

- `vimKeepsEachOpenWorkspaceSessionAcrossSelection`: two open workspaces; the unselected Vim surface rejects native input with `notSelected`; re-selecting resumes the session with its undo history; `deselectWorkspace` keeps both open; closing one releases only its session; the open limit fails the seventh open.
- `WriterVimBackendTests`: reopening a workspace in a later delegation resumes its Vim session at the last active buffer.
- `writerOwnsTargetSelectionAndCompletion(switch-failure)`: after a failed switch, entry-layer requests carry no workspace attribution.
- `writerBackgroundRoleUsesDirectGatewayAndPublishesActualArtifact(mode: 10)`: the first chunk of a stream now checkpoints immediately, so the streaming preview shows partial content regardless of how soon the stream starts after selection.
- `writerCompletesTwentyTasksWhileProgressReportsAreDropped` closes each finished workspace, since `finish` keeps workspaces open under the 6-workspace limit.

Raising and restoring windows is iOS-only presentation code (`EditorPresentation`, `VimPresentation`, `WebWorkspaceRenderer`); it compiled in the iOS build but was not exercised on a simulator or device.

## My Writer live workspace overview (2026-12-11)

The five simulator schemes and packaged resource checks passed. On a fresh iPhone 17 Pro simulator running iOS 27 in dark mode, `testDelegationWorkspaceSeparation` passed with the synthetic database exported by `writerDelegationAndWorkspaceMessagesHaveImmutableScopes`. The captured overview shows the idle panel, zero open sessions, a purple pencil without a caption, a request count of 40 and the modification date. The test also exercised navigation, paging and return from details.

The Writer integration fixtures covered Entry, working, waiting, idle with a retained selection, two open sessions, cancellation and interruption. The database test checked that opening and renaming preserve modification order and editing an older workspace moves it across a page boundary. Native active and failure states remain unverified.

The initial concurrent check failed the prior record-activity timestamp assertion and three other tests (`cancellationPersistsReceivedTextBeforeStoppingProducer`, `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles`, `outputOverflowFailsAgent`). With the assertion updated to check content time and stable request counts, all four passed in a serial rerun along with the workspace order, background role, selection and paging tests. All 25 offline Python checks and all 223 LiveRuntimeTests passed.

## Writer native Actions (2026-12-15)

The [native tool migration](../requirements/technical/Typed-Node-Client.md#writer-native-tools-and-direct-injection) uses scripted models and real Action dispatch. The Writer fixtures exercise both editing backends. They do not measure real model tool choice.

- The first focused run lost the repair hint for an invalid entry path. Workspace now supplies a stable failure code and Writer renders the localized correction. All 19 background delegation and 17 workspace selection cases passed on rerun.
- The first full check found four missing prompt budget entries across the two new Nodes and two languages. The measured UTF-8 increments were 848 and 791 bytes for Delegation, 1,034 and 992 for Workspace (English and Simplified Chinese). Both language cases passed with ceilings of 950 and 1,150 bytes respectively. Vim stayed below its existing bound.
- Focused tests verified the projected aliases and the four finish choices in both languages, omitted service arguments, concurrent provider isolation, missing dependencies, invalid values and default completion. All 224 live runtime tests passed. The native presentation batch stopped printing results during the Metal handoff case. Individual reruns confirmed all 14 cases across the logs, including Metal.
- The final ./scripts/check.sh exited successfully with 28 script tests, 1,343 IntegrationTests and 224 live runtime tests passing. The native presentation batch again omitted terminal results after starting Metal, so its coverage above relies on the separate runs.
- All five simulator schemes in ./scripts/build-ios.sh passed. The package verifier found 68 localized Action tables and 57 Agent assets across six roles. The simulator app contains English and Simplified Chinese Delegation and Workspace tables in Actions and no former Writer Tools translation file. No research experiment, real-model session or manual device acceptance was run for this migration.

## Not run

- Real-model evaluation of the entry layer, including incorrect selections and duplicate creations. The [Writer experiment](../../experiments/writer/README.md) simulates its own command set and does not exercise the new layers.
- Native window acceptance of the paired source and render windows, and physical-device runs.
- The Assistant experiment's frozen [action-tree snapshot](../../experiments/assistant/action-tree-snapshot.json) still lists the removed Editor and Vim render Actions; it has no exporter in the repository and was not regenerated.
