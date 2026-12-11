# Writer Vim reading loop validation

Covers [Writer Vim Reading Loop](../requirements/technical/Writer-Vim-Reading-Loop.md). Run on macOS with Xcode on 2026-12-11.

## Diagnosis evidence

The on-device database (delegation 111) showed 191 `keys` calls (`1Gzt` ×58, `41Gzt` ×58, `81Gzt` ×36, `78Gzt` ×19 and others), 2 searches, 1 `openMatch` and 1 `workspace.open`, with no edit, render or `finish` before cancellation. Each request carried one 40-line viewport, the history had been trimmed to the last 15 rounds, and the model (`qwen4-max`, reasoning effort `none`) returned only tool calls. The copied database was deleted after analysis.

## Engineering checks

| Check | Result |
| --- | --- |
| `vimViewLinesReadsNumberedRangesOfUnsavedTextWithoutMovingTheCursor` | Passed. |
| `navigationWithoutChangesStopsAsStalled`: 30 navigation-only rounds after the last edit, 2 advisories, then failure | Passed. |
| `repeatedNavigationsKeepOneCurrentView`: 24 navigation rounds keep one view, receive 2 advisories and finish; `read` is offered | Passed. |
| Vim, Writer, Actions declaration, prompt and ModelKit suites | Passed. |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed. |
| `./scripts/check.sh` | Phase 1: 1,298 tests, 2 failed. Phase 2: 223 passed. |
| `./scripts/build-ios.sh` | All five simulator builds succeeded. |

Phase 1 failures: `cancellationPersistsReceivedTextBeforeStoppingProducer` is the known Assistant failure. `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles` is a wake timing test that passed in isolation earlier the same day. Neither touches the changed code.

`ChatRequest` now allows 256 messages and 262,144 transcript bytes, up from 64 and 65,536, so Writer's longer history fits.

## Not run

A real-model rerun of the bubble-position delegation on the device.

## Follow-up: provider message limit (2026-12-11)

After the history was raised to 160 messages, delegations 622 and 689 on the device failed with `writer.model.capability` / `Cloud chat exceeds message limits` once a request passed 64 messages (689: 68 messages, 92 KB). The OpenAI Responses adapter kept its own 64-message / 64 KiB check, which was not raised with `ChatRequest`. The adapter now uses `ChatRequest.maximumMessages` and `maximumTranscriptBytes`, covered by `cloudRequestsAcceptEveryTranscriptTheChatRequestAcceptsAndNoMore`. The local Gemma 4 adapter keeps its 64-message check; local models are out of scope for Writer.

Delegations 689 and 720 also repeated no-op edits on `js/config.js` line 15 (for example `15Gf,xa,<Esc>`, which deletes and retypes the same comma). The real defect was a missing comma before a trailing comment. Vim receipts now report empty `changedRanges` and a `note` when a command leaves the text identical (`vimReceiptSaysWhenACommandLeavesTheTextUnchanged`).

## Follow-up: opening two workspaces looped (2026-12-11)

Delegation 445 ("open the bubble game") was answered with "open both workspace_2 and workspace_1". The model alternated `workspace.open` between them about 90 times without calling `finish`. Causes found in the on-device records:

1. Each switch between workspaces rebuilt the context, so the model saw only the latest open and no memory of the earlier one, although `Editor.openWorkspaces` listed both.
2. The stall guard counted a change of selected workspace as progress, so alternating never reached its limit.

Changes: the rebuilt context repeats the recent transitions in a runtime note (`workspaceTransitions`); an `open` receipt lists `openWorkspaces` and says when the workspace was already open; the editing prompt tells the model to open each requested workspace once and finish; and a state seen earlier in the delegation is no longer progress. `switchingBackAndForthBetweenWorkspacesIsRememberedAndEndsAsStalled` shows the note after two opens and the stall failure after 30 repeated rounds. A real-model rerun is not done.

## Follow-up: Vim editor errors are results (2026-12-11)

`patternNotFound`, unknown ex commands, empty registers and similar Vim errors were thrown as Action failures, so they appeared in the execution log and as error toasts. They are now results: the receipt has `outcome: "error"`, Vim's wording (`E486: Pattern not found: x`, `E492: Not an editor command: :x`, `E353`, …), an `errorCode` and a fresh reference, and the text is unchanged. The session keeps the message, so the Vim surface shows it in red on its message line and `inspect` reports it until the next command; native key input uses the same path. Stale references, busy callers, capacity, invalid arguments and a missing or unselected workspace stay Action failures. Covered by `vimEditorErrorsAreResultsOnTheMessageLineNotActionFailures` and the updated protected-entry and `viewLines` checks. The Vim prompt budget rose from 6,700 to 6,900 bytes for the guide note.

## Follow-up: plain tool names (2026-12-11)

Delegation 939 (`deepseek-v4.1-flash-1017`) failed with `writer.model.tool.undeclaredName`: after calling `keys_21` correctly, the model answered with the plain name `keys`, but the Responses adapter declares tools as `name_N` and rejected anything else. The decoder now accepts a plain name that equals exactly one declared tool, covered by `aPlainToolNameThatMatchesOneDeclaredToolIsAccepted`; unknown or partial names still fail. Delegation 860 (older build, `qwen4-max`) ended after three `staleReference` retries on Vim edits; since then Vim "not found" errors are results rather than failures, and stale references remain a model error that the per-request editor context already corrects.

## Follow-up: add-and-remove loop on a render error (2026-12-12)

Delegation 1489 ("fix the Fruit Ninja bug", workspace_3) ran 154 messages before the stall guard stopped it. The render reported only `Script error.` for every attempt. WebKit hides the message and location of errors thrown by `file:` scripts, so the model could not learn the cause. It added a "module guard" block to `js/game.js` at line 36, rendered, saw the same error, deleted the block line by line and added it again, about eight cycles. Each cycle returned to an earlier file state, which the stall counter counted slowly, and the advisory still said "changed no file and no render", which was untrue for these rounds.

Changes: the page error recorder now names the failing script (`document.currentScript`, verified in WKWebView with a `file:` page) and adds file, line, column and the first stack lines when the engine provides them; the stall advisory states that restoring an earlier state counts as no progress and points at the diagnostics' script; advisories are at 6 and 12 rounds and the stall limit is 20. Not done: serving workspace files from a same-origin scheme handler, which would expose the real message and line of runtime errors in scripts.
