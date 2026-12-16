# Vim App

VimAssembly contributes its presentation worker, shutdown and iOS window registration with the same Vim service.

[Development guide](../../AGENTS.md) · [Technical design](../../../../docs/requirements/technical/Vim-Workspace-Editing.md) · [TODO](TODO.md)

Vim edits the active workspace with Vim keys, Ex commands, buffers, windows and tabs. It is a sibling of [Editor](../Editor/README.md) and shares Editor's workspace session through the [WorkspaceDraftAccess](../Editor/WorkspaceDraftAccess.swift) contract. The workspace directory `writer/workspace_N` is the whole file system Vim can see. Every path is relative to its root.

## Public interface and ownership

| Node | Actions | States |
| --- | --- | --- |
| Vim | inspect, keys, ex, insert, beginInsert, insertText, finishInsert, cancelInsert, listBuffers, openBuffer, closeBuffer, writeBuffer, listLayout, splitWindow, focusWindow, closeWindow, openTab, focusTab, closeTab, and the workspace lifecycle: createWorkspace, resumeWorkspace, renameWorkspace, describeWorkspace, saveWorkspace, leaveWorkspace, closeWorkspace, createSavepoint, compareWithSavepoint, restoreSavepoint, publishWorkspace | workspace, context |
| [Vim.Files](Files/README.md) | listFiles, showTree, setDirectoryExpanded, createFile, createDirectory, moveFile, moveDirectory, deleteFile, deleteTree, findText, openMatch, viewLines | tree |

Vim uses the host-projected editor identity for both native window commands and scheduled calls. VimActionApp declares both Nodes and forwards every Action to one VimService. Composition creates the service over the same ArtifactService instance that Editor uses and installs Vim only when that service exists.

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

[Presentation](Presentation/) — Window bindings render committed session snapshots and release observers during shutdown.

[Engine](Engine/) — The editing engine applies keys and Ex commands to buffers, registers, undo history and layout under the service-owned session.

| File | Responsibility |
| --- | --- |
| [VimActionApp.swift](VimActionApp.swift) | Root Node, State readers and `VimStatePublication`, the task-local caller identity for State reads. |
| [VimService.swift](VimService.swift) | Caller sessions, admission, draft synchronization, dispatch, commits, insertion transactions, the `ArtifactStreaming` bridge for Writer and native input. |
| [VimSession.swift](VimSession.swift) | One caller's session: editor state, references, insert transaction, retained receipts and reconciliation with the shared draft. |
| [VimModels.swift](Engine/VimModels.swift) | Editor state: buffers, windows, split layout tree, tabs, registers, search, matches and effects. |
| [VimText.swift](Engine/VimText.swift) | Buffer text as lines with stable line identities, positions, marks, undo entries and serialization. |
| [VimKeys.swift](Engine/VimKeys.swift) | Key notation, stable error codes and resource limits. |
| [VimPattern.swift](Engine/VimPattern.swift) | Translation of Vim patterns to ICU regular expressions and substitute replacement expansion. |
| [VimMachine.swift](Engine/VimMachine.swift) | Key loop, counts and registers, Normal and Visual dispatch, undo grouping, dot repeat and jumps. |
| [VimNavigation.swift](Engine/VimNavigation.swift) | Motions, searches with offsets and text objects. |
| [VimEditing.swift](Engine/VimEditing.swift) | Operators and exclusive/linewise rules, registers, put, undo, shifts, joins, case changes and increments. |
| [VimInsert.swift](Engine/VimInsert.swift) | Insert and Replace mode keys and literal insertion. |
| [VimExCommands.swift](Engine/VimExCommands.swift) | Ex parsing, addresses and ranges, substitute, global, normal, sort and file, buffer, window and tab commands. |
| [VimLayout.swift](Engine/VimLayout.swift) | Buffers, splits, window focus by geometry, tabs and workspace path rules. |
| [VimObservation.swift](VimObservation.swift) | Reflected State values and the bounded viewport, workspace and tree projections. |
| [VimSurfaceModel.swift](Presentation/VimSurfaceModel.swift) | Surface snapshots and the model that follows a session's sequence. |
| [VimPresentation.swift](Presentation/VimPresentation.swift) | Renderer registration, one Home window per open workspace's Vim session, raising on selection and the window directory used by `Editor.openWorkspaces`. |
| [VimWindow.swift](Presentation/VimWindow.swift) | iOS SwiftUI surface: tab bar, file tree, split panes, status line and key input. |
| [Files](Files/README.md) | The Vim.Files Node, tree projection and structural operations, and cross-file search. |

[Resources](Resources/) owns Vim.xcstrings and the bilingual workflow guides.

## Sessions and the shared draft

