# Workspace catalog validation

Covers decision D14 of [Writer Workspace Entry](../requirements/technical/Writer-Workspace-Entry.md#directory-state-and-pagination): the reorganized `Editor.workspaceCatalog`, `openedAt` ordering, the `type` filter, `workspace.page` and the consistent counts. Run on macOS with Xcode on 2026-12-11.

| Check | Result |
| --- | --- |
| `catalogFiltersByEntryTypeAndOrdersByOpenTimeWithConsistentCounts`: each type, typed paging, counts that agree with the page, open-time ordering in both directions with unknown times last, date bounds on open time | Passed. |
| The existing Storage catalog search and pagination tests, extended with `totalItems`, `totalPages` and `totalWorkspaces` | Passed. |
| `editorCatalogKeepsEachCallersViewAndReflectsSelectionAndActivity`: the new State shape, per-caller views, `workspace.page` keeping the filter and rejecting a missing page or 0, `openedAt` after opening, `busy` for another caller | Passed. |
| Writer cohesion modes exercise `workspace.search` then `workspace.page`; the entry tool set includes `workspace.page` | Passed. |
| Action declaration count and the Editor prompt budget (4,400 to 5,200 bytes for the added Action and State fields) | Updated and passed. |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed. |
| `./scripts/check.sh` | Phase 1: 1,300 tests, 3 failed. Phase 2: 223 passed. |
| `./scripts/build-ios.sh`, device build and install | Succeeded. |

Phase 1 failures: `cancellationPersistsReceivedTextBeforeStoppingProducer` is the known Assistant failure; `interruptedReplyPersistsCompletedFunctionTokensAcrossTracks` and `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles` are timing tests that passed when run alone.

## Not done or not run

- `availability` reports only `busy`; `recoverable` is not reported because `hasDraft` already shows recoverable changes. The catalog revision (P2) is not implemented.
- A real-model check that the model uses `type`, `openedAt` ordering and `workspace.page` on the device.
