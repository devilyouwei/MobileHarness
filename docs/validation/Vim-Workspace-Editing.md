# Vim workspace editing validation

Date: 2026-12-08. Host: macOS on Apple silicon, Xcode 27 toolchain (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`), reference Vim 9.1 at `/usr/bin/vim`. Design: [Vim-Workspace-Editing](../requirements/technical/Vim-Workspace-Editing.md). Implementation: [Vim App](../../MobileHarness/Actions/Tree/Vim/README.md).

## Engineering checks

| Check | Command | Result |
| --- | --- | --- |
| Formatting | `swift format lint --strict --recursive MobileHarness Macros Tests Package.swift` | Passed |
| Repository and module boundaries | `scripts/checks/pre-commit`, `python3 scripts/checks/check-modelkit-boundaries.py` | Passed |
| Python regressions, including the Action source index | `python3 -m unittest discover -s scripts/checks -p 'test_*.py'` | Passed, 25 tests |
| Plists | `plutil -lint` as in `check.sh` | Passed |
| Vim target | `swift test --filter VimTests` | Passed, 24 tests; the differential test runs 291 cases |
| Full Swift tests | `./scripts/check.sh` | Failed only in load-sensitive tests outside Vim; see below |
| iOS simulator build | `./scripts/build-ios.sh` | Passed for all five schemes, with Agent, Island and localization resource verification |

`check.sh` runs the whole package: 1,295 tests in the main phase, plus the LiveRuntime and NativePresentation phase, whose 223 tests passed. In three runs, the main phase failed in a different subset of timing-sensitive tests each time:

- `InputDecisionTests`
- `ListeningModeTests`
- `ConversationHistoryTests`
- `GatewayContainerTests`
- `ActionsContainerTests`
- `AgentSpecialistTests`

The same failures occur with every Vim test skipped (`swift test --skip "LiveRuntimeTests|NativePresentationTests|VimDifferentialTests|WriterVimBackendTests|vim"`), and each failing test passed in three consecutive isolated runs. They are pre-existing load-dependent failures, not effects of this change. The prompt budget test failed in the first run because Vim had no budget. Loading Vim adds 6,464 bytes (en) and 6,336 bytes (zh-Hans), and its budget is now 6,550 bytes. The differential suite runs serially to avoid launching 291 Vim processes at once.

## Interpreter conformance

[VimDifferentialTests](../../Tests/Actions/Vim/VimDifferentialTests.swift) runs each case through the Swift interpreter and through `vim -u NONE -i NONE -N -n -es` with the profile options, then compares the final text and the cursor (line and character column). The 291 cases cover:

- motions, searches with offsets, marks, operators with exclusive and linewise adjustment, and text objects including tags
- Insert and Replace keys, Visual operations, registers, undo, redo, dot repeat and increments
- substitution with magic levels, `\zs`/`\ze`, case modifiers and line-break replacements
- `:g`, `:v`, `:normal`, `:m`, `:t`, `:d`, `:sort`, `:j`, `:pu`, ranges with marks and patterns, Unicode text and files without a final newline

All cases match. The first comparison found 19 mismatches. They were fixed in the interpreter: bracket objects with the cursor on a bracket, characterwise selections that end on a line break, zero addresses for `:m`/`:pu`, `:join` cursor, search line offsets, hexadecimal increments and `dw` on an empty line. A few cases were also corrected because the commands fail in Vim as well.

Undo in `vim -es` groups every change made by one `:normal` call. The interpreter keeps the interactive rule, in which each change is its own undo unit. [VimServiceTests](../../Tests/Actions/Vim/VimServiceTests.swift) checks that rule directly.

## Service and Writer business cases

VimServiceTests uses a real ArtifactService and on-disk workspace. It covers:

- commits to the shared draft, saving through the Editor path, stale references and reconciliation with another client's commit
- insertion streams with duplicate and invalid chunk sequences, provisional views, finish replay, undo and cancel
- POSIX-style directories, including empty, moved and deleted directories and the protected entry file
- cross-file search with stale matches, caller-scoped sessions and State publication context
- the native surface following committed sequences and rejecting stale manual input

[WriterVimBackendTests](../../Tests/Agents/Writer/WriterVimBackendTests.swift) runs WriterAgent with the Vim backend through ActionsContainer, Gateway and a scripted control model. It covers all six cases in [writer-workflow-cases.json](../../experiments/writer/datasets/writer-workflow-cases.json):

| Case | Vim operations | Result |
| --- | --- | --- |
| diagram | create, generateInsert, render, finish | Passed; published page contains the SVG flowchart |
| multifile | generateInsert for index.html, openBuffer and generateInsert for style.css and app.js | Passed; exactly three files with the expected bytes |
| partial-resume | search, enter, `ex` substitution of the title, `keys` change of the heading | Passed; only the two titles changed; app.js and style.css are byte-identical |
| file-operations | list, search, move app.js to assets/main.js, `ex` path fix, createFile, insert, read, remove | Passed; files are index.html, style.css and assets/main.js |
| markdown | generateInsert into document.md, render, finish | Passed; at most 20 lines with list, table and code block |
| javascript-repair | insert a throwing app.js, render reports the error, rewrite with `ggcG` generation, render clean | Passed |

A seventh case switches files and jumps twenty times. Every editing request in all cases carried exactly one current Vim context observation. Render results come from a stand-in that reports errors for scripts containing `throw new Error`; this is not WebKit or UI acceptance.

## Not run

- **Real-model runs:** no model credentials were configured (`MH_SMOKE_*` and `MH_WRITER_EVAL_*` were unset), so no Writer run with a real model used either backend. The paired Editor/Vim comparison remains open in the [Vim TODO](../../MobileHarness/Actions/Tree/Vim/TODO.md).
- **Native UI acceptance:** the Vim window was built for the simulator but not run on a simulator or a physical device.
- **Python experiment runner:** the 30 prompt scenarios in `experiments/writer` use a synthetic JSON tool interface and were not run.

## Physical-device trial build (2026-12-10)

The app runtime defaults to Vim for the [physical-device trial](../requirements/technical/Vim-Workspace-Editing.md#physical-device-trial). The build uses `d7ebd234` with the local runtime default change.

| Check | Result |
| --- | --- |
| Writer runtime selection and Vim integration | Passed. The new selection test covered the default, both explicit overrides and an invalid value. The Vim target passed all 24 tests. |
| Full engineering checks | `./scripts/check.sh` failed in `spokenStopUsesTheDecisionResult`, `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles` and `cancellationPersistsReceivedTextBeforeStoppingProducer`. All three passed when rerun individually. The serial runtime phase passed. |
| iOS builds | All five simulator schemes passed. The signed device build and packaged resource checks passed. |
| Device installation | `devicectl` confirmed installation on an iPhone 17 Pro. In-app Writer behavior awaits hands-on validation. |
| Research runner and real-model experiments | Not run. |

## Read-scoped literal replacement

Native service coverage includes hidden buffers, undo, overlapping readable ranges, clipped source, stale and evicted references, empty replacements and no-op receipts. The Writer fixture passes quotes, a literal backslash, a newline, Chinese, $1, & and <Esc> through a model tool call to a published file. It uses an earlier read after switching files and a rejected keys call, and queries the real temporary SQLite tool history.

The paired experiment uses synthetic bubble games, qwen4-max at temperature zero, a 14-request limit per case, reference Vim and Chromium. Each cell has one model run. The first scoring pass required exact status text after ten misses. Both difficulty outputs added a running miss count and were marked failed. Replaying the same saved outputs with a moving bubble probe verified ongoing movement at ten misses and stopped movement at eleven. The corrected check also verifies increasing speed, more spawns over equal time windows, or horizontal spread, rising motion and click removal for the layout case. The synthetic protocol does not exercise the iOS App. The [raw requests, outputs and original scores](../../experiments/writer/results/bubble-repairs-paired-20261212.json) and [gameplay replay](../../experiments/writer/results/bubble-repairs-behavior-20261212.json) are retained separately.

| Goal | Tool set | First edit changed source | Requests | Failed calls | Gameplay |
| --- | --- | --- | ---: | ---: | --- |
| Difficulty and miss limit | Prompt only | Yes | 10 | 1 | Passed |
| Difficulty and miss limit | With replace | Yes | 10 | 1 | Passed |
| Bubble layout | Prompt only | Yes | 10 | 0 | Passed |
| Bubble layout | With replace | Yes | 7 | 0 | Passed |

Engineering validation passed with scripts/check.sh and the focused service and SQLite Writer tests. All five schemes in scripts/build-ios.sh built successfully. Three offline Writer runner tests passed with Playwright, including positive and negative browser controls. Physical-device installation and acceptance were outside this run.

## Visible tab comparison

The service fixture exercised sixteen panes showing different lines in a shared Unicode buffer, the 8 KiB combined limit, weighted allocation, focus changes, empty panes, shared revisions and rollback on invalid line, stale reference and exhausted window capacity. A scripted Writer opened HTML, CSS and JavaScript in three panes and checked the actual dynamic system message. Both focused tests passed.

The opt-in `writerLiveCSSAndJSSplitComparison` case used qwen4-max and a synthetic two-file comparison on the macOS test host. Its five control calls were `workspace.open`, `workspace.open`, `openBuffer`, `splitWindow` and `finish`. The vertical split opened game.js at line 1. The immediately following request contained both CSS and JavaScript source, and the model identified both widths as 320. The run made no file edits. The fixture records tool arguments and request messages in its per-run temporary directory.

All five iOS simulator build schemes passed. The three offline Writer runner regressions passed with Chromium, including the gameplay controls. Physical-device acceptance was not run.

The first full engineering run exceeded the static Vim guide budget in both languages and timed out in one channel scheduler seed. After shortening the guides, the isolated budget and scheduler reruns passed. The final `./scripts/check.sh` passed both phases with the original 6,900-byte guide budget. Loaded Vim added 6,667 bytes in English and 6,784 in Simplified Chinese.

## Developer acceptance

On 2026-12-13 the developer confirmed Vim acceptance and requested removal of its top-level Actions TODO. The confirmation did not specify the device or provide new model comparison measurements.