VimService keeps one session per open workspace of each editor identity, the same identity ArtifactService uses. The session of the selected workspace is the caller's active session; the others are parked with their buffers, layout, cursors, registers and undo history. Workspace lifecycle Actions are forwarded unchanged to ArtifactService, so creating, resuming, saving, publishing, deselecting and closing behave exactly as in Editor, and `Editor.selectedWorkspace` and `Editor.openWorkspaces` report the selection for both Apps. After `createWorkspace` or `resumeWorkspace` the service parks the previous session and activates the selected workspace's session, creating one with the entry file in one window when none exists. `deselectWorkspace` parks the active session. `closeWorkspace(workspaceID?)` drops the selected or named session, and lifecycle calls drop sessions whose workspace ArtifactService no longer lists in `openWorkspaceIDs`. A Vim lifecycle call does not open an Editor source window; the Vim window shows the session instead. Searching the catalog and deleting works use Editor, and rendering uses [Web](../Web/README.md).

```mermaid
flowchart LR
    Select["resumeWorkspace(B)"] --> Park["Park A's session"]
    Park --> Resume{"B parked?"}
    Resume -->|"Yes"| Active["Activate B's session"]
    Resume -->|"No"| New["New session at the entry file"]
    Active --> Raise["Publish selected: raise B's window"]
    New --> Raise
```

### Windows

VimPresentation keeps one Home window per open workspace, keyed by editor identity and workspace. A content change updates the window's title and subtitle without raising it. Selecting the workspace restores a minimized window and raises it; when the user closed it, selection opens it again, while ordinary changes keep it closed. Closing the workspace closes its window. Native key input applies only to the selected workspace; a parked workspace's window shows its session and rejects input with `notSelected`. `VimWindowDirectory` records each window's reference so `Editor.openWorkspaces` can report `sourceWindowID`.

Before each operation, the service reads the caller's draft. When the draft generation has advanced because another client changed it, for example Editor tools, a native save or a savepoint restore, the session reloads changed buffers, unloads buffers of deleted files and keeps windows and cursors within bounds. Reloaded buffers lose their undo history; a resumed session whose files did not change keeps it.

A command runs on a copy of the session state. If it changes text files, the service commits the complete text-file set with the generation it read. A conflict maps to `staleReference`. `:w`, `writeBuffer`, `saveWorkspace` and `publishWorkspace` save the whole draft. On success Vim updates every open buffer’s saved text and notifies the surface to clear the pane and status line markers. Previewing a draft or failing to publish leaves those markers unchanged. A buffer is dirty while its text differs from the text last loaded or saved in the session. Closing a workspace keeps an unsaved draft recoverable.

## References, receipts and context

Every successful operation returns a receipt with the operation, sequence, mode, path, cursor, changed line ranges and a fresh `vim_ref_N`. Receipts carry no source text. `inspect` and the `context` State return the visible tab: the active viewport and optional `otherViewports` in layout order, up to 40 lines per pane and 8 KiB of numbered text in total. Each populated pane retains its cursor line. Further lines receive double weight in the active pane. Use `splitWindow(reference, orientation, path?, line?)` to open and position a pane atomically at a 1-based line. Text is sampled around each cursor, each line as its number, a tab and the text. Lines over 400 characters are cut with a marker.

A reference records the active window, its buffer and that buffer's content revision. It stays valid for cursor movement and becomes stale when the window or the buffer content changes. Sixty-four references are retained per session. Structural Files operations use `treeRevision` instead, which advances when the set of files or directories changes.

## Interpreter profile

