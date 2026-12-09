# Vim App

[Development guide](../../AGENTS.md) · [Technical design](../../../../docs/requirements/technical/Vim-Workspace-Editing.md) · [TODO](TODO.md)

Vim edits the active workspace with Vim keys, Ex commands, buffers, windows and tabs. It is a sibling of [Editor](../Editor/README.md) and shares Editor's workspace session through the [WorkspaceDraftAccess](../../Support/Contracts/WorkspaceDraftAccess.swift) contract. The workspace directory `writer/workspace_N` is the whole file system Vim can see. Every path is relative to its root.

## Public interface and ownership

| Node | Actions | States |
| --- | --- | --- |
| Vim | inspect, keys, ex, insert, beginInsert, insertText, finishInsert, cancelInsert, listBuffers, openBuffer, closeBuffer, writeBuffer, listLayout, splitWindow, focusWindow, closeWindow, openTab, focusTab, closeTab, and the workspace lifecycle: searchWorkspaces, createWorkspace, openWorkspace, resumeWorkspace, renameWorkspace, describeWorkspace, saveWorkspace, closeWorkspace, deleteWorkspace, createSavepoint, compareWithSavepoint, restoreSavepoint, previewWorkspace, renderWorkspace, publishWorkspace | workspace, context |
| [Vim.Files](Files/README.md) | listFiles, showTree, setDirectoryExpanded, createFile, createDirectory, moveFile, moveDirectory, deleteFile, deleteTree, findText, openMatch | tree |

VimActionApp declares both Nodes and forwards every Action to one VimService. Composition creates the service over the same ArtifactService instance that Editor uses and installs Vim only when that service exists.

```mermaid
flowchart LR
    Caller[Mounted caller or Writer] --> App[VimActionApp and VimFiles]
    App --> Service[VimService]
    Service --> Draft[WorkspaceDraftAccess: ArtifactService]
    Draft --> Storage[Workspace directory and index]
    Service --> Presentation[VimPresentation]
    Presentation --> Windows[UI WindowState]
```

## Internal flow

```mermaid
flowchart TD
    Action[Action invocation] --> Admit[Admission: one operation per caller, eight overall]
    Admit --> Sync[Sync the session with the caller's draft]
    Sync --> Validate[Validate reference or treeRevision]
    Validate --> Machine[VimMachine on a candidate copy]
    Machine --> Commit[Commit changed text files at the draft generation]
    Commit --> Effects[Run write effects]
    Effects --> Receipt[Receipt with a fresh reference]
    Commit --> Wake[Publish change to observers]
    Wake --> Surface[VimSurfaceModel rereads the latest snapshot]
```

## Source layout

| File | Responsibility |
| --- | --- |
| [VimActionApp.swift](VimActionApp.swift) | Root Node, State readers and `VimStatePublication`, the task-local caller identity for State reads. |
| [VimService.swift](VimService.swift) | Caller sessions, admission, draft synchronization, dispatch, commits, insertion transactions, the `ArtifactStreaming` bridge for Writer and native input. |
| [VimSession.swift](VimSession.swift) | One caller's session: editor state, references, insert transaction, retained receipts and reconciliation with the shared draft. |
| [VimModels.swift](VimModels.swift) | Editor state: buffers, windows, split layout tree, tabs, registers, search, matches and effects. |
| [VimText.swift](VimText.swift) | Buffer text as lines with stable line identities, positions, marks, undo entries and serialization. |
| [VimKeys.swift](VimKeys.swift) | Key notation, stable error codes and resource limits. |
| [VimPattern.swift](VimPattern.swift) | Translation of Vim patterns to ICU regular expressions and substitute replacement expansion. |
| [VimMachine.swift](VimMachine.swift) | Key loop, counts and registers, Normal and Visual dispatch, undo grouping, dot repeat and jumps. |
| [VimNavigation.swift](VimNavigation.swift) | Motions, searches with offsets and text objects. |
| [VimEditing.swift](VimEditing.swift) | Operators and exclusive/linewise rules, registers, put, undo, shifts, joins, case changes and increments. |
| [VimInsert.swift](VimInsert.swift) | Insert and Replace mode keys and literal insertion. |
| [VimExCommands.swift](VimExCommands.swift) | Ex parsing, addresses and ranges, substitute, global, normal, sort and file, buffer, window and tab commands. |
| [VimLayout.swift](VimLayout.swift) | Buffers, splits, window focus by geometry, tabs and workspace path rules. |
| [VimObservation.swift](VimObservation.swift) | Reflected State values and the bounded viewport, workspace and tree projections. |
| [VimSurfaceModel.swift](VimSurfaceModel.swift) | Surface snapshots and the model that follows a session's sequence. |
| [VimPresentation.swift](VimPresentation.swift) | Renderer registration and one Home window per Vim session. |
| [VimWindow.swift](VimWindow.swift) | iOS SwiftUI surface: tab bar, file tree, split panes, status line and key input. |
| [Files](Files/README.md) | The Vim.Files Node, tree projection and structural operations, and cross-file search. |

[Resources](Resources/) owns Vim.xcstrings and the bilingual workflow guides.

## Sessions and the shared draft

VimService keys sessions by the caller's editor identity, the same identity ArtifactService uses. Workspace lifecycle Actions are forwarded unchanged to ArtifactService, so creating, opening, rendering, saving and publishing behave exactly as in Editor. A session is created on the first Vim operation after a workspace opens. It starts with the entry file in one window.

