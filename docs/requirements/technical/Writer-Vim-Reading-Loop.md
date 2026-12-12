# Writer Vim Reading Loop

## Status

Implemented; see the [validation report](../../validation/Writer-Vim-Reading-Loop.md). `ChatRequest` limits were raised to 256 messages and 262,144 bytes so the longer history fits. A real-model rerun on the device has not been done.

## Problem

On 2026-12-11 a Writer delegation asked to fix bubble positions in a 360-line `game.js` (Vim backend, `qwen4-max` with reasoning effort `none`). It made 191 `keys` jumps (`1Gzt`, `41Gzt` and `81Gzt` repeated) and no edit before it was cancelled. Causes:

1. Each request carries only the current 40-line Vim viewport, described as replacing every earlier view. Navigation receipts carry no source text and the Vim backend has no line-range read, so the model cannot keep two code regions in view.
2. The control history kept at most 32 messages, dropping the earlier search results.
3. Repetition advice counts consecutive identical calls, and every Vim call carries a fresh `reference`, so alternating navigation never triggers it. No limit applies to rounds that change nothing.

## Changes

| Area | Change |
| --- | --- |
| Vim.Files | New `viewLines(path?, line?, count?)`: up to 200 numbered lines (default 120; a larger count is clamped) of a text file, including unsaved buffer text, capped at 12 KiB, with lines over 400 characters cut. It returns `path`, `firstLine`, `lastLine`, `lineCount`, `revision`, `next` and `text`, and moves no cursor. Writer exposes it as `read` for both backends. |
| Writer prompts | The Vim context describes the active cursor view and the other visible panes in the same tab. Earlier `read` results stay valid while the file's `revision` is unchanged. |
| Writer history | The control history is bounded by 120,000 UTF-8 bytes and 160 messages instead of 48,000 bytes and 32 messages. |
| Repetition advice | Call signatures ignore `reference` and `treeRevision`. |
| Stall limit | In the editing layer a round makes progress when the selected workspace's content fingerprint, its render evidence, the selection or the layer changes, or when the round asks or finishes. After 6 and 12 consecutive rounds without progress Writer adds an advisory; after 20 the delegation fails with `stalled`, keeping the draft. |

Reasoning effort is a model setting and is unchanged.

## Acceptance

- Vim tests cover `viewLines` ranges, unsaved text, limits and errors.
- A Writer workflow test shows that navigation-only rounds receive the advisory and then end the delegation with `stalled`, and that an edit resets the count.
- `./scripts/check.sh` and `./scripts/build-ios.sh` pass. Real-model behaviour is checked separately.