The interpreter implements the command profile in the [technical design](../../../../docs/requirements/technical/Vim-Workspace-Editing.md#4-vim-command-grammar-and-tool-mapping) with the fixed options `shiftwidth=2 expandtab tabstop=8 backspace=indent,eol,start nojoinspaces nrformats=bin,hex hidden` and Vim defaults otherwise. Columns count Swift `Character` values. A key sequence that ends inside a command or in Insert mode fails with `incompleteCommand` and leaves the session unchanged. Any failure discards the whole candidate.

Each normal command, each insertion and each Ex command line is one undo unit. Dot repeat records the keys of the last change, including inserted text. Registers follow Vim: yanks go to `"0`, multi-line deletes shift `"1`–`"9`, small deletes go to `"-`, `"_` discards, uppercase names append. The system clipboard is not exposed.

Patterns are translated to ICU syntax. `\zs` becomes a bounded lookbehind and `\ze` a lookahead. Patterns that would need to match a line break fail with `unsupportedPattern`. In replacements, `\r` and `\n` both insert a line break.

`prepareInsert(reference, entry, instruction)` uses the same guarded transaction as beginInsert and returns ArtifactEditPreparation with a stream ID, cursor context and the instruction. The host streams generated content separately. Invalid instructions fail before opening a transaction.

## Literal insertion

`insert` and the begin/insertText/finish transaction insert text exactly as supplied; key notation is never interpreted. When an insertion starts on an empty line, a single trailing line break of the text completes that line instead of opening another one. A streamed transaction holds back a trailing line break until more text arrives, then drops it at finish. One insertion can be open per session; other mutations fail with `editingBusy`. Chunk sequences start at 1. Repeating the last chunk with the same text is accepted once; other sequences fail with `invalidChunkSequence`. Finish commits one undo unit, and repeating finish returns the retained receipt. Cancel restores the text before the insertion.

VimService conforms to `ArtifactStreaming`, mapping `append`, `complete` and `abort` to insertText, finishInsert and cancelInsert. `settle` cancels an open insertion and settles ArtifactService while keeping the session's workspace focused. Writer uses this bridge for source generation with the Vim backend.

## State publication

`context` includes a `tree` overview: the Explorer rows (root entries plus expanded directories, indented, directories ending in `/`) capped at 20 rows and 1 KiB with `truncated`, so each request shows the project structure; `Files.tree` and `showTree` give the detailed view. The `workspace`, `context` and `Files.tree` readers project the caller's session. They read the caller from `VimStatePublication.editorID`; a read without it fails, so a reader never projects another caller's session. Writer does not read these States; it calls the internal `inspect` Action before each control request.

## Native surface

VimPresentation observes the service. For each session it keeps a VimSurfaceModel and presents one Home window titled after the workspace. The model coalesces wakes, rereads the latest snapshot and records `appliedSequence`; a hidden window catches up when shown. A window the user closes stays closed for that session.

The surface renders the active tab's split layout, each pane's lines around its cursor with syntax colors, the cursor, Visual selection and search highlights, the file tree and a status line. Its content sits in UI's `LandscapeContent`, so a window taller than wide shows the surface rotated to landscape. Each pane snapshot carries per-line highlight spans in character columns from UI's `CodeHighlighter`; the buffer is tokenized from its first line, or from the first visible line above the highlighter's limit, so comments and strings opened above the viewport keep their color. Highlighting never affects text, references or sequences. Keys typed in the input field run through the same command path as the Actions, against the displayed sequence. If the session advanced after the display, the input fails with `staleReference` and the surface rereads. Tapping a file runs `:e path`.

## Limits and failures

| Resource | Limit | Overflow |
| --- | --- | --- |
| Operations | One per caller, eight overall | `vimBusy` |
| Sessions, one per open workspace across callers | Twelve | `vimCapacity` |
| Layout | 8 tabs, 16 windows, 32 buffers | `vimCapacity` |
| Key or Ex input | 16 KiB | `vimCapacity` |
| Command work | 100,000 steps and 2 seconds | `commandLimit` |
| Insert chunk | 64 KiB | `vimCapacity` |
| Undo | 100 entries and 8 MiB per buffer | Oldest entries evicted |
| Registers | 1 MiB in total | `vimCapacity` |
| Jumps | 100 per window | Oldest evicted |
| Results | 100 entries and 8 KiB | `next` cursor and truncation flag |

Errors use stable codes such as `missingWorkspace`, `missingBuffer`, `staleReference`, `staleTree`, `staleMatch`, `editingBusy`, `closedEditing`, `invalidChunkSequence`, `incompleteCommand`, `unsupportedCommand`, `unsupportedPattern`, `patternNotFound`, `motionFailed`, `invalidPath`, `existingFile` and `protectedEntry`.

### Editor errors

A command that fails the way it does in Vim is an editor message, not an Action failure: the pattern was not found (`E486: Pattern not found: x`), the ex command does not exist or is outside the profile (`E492: Not an editor command: :x`), a mark or register is empty (`E20`, `E353`), a range is invalid (`E16`), a buffer or file is missing or exists (`E86`, `E484`, `E13`), the buffer is unsaved (`E37`) or the protected entry file is targeted. The command leaves the text unchanged. The receipt has `outcome: "error"`, the message, its stable `errorCode`, a fresh `reference` and a note, so the model continues without an error toast or execution-log entry. The same text is the session's message, shown in red on the Vim surface's message line and in the `message` field of `inspect` until the next command. Errors from native key input appear on the message line and not as a diagnostic. Protocol problems remain Action failures: stale references and trees, busy callers, capacity, invalid arguments, a missing workspace and an unselected workspace.

Tests: [Tests/Actions/Vim](../../../../Tests/Actions/Vim/README.md) and the Vim backend cases in [Tests/Agents/Writer](../../../../Tests/Agents/Writer/README.md).

Vim.Files.viewLines issues bounded read references for Vim.Files.replaceText. The buffer edit is atomic and preserves the selected window. See the [Files contract](Files/README.md).