Before each operation, the service reads the caller's draft. When the draft generation has advanced because another client changed it, for example Editor tools, a native save or a savepoint restore, the session reloads changed buffers, unloads buffers of deleted files and keeps windows and cursors within bounds. Reloaded buffers lose their undo history.

A command runs on a copy of the session state. If it changes text files, the service commits the complete text-file set with the generation it read. A conflict maps to `staleReference`. `:w`, `writeBuffer` and `saveWorkspace` save the whole draft. A buffer is dirty while its text differs from the text last loaded or saved in the session. Closing a workspace keeps an unsaved draft recoverable.

## References, receipts and context

Every successful operation returns a receipt with the operation, sequence, mode, path, cursor, changed line ranges and a fresh `vim_ref_N`. Receipts carry no source text. `inspect` and the `context` State return the bounded viewport: up to 40 lines and 8 KiB around the cursor, each line as its number, a tab and the text. Lines over 400 characters are cut with a marker.

A reference records the active window, its buffer and that buffer's content revision. It stays valid for cursor movement and becomes stale when the window or the buffer content changes. Sixty-four references are retained per session. Structural Files operations use `treeRevision` instead, which advances when the set of files or directories changes.

## Interpreter profile

The interpreter implements the command profile in the [technical design](../../../../docs/requirements/technical/Vim-Workspace-Editing.md#4-vim-command-grammar-and-tool-mapping) with the fixed options `shiftwidth=2 expandtab tabstop=8 backspace=indent,eol,start nojoinspaces nrformats=bin,hex hidden` and Vim defaults otherwise. Columns count Swift `Character` values. A key sequence that ends inside a command or in Insert mode fails with `incompleteCommand` and leaves the session unchanged. Any failure discards the whole candidate.

Each normal command, each insertion and each Ex command line is one undo unit. Dot repeat records the keys of the last change, including inserted text. Registers follow Vim: yanks go to `"0`, multi-line deletes shift `"1`–`"9`, small deletes go to `"-`, `"_` discards, uppercase names append. The system clipboard is not exposed.

Patterns are translated to ICU syntax. `\zs` becomes a bounded lookbehind and `\ze` a lookahead. Patterns that would need to match a line break fail with `unsupportedPattern`. In replacements, `\r` and `\n` both insert a line break.

## Literal insertion

`insert` and the begin/insertText/finish transaction insert text exactly as supplied; key notation is never interpreted. When an insertion starts on an empty line, a single trailing line break of the text completes that line instead of opening another one. A streamed transaction holds back a trailing line break until more text arrives, then drops it at finish. One insertion can be open per session; other mutations fail with `editingBusy`. Chunk sequences start at 1. Repeating the last chunk with the same text is accepted once; other sequences fail with `invalidChunkSequence`. Finish commits one undo unit, and repeating finish returns the retained receipt. Cancel restores the text before the insertion.

VimService conforms to `ArtifactStreaming`, mapping `append`, `complete` and `abort` to insertText, finishInsert and cancelInsert. Writer uses this bridge for source generation with the Vim backend.

## State publication

The `workspace`, `context` and `Files.tree` readers project the caller's session. They read the caller from `VimStatePublication.editorID`; a read without it fails, so a reader never projects another caller's session. Writer does not read these States; it calls the internal `inspect` Action before each control request.

## Native surface

VimPresentation observes the service. For each session it keeps a VimSurfaceModel and presents one Home window titled after the workspace. The model coalesces wakes, rereads the latest snapshot and records `appliedSequence`; a hidden window catches up when shown. A window the user closes stays closed for that session.

The surface renders the active tab's split layout, each pane's lines around its cursor, the cursor, Visual selection and search highlights, the file tree and a status line. Keys typed in the input field run through the same command path as the Actions, against the displayed sequence. If the session advanced after the display, the input fails with `staleReference` and the surface rereads. Tapping a file runs `:e path`.

## Limits and failures

| Resource | Limit | Overflow |
| --- | --- | --- |
| Operations | One per caller, eight overall | `vimBusy` |
| Sessions | Eight | `vimCapacity` |
| Layout | 8 tabs, 16 windows, 32 buffers | `vimCapacity` |
| Key or Ex input | 16 KiB | `vimCapacity` |
| Command work | 100,000 steps and 2 seconds | `commandLimit` |
| Insert chunk | 64 KiB | `vimCapacity` |
| Undo | 100 entries and 8 MiB per buffer | Oldest entries evicted |
| Registers | 1 MiB in total | `vimCapacity` |
| Jumps | 100 per window | Oldest evicted |
| Results | 100 entries and 8 KiB | `next` cursor and truncation flag |

Errors use stable codes such as `missingWorkspace`, `missingBuffer`, `staleReference`, `staleTree`, `staleMatch`, `editingBusy`, `closedEditing`, `invalidChunkSequence`, `incompleteCommand`, `unsupportedCommand`, `unsupportedPattern`, `patternNotFound`, `motionFailed`, `invalidPath`, `existingFile` and `protectedEntry`.

Tests: [Tests/Actions/Vim](../../../../Tests/Actions/Vim/README.md) and the Vim backend cases in [Tests/Agents/Writer](../../../../Tests/Agents/Writer/README.md).
