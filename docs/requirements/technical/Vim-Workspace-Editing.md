# Vim App and parallel Writer editing design

## 1. Purpose and design status

Vim is a standalone Actions App at `Vim`, alongside `Editor`. It owns Vim commands, buffers, windows, tabs, source observations, file-tree interaction and native presentation. Writer can use either App. Develop and evaluate Vim while Editor provides an established comparison path. Replacement follows maturity and comparative evidence as a separate later decision. The [Vim TODO](../../../MobileHarness/Actions/Tree/Vim/TODO.md) tracks delivery.

This proposal defines the naming baseline for implementation and UI adaptation. The user has approved a new sibling directory at MobileHarness/Actions/Tree/Vim. The directory initially contains its documentation and tracking. Source and resource filenames below describe the implementation layout.

The editing model uses source text, Vim motions and Ex commands. Text operations require no AST or symbol index. A model observes the active window, searches or navigates, edits text and receives the resulting window. The interpreter runs in process with a declared profile tested against a pinned Vim version. Native presentation follows the same state transitions.

Today EditorActionApp owns workspace operations, ArtifactFiles declares Editor.Files, ArtifactService coordinates sessions, and ArtifactEditing owns revision-bound mutations. EditorWindow owns its native view. Writer already separates native-tool control requests from source-only generation requests. These form the Editor backend and comparison baseline. The Vim backend introduces VimActionApp, VimService and VimSession with its own editing engine and UI adapter. [Editor implementation](../../../MobileHarness/Actions/Tree/Editor/README.md) · [Files implementation](../../../MobileHarness/Actions/Tree/Editor/Files/README.md) · [Writer workflow](../../../MobileHarness/Agents/Writer/Workflow/README.md)

### 1.1 Implementation decisions

These decisions refine the proposal for the first implementation. Where they conflict with later sections, this subsection governs.

| Topic | Decision |
| --- | --- |
| Interpreter | A pure Swift interpreter implements the declared profile. No third-party editor engine is embedded. Differential tests compare it with a locally installed Vim when one is available. |
| Workspace scope | A workspace is the `writer/workspace_N` directory. Every path is workspace-relative and Vim can create, read, change, move and delete only within that directory. Files and directories under the workspace root form the complete file system visible to Vim. |
| Workspace lifecycle | Vim forwards the workspace lifecycle tools to the shared workspace service through the [WorkspaceDraftAccess](../../../MobileHarness/Actions/Tree/Editor/WorkspaceDraftAccess.swift) contract. Editor and Vim therefore share one caller session, draft, write lease, render evidence and publication path. Vim owns buffers, windows, tabs, cursors, registers, undo, references and its native presentation. |
| Persistence | Each committed Vim change writes the affected files into the shared workspace draft checkpoint, with the same recovery behavior as Editor edits. `writeBuffer`, `:w` and `saveWorkspace` save the whole draft through the shared save path. A buffer is dirty while its text differs from the text last loaded or saved in the Vim session. Closing a workspace keeps an unsaved draft recoverable, matching Editor. |
| Directories | Storage reports and persists empty directories inside the workspace directory. Deleting or moving a file leaves its parent directory in place, like a POSIX file system. `deleteTree` removes the directory itself. |
| Positions | Public lines and columns are one-based. Columns count Swift `Character` values (grapheme clusters), so combining sequences and emoji occupy one column. |
| Literal insertion | `Vim.insert` performs `beginInsert`, `insertText` and `finishInsert` in one call for text supplied by the caller. Use it instead of `keys` for text containing `<`, such as HTML, because key notation interprets names like `<Del>`. |
| State publication | Vim State readers resolve the caller through a Vim-owned task-local publication context. Writer samples the same projection before every control request through the internal `Vim.inspect` Action, which runs with the caller's execution identity. The shared State reader contract is unchanged. |
| Backend selection | WriterAgent receives `WriterEditingBackend` when it is constructed. The initial default was `editor`. The [physical-device trial](#physical-device-trial) uses `vim`. Each execution records the backend in its request history. Switching backends requires a new Writer instance, which keeps tool schemas and references separate. |
| Tests | Engineering tests live in [Tests/Actions/Vim](../../../Tests/Actions/Vim/README.md) and compile in the separate `VimTests` target. That target also contains the Writer business cases for the Vim backend. |

## 2. Vocabulary and identities

| Name | Responsibility and identity |
| --- | --- |
| Workspace | Persistent source project, directory tree, entry file and publication lifecycle. Retain `workspace_N`. |
| VimSession | One caller's editing lifetime in a workspace. Allocate `vim_session_N`. Bind it to the authenticated invocation owner. |
| VimBuffer | Loaded text for a workspace path, revision, saved baseline and undo history. Allocate `vim_buffer_N`. Windows in a session share it. |
| VimWindowState | Logical view of a buffer, cursor, selection and scroll position. Allocate `vim_window_N`. |
| VimTabState | Ordered group of logical windows, split layout and selected window. Allocate `vim_tab_N`. |
| VimViewport | Bounded text projection around the active cursor, with explicit clipping metadata. It is derived from buffer and window state. |
| VimReference | `vim_ref_N`, resolving to an immutable session, window, buffer revision and view revision. Every command revalidates it. |
| VimInsertTransaction | One prepared insertion or replacement with its original text and pending stream. Allocate `vim_editing_N`. |
| VimMatch | Search location and matched buffer or file revision. Allocate `vim_match_N`. Resolve it again before opening. |
| VimSnapshot | Immutable session snapshot carrying `sequence`, resource metadata and visible tab viewports. |
| VimChange | Ordered change notification carrying the committed sequence, cause and affected identities. |
| presentationWindowID | Existing `window_N` of the native Home window host. Maps to the editor surface displaying a selected session. |

A tab groups windows. A window views a buffer and retains its own position. For example, two windows may display the definition and a call site in the same file. Session-local buffer identities reference the existing workspace draft and write lease. Other callers can have read sessions and receive stale-reference failures after a writer commits. [Vim buffers and windows](https://vimhelp.org/windows.txt.html) · [Vim tab pages](https://vimhelp.org/tabpage.txt.html)

Keep IDs stable for their supported lifetime, with separate prefixes for logical editor windows and Home windows. File moves preserve an open buffer's identity and change its path. Closing a logical window retains its buffer. Closing a buffer requires a saved state or an explicit discard request. Closing a tab closes its windows and retains hidden buffers. Closing the final window leaves an empty editor surface that can open another file. Workspace closure releases the session after pending work settles.

## 3. Capability tree and naming conventions

```text
System
├── Editor                            existing App and Editor.Files interface
└── Vim                               independent App
    ├── workspace                    State, active workspace metadata
    ├── context                      State, active editor observation
    ├── searchWorkspaces / createWorkspace / openWorkspace / resumeWorkspace
    ├── renameWorkspace / describeWorkspace / saveWorkspace / closeWorkspace
    ├── deleteWorkspace / createSavepoint / compareWithSavepoint / restoreSavepoint
    ├── previewWorkspace / renderWorkspace / publishWorkspace
    ├── inspect / keys / ex
    ├── insert / beginInsert / insertText / finishInsert / cancelInsert
    ├── listBuffers / openBuffer / closeBuffer / writeBuffer
    ├── listLayout / splitWindow / focusWindow / closeWindow
    ├── openTab / focusTab / closeTab
    └── Files
        ├── tree                     State, bounded visible directory rows
        ├── listFiles / showTree / setDirectoryExpanded
        ├── createFile / createDirectory / moveFile / moveDirectory
        ├── deleteFile / deleteTree
        └── findText / openMatch
```

VimActionApp declares `@Node(path: "Vim", doc: "Vim")`, registers VimFiles as its child, and combines the generated bindings. Composition installs Vim and Editor independently. Each Node owns one catalog and bilingual instructions. Loading Vim exposes its root tools and current context for an explicitly opened session. Loading Vim.Files exposes file operations and tree State. Before opening a file, context has empty viewport metadata. Mount changes control discovery. Workspace and caller lifecycles own cleanup.

Canonical names such as `Vim.keys` identify declarations, invocation history and UI causes. A provider that restricts tool names receives a reversible encoding such as `Vim_keys`. Agents owns that provider mapping. Native tool definitions and Assistant XML calls derive from the same Action declarations. Human-facing labels are localized separately, for example “Next match”, while diagnostic and accessibility identities retain the canonical names.

All tables below describe target names. `?` marks an optional parameter. Workspace selection comes from the authenticated caller's active editor session. There is one current workspace per session. Mutating or focus-changing tools require the specified reference or tree revision. Reads return fresh references. Per-request invocation identity supplies correlation independently of the business IDs.

### 3.1 Workspace tools

Vim uses these root-local names for its own workspace interface. Prefix each with `Vim.`. EditorActionApp supplies the reference vocabulary for project operations. The table specifies Vim behavior, including its buffer save and close semantics. [Editor reference declarations](../../../MobileHarness/Actions/Tree/Editor/EditorActionApp.swift)

| Tool | Principal inputs | Result and editor effect |
| --- | --- | --- |
| `searchWorkspaces` | `query`, `before?` | Paged project metadata. |
| `createWorkspace` | `title?`, `entry?`, existing creation options | Project and session IDs, tree revision, initial editor layout. |
| `openWorkspace` | `workspaceID` | Activate project and restore session layout, initially opening its entry buffer. |
| `resumeWorkspace` | `workspaceID`, existing resume options | Rebind project and reconcile any recoverable draft. |
| `renameWorkspace` | `title` | Update project title and editor title. |
| `describeWorkspace` | `subtitle?` | Update operation subtitle. |
| `saveWorkspace` | none | Save all completed dirty buffers together and report their revisions. Reject while insertion is unfinished. |
| `closeWorkspace` | proposed `discard?`, default false | Reject dirty buffers by default. Explicit discard restores saved baselines before releasing the session. |
| `deleteWorkspace` | `workspaceID` | Use existing inactive-project and lease checks. Retire related layout after deletion. |
| `createSavepoint` | none | Capture completed buffer content and return the existing savepoint reference. |
| `compareWithSavepoint` | `savepoint`, `path?`, `offset?` | Bounded diff. Treat source-bearing comparison results as replaceable editor context. |
| `restoreSavepoint` | `savepoint` | Restore content, invalidate references and refresh all affected views. Reject during an insertion transaction. |
| `previewWorkspace` | none | Display a candidate preview, including generation progress when explicitly requested. |
| `renderWorkspace` | none | Render completed source and return current-revision evidence. |
| `publishWorkspace` | `summary` | Publish using current render evidence and completed source. |

### 3.2 Files tools

File-tree paths are workspace-relative POSIX paths. The root is `.`. `treeRevision` fences structural operations. `after` is a revision-bound page cursor. Sort directories before files and then by stable path order. Binary entries display type, size and path. File content is exposed by the active editor viewport.

| Tool | Inputs | Result and visual effect |
| --- | --- | --- |
| `listFiles` | `path?`, `after?` | Page of child metadata and tree revision. Preserve tree expansion. |
| `showTree` | `path?`, `depth?`, `after?` | Select root, expand requested bounded levels and return visible rows. |
| `setDirectoryExpanded` | `path`, `expanded`, `treeRevision` | Update tree expansion and return the resulting visible rows. |
| `createFile` | `path`, `treeRevision` | Create an empty file, reveal its row and return its path. `openBuffer` selects it for text insertion. |
| `createDirectory` | `path`, `treeRevision` | Persist an empty directory and reveal its row. |
| `moveFile` | `path`, `destination`, `treeRevision` | Move file, update buffer paths, title and tree selection together. Reject destination collision. |
| `moveDirectory` | `path`, `destination`, `treeRevision` | Move subtree with one structural transaction and update all affected open paths. |
| `deleteFile` | `path`, `treeRevision` | Delete a saved file. Reject an active insertion, dirty buffer or protected entry file. Remove associated buffers and choose a surviving view. |
| `deleteTree` | `path`, `treeRevision` | Apply the same checks to the whole subtree before committing. Return removed paths as bounded metadata. |
| `findText` | `query`, `path?`, `caseSensitive?`, `after?` | Search source across workspace files. Return bounded path/line/column metadata and match IDs. |
| `openMatch` | `matchID` | Validate the matched revision, select its file in the active window, jump to the match and return the viewport. |

Workspace search results contain locations and counts. Opening a result supplies surrounding source through Vim.context. `findText` reports truncated or incomplete searches explicitly. Empty directories require a Storage-owned directory representation and migration for existing projects. Derive parent directories from existing paths when migrating. Directory moves and deletes must preserve file/index consistency across interruption. The implementation plan must settle the Storage transaction details before adding these tools. [Workspace storage](../../../MobileHarness/Storage/Database/WriterWorkspaces/README.md)

### 3.3 Vim root editing tools

`reference` always identifies the intended window and current session view. Opening or switching files returns a new reference. Every successful state-changing tool returns an VimReceipt and resulting sequence. Source is projected once as the current context when the Agent prepares its next request.

| Tool | Inputs | Result and visual effect |
| --- | --- | --- |
| `inspect` | none | Read active context and fresh reference, without moving the cursor. |
| `keys` | `reference`, `keys` | Execute a complete Vim key sequence and return final cursor, selection, mode and changed ranges. |
| `ex` | `reference`, `command` | Execute one supported Ex command. Accept an optional leading colon, omit the Enter terminator. |
| `insert` | `reference`, `entry`, `text` | Begin an insertion with `entry`, insert the literal `text` and finish it as one undo unit. |
| `beginInsert` | `reference`, `entry` | Prepare an insertion with a Normal-mode entry that ends in Insert or Replace mode: `i a I A o O gi gI s S C R`, `cc`, `c{motion}` or `c{text object}`, or `c` on an active Visual selection. Return `editingID` and frozen generation context. |
| `insertText` | `editingID`, `chunkSequence`, `text` | Append literal UTF-8 text to the prepared insertion and update its provisional view. |
| `finishInsert` | `editingID` | Commit the insertion as one undo unit, return Normal mode and the resulting viewport reference. |
| `cancelInsert` | `editingID` | Restore pre-insert content and cursor, retire the stream and update the view. |
| `listBuffers` | `after?` | Buffer IDs, paths, revisions, saved/dirty state and displayed-window IDs. |
| `openBuffer` | `path`, `reference` | Open or reuse a buffer in the current window, restoring its remembered cursor for that window. Create the first window if necessary. |
| `closeBuffer` | `bufferID`, `reference`, `discard?` | Release buffer and reconnect affected windows to a surviving buffer or empty view. Default discard is false. |
| `writeBuffer` | `reference` | Save the active completed buffer and update its saved baseline. |
| `listLayout` | none | Tab order, windows, buffer associations, split layout and active IDs. |
| `splitWindow` | `reference`, `orientation`, `path?`, `line?` | `horizontal` or `vertical` split, initially sharing the active buffer unless a path is given. Focus the new window at the optional 1-based line. |
| `focusWindow` | `windowID`, `reference` | Select its containing tab and window, restoring its cursor and viewport. |
| `closeWindow` | `reference` | Close active logical view and select the next surviving view. Retain its buffer. |
| `openTab` | `reference`, `path?` | Create a tab with one window, using the requested or active buffer, then select it. |
| `focusTab` | `tabID`, `reference` | Restore that tab's selected window and viewport. |
| `closeTab` | `reference` | Close active tab's windows and select an adjacent tab. Retain buffers. |

An empty context has a valid session reference with absent buffer/window IDs. It accepts openBuffer and openTab. Cursor-dependent commands fail with `missingBuffer`. Programmatic search and jump controls submit the same typed intents used by `keys` and `ex`.

## 4. Vim command grammar and tool mapping

The table defines the supported profile. Every command maps to a semantic operation and a native UI effect. Unsupported commands return `unsupportedCommand` with a key offset. The Node instructions describe the same profile.

| Command family | Grammar | Semantic operation and visual update |
| --- | --- | --- |
| Character and word motion | `h j k l <Left> <Down> <Up> <Right> <BS> <Space>`, `0 ^ $ g_ \|`, `w W b B e E ge gE`, counts, `f F t T` with a character, repeat find with `;` or `,` | `moveCursor`, move caret and scroll it into view. |
| Line, block and viewport motion | `gg G [count]G [count]%`, `+ - _ <CR>`, `H M L`, `%` bracket match, `{ }` paragraph, `<C-f> <C-b> <C-d> <C-u> <C-e> <C-y>`, `zz zt zb` | `moveCursor` or `scrollViewport`, update visible bounds. |
| Search | `/pattern<CR>`, `?pattern<CR>`, `/pattern/e` and other `/` offsets, `n N`, `* # g* g#`, `:noh` | `search` or `repeatSearch`, update search status, matches and cursor. Search covers the whole buffer and wraps. |
| Marks, jumps and changes | `m{a-z}`, `'{mark}` and `` `{mark} `` including `'<`, `'>`, `''` and `'.`, `<C-o> <C-i>`, `g; g,` | `setMark` or `jump`, restore the target position. |
| Operators | `d c y < > gu gU g~`, doubled forms (`dd cc yy << >> guu gUU g~~`), counts, motions and text objects `iw aw iW aW ip ap`, quotes `i" a" i' a'` and the backtick pair, brackets `i( a( ib i) i{ a{ iB i} i[ a[ i] i< a< i>` and tags `it at` | `deleteText`, `changeText`, `yankText`, `shiftText`, `caseText`. Preserve characterwise/linewise register type. |
| Local editing | `x X D C s S Y p P gp gP J gJ r{char} R ~ <C-a> <C-x> &` | `editText`, update buffer and cursor. |
| Literal key insertion | `i a I A o O gi gI`, inserted key text, `<CR> <Tab> <BS> <Del> <C-w> <C-u> <C-r>{register} <Esc>` | `insertText`, render the new text and final caret. Complete inline insertion returns to Normal. |
| Visual editing | `v V gv o`, motions and text objects, `d x X c s y > < ~ u U r{char} J gJ p P D C S R Y :`, `<Esc>` | `selectText`, render characterwise or linewise selection. A selection may persist across calls. |
| Undo, repeat and registers | `u`, `<C-r>`, `.`, `"{a-z}`, `"{A-Z}` append, unnamed `""`, `"0`, `"1`–`"9`, `"-`, black hole `"_`, read-only `".`, `"/`, `":` | `undo`, `redo`, `repeatChange`, update content and register metadata. The system clipboard is not exposed. |
| Ex addresses | `:42`, `:$`, `:.+5`, `:'a`, `:/pattern/`, `:?pattern?`, `%`, `'<,'>`, ranges with `,` and `;` | `jump`, move cursor and window. |
| Ex editing | `:[range]s/pattern/replacement/[g i I n e &] [count]`, `:&`, `:[range]d [x]`, `:[range]y [x]`, `:[range]m {address}`, `:[range]t {address}` and `:co`, `:[range]> :[range]<`, `:[range]j`, `:[range]normal {keys}`, `:[range]g/pattern/{command}` and `:v`, `:[range]sort [i n u r]`, `:[line]r {path}`, `:[line]pu [x]` | `substitute` or `editText`, report counts and changed ranges. |
| Buffer operations | `:e path`, `:e!`, `:enew`, `:b N`, `:bn`, `:bp`, `:ls`, `:buffers`, `:bd [N]`, `gf` | Route to the same open/list/close buffer implementation used by tools. `N` is the session's displayed buffer ordinal. |
| Window operations | `:sp [path]`, `:vs [path]`, `:new`, `:vnew`, `<C-w>h/j/k/l/w/W/p/s/v/c/q/o`, `:close`, `:only` | Route to split/focus/close window operations. |
| Tab operations | `:tabnew [path]`, `:tabe path`, `gt gT`, `:tabn`, `:tabp`, `:tabclose`, `:tabonly` | Route to open/focus/close tab operations. |
| Write and quit | `:w`, `:wa`, `:q`, `:q!`, `:qa`, `:wq`, `:x`, `ZZ`, `ZQ` | Save the workspace draft, close the active view, or save then close. |
| Undo and listing Ex commands | `:u`, `:red`, `:marks`, `:reg`, `:jumps`, `:changes` | Return bounded metadata. |
| Find across files | `:grep {text}`, `:vimgrep /{pattern}/`, `:cn`, `:cp`, `:cc N` | Route to Files.findText and openMatch. |

Counts multiply according to Vim rules. Ex ranges include a line address, `.`, `$`, `%`, marks, pattern addresses, inclusive comma ranges and signed offsets. `%` addresses the entire buffer. The viewport bounds limit text returned to the model. Explicit command scope determines the text searched or changed, including offscreen ranges. Whole-buffer substitution therefore works from a local view, with revision checks and bounded result metadata.

Fixed options match a Vim started with `-u NONE -N` plus `shiftwidth=2 expandtab tabstop=8 backspace=indent,eol,start nojoinspaces nrformats=bin,hex hidden`. Other options keep the Vim defaults: `noautoindent`, `wrapscan`, `noignorecase`, `startofline`, `selection=inclusive` and `whichwrap=b,s`. A file without a final newline keeps that property when written. Differential tests use these options.

Patterns follow Vim magic syntax with `\v`, `\m`, `\M` and `\V` modes, `\c` and `\C`, `\< \>`, `\( \) \%( \|`, `\+ \? \= \{n,m} \{-}`, character classes and escapes such as `\s \d \w \a \l \u \x`, and `\zs` and `\ze`. A pattern that must match a line break, such as `\n` or `\_s`, returns `unsupportedPattern`. Replacements support `&`, `\0`–`\9`, `~`, `\u \U \l \L \e \E`, `\t` and `\r`. As a documented deviation, `\n` in a replacement also inserts a line break. In `:normal`, the argument uses the same key notation as `keys`, and an unfinished Insert ends as if `<Esc>` followed. [Vim motion grammar](https://vimhelp.org/motion.txt.html) · [Vim substitution](https://vimhelp.org/change.txt.html) · [Ex ranges](https://vimhelp.org/cmdline.txt.html) · [Vim patterns](https://vimhelp.org/pattern.txt.html)

Command chains with `|`, shell escapes, external scripts, plugins, `:set` and other configuration, macros (`q`, `@`), folds, completion, spelling, `=` and `gq` formatting, sentence motions and objects, and blockwise Visual mode are outside the profile. A terminal can execute a supported instruction with `keys`; the interpreter parses that instruction once into an VimCommand. Ex aliases and named tools reach the same command execution path.

## 5. Tool calls and generated text

### 5.1 Routing contract

| Input channel | Interpretation | Owner and destination |
| --- | --- | --- |
| Native tool-call event | Resolve canonical function and typed arguments after the full call arrives. | Agent adapter to Actions. |
| Assistant XML Action | Parse through the existing Function Token grammar and frozen catalog. | Assistant adapter to the same Actions handler. |
| Ordinary control-response text | Conversation or role commentary. | Agent's existing text output route. |
| `keys` argument | Vim command notation, including inline Insert text and special key names. | Vim command interpreter. |
| `ex` argument | One Ex command. | Vim command interpreter. |
| `insertText.text` argument | Literal source characters. Newlines and tabs have their ordinary text values. | Existing insertion transaction. |
| Writer source-generation text event | Literal source chunk associated with one prepared `editingID`. | Writer's owned content request to the insertion stream. |

Routing depends on the typed request phase and function, even while the editor reports Insert mode. Text such as `:w`, `<Esc>`, XML-looking tags, JSON or Markdown fences in the literal source channel becomes file content. Finish and cancellation travel through typed controls. [Vim Insert behavior used by the command interpreter](https://vimhelp.org/insert.txt.html)

`keys` accepts sequences such as `ciwnewName<Esc>` for short changes. `<lt>` represents a literal less-than sign in key notation. The transport decodes JSON or XML escaping once, then the key interpreter recognizes tokens. Literal insertion bypasses key-token and Function Token parsing. Validate complete native arguments before dispatch. Assistant XML literal arguments escape `<`, `>` and `&` at the transport boundary.

### 5.2 Short edits

```text
Vim.keys(reference="vim_ref_7", keys="/oldName<CR>")
  -> context at match, reference="vim_ref_8"
Vim.keys(reference="vim_ref_8", keys="ciwnewName<Esc>")
  -> changed range, Normal mode, reference="vim_ref_9"
Vim.ex(reference="vim_ref_9", command="%s/oldName/newName/g")
  -> replacement count, updated active viewport
```

The same key call has these transport representations.

```json
{"name":"Vim_keys","arguments":{"reference":"vim_ref_8","keys":"ciwnewName<Esc>"}}
```

```xml
<Vim.keys reference="vim_ref_8" keys="ciwnewName&lt;Esc&gt;"/>
```

A literal `insertText` call can carry `text="<Vim.ex command=\":w\"/>"`. Its characters enter the prepared buffer exactly as supplied after transport decoding.

Each call validates its original reference. Pure text and navigation commands evaluate on a candidate state and commit as one transaction. Commands with persistence or closure effects execute as a standalone call through `ex` or the named tool. Reject a key batch mixing those effects with other operations before executing it. A sequence may end in Normal or Visual mode. A dangling operator, unfinished search, incomplete Ex line or unfinished inline Insert returns `incompleteCommand` and discards the candidate.

Vim.Files.viewLines issues a session-local read reference for the visible source spans. Vim.Files.replaceText uses path, reference, oldText and newText to replace exactly one literal occurrence in those spans. Writer exposes this as replace. Numbering, omission markers and hidden suffixes cannot participate. Keep up to 64 reads in FIFO order, independently of cursor references. A changed file invalidates prior reads. A successful change makes one undo unit in the target buffer and keeps window focus. Stale, absent and ambiguous matches have separate diagnostics. Writer owns edit routing and bilingual guidance. Cover tool JSON, history, focus and undo in the existing Vim and Writer tests and compare prompt-only and literal-tool repairs with browser assertions on synthetic games.

### 5.3 Generated insertion

Writer introduces a role-local `generateInsert(reference, entry, instruction)` tool. It belongs to the Writer role and is exposed by the Vim backend. Writer owns model selection, prompting, retry and source-generation completion. It calls the Vim lifecycle below through the selected backend streaming port. Direct clients may use the same Actions to supply literal content themselves.

```text
Control request with native tools
  generateInsert(reference, entry="ciw", instruction="...")
    beginInsert(reference, entry) -> vim_editing_N + frozen active viewport
    Source request with no tool definitions
      text delta -> append(vim_editing_N, chunkSequence, literalText)
      text delta -> append(vim_editing_N, chunkSequence, literalText)
      finished(stop) -> finishInsert(vim_editing_N)
    -> one terminal result paired with the original generateInsert call
```

Add the cursor, insertion target and visible context to the source request. Use the latest viewport even when the broader task has visited several files. Source request history retains task intent and compact operation summaries. `WriterContentGeneration` already provides separate requests and typed stream completion. Provide a Vim adapter for its prepare/append/complete/abort ports. The Vim source request uses the single-viewport contract. The Editor adapter retains its existing content-generation context for comparison. [Existing content generator](../../../MobileHarness/Agents/Writer/Workflow/Editing/WriterContentGeneration.swift) · [Streaming contract](../../../MobileHarness/Actions/Tree/Editor/ArtifactStreaming.swift)

`beginInsert` captures the old text for change operations but keeps it recoverable. Appended chunks update a provisional buffer overlay and its cursor, allowing the UI to show generation. `finishInsert` commits one buffer revision and undo unit. `cancelInsert`, provider failure, length exhaustion, a missing terminal event or an unexpected tool call from the content request restores the original candidate. Persist interrupted provisional content in the recovery journal when needed, labeled as uncommitted. A new process requires explicit recovery before continuing.

One session admits one open insertion. Other mutations and layout changes return `editingBusy`. Inspect remains available. Cancel joins append work before restoring state. Chunk sequence numbers begin at one. Repeating the most recently acknowledged chunk with identical bytes returns its receipt, changed bytes or skipped sequence returns `invalidChunkSequence`. A retired transaction returns `closedEditing`. Completion retries return the retained terminal receipt while it remains in the session's bounded terminal history. After uncertain delivery, inspect before regeneration.

## 6. Model context and native presentation

### 6.1 Shared snapshot names

The following fields form the naming contract for Action State, receipts, native view models and tests. Domain models remain owned by Actions.Vim.

```text
VimSnapshot
  sessionID, workspaceID, sequence, treeRevision
  activeTabID, activeWindowID, activeBufferID
  mode                         normal | visual | visualLine | insert
  buffer                       bufferID, path, bufferRevision, savedRevision, dirty
  buffers                      bounded IDs, paths, dirty flags and active marker
  cursor                       line, column, preferredColumn
  selection                    anchor, head, kind
  viewport                     firstLine, lastLine, rows, clippedBefore, clippedAfter
  search                       pattern, direction, matchRange, wrapped, status
  insert                       editingID, phase, chunkSequence, provisionalRevision
  undo                         undoDepth, redoDepth
  registers                    selectedName and bounded name/type/size metadata
  marks                        bounded names and positions
  jumps                        currentIndex and retainedCount
  layout                       tabs, windows, splits
  tree                         selectedPath, expandedPaths, visibleRows, next
  lastChange                   operation, affectedIDs, changedRanges, message
  reference

VimChange
  sessionID, sequence, operation, affectedIDs
  origin                       modelTool | nativeInput | sourceStream | recovery
  invocationID                 optional execution correlation

VimReceipt
  operation, sequence, outcome, reference
  affectedIDs, changedRanges, matchCount, savedRevision, error

VimPresentationStatus
  presentationWindowID, sessionID
  appliedSequence, phase       visible | hidden | detached | failed
  diagnostic
```

VimCommand is the typed semantic request produced by key/Ex parsing or native input. Its cases use the operation names in sections 4 and 6.3 and carry validated targets and arguments. Tool handlers invoke the same cases as their Ex aliases. A command that expands into several text operations publishes one VimChange for the completed batch and its affected ranges.

The model projection of Vim.context contains active IDs, buffer metadata, cursor, selection, bounded visible panes and search status. Layout and tree queries return bounded metadata. The native projection may render every pane in the selected tab from the same session snapshot. Source projections remain explicit about their bounds. Public positions use one-based lines and one-based `Character` columns. UIKit adapters convert to UTF-16 ranges. Test combining characters, emoji, tabs, CRLF and final newlines.

`Vim.workspace` exposes project and lifecycle metadata. `Vim.Files.tree` exposes the selected directory rows. `Vim.context` owns the visible tab’s source viewports. Each bound State observes the owner's committed changes through ActionStateChanges. Context reads have no mutation effects. The root exposes metadata for sessions explicitly opened by the caller. [State observation contract](../../../MobileHarness/Actions/Support/Contracts/README.md#observing-installed-state)

### 6.2 One observation of the visible tab

Each Writer control request samples the current tab from one Vim session snapshot. The top-level viewport and reference belong to the active window. Each other visible pane contributes its window ID, buffer identity, revision, cursor and numbered viewport in layout order. Empty panes retain their IDs. Single-pane snapshots omit `otherViewports`. The combined viewport text budget is 8 KiB. Reserve a numbered cursor line per populated pane, then allocate remaining bytes with double weight for the active pane and redistribute unused capacity. Long lines may be shortened at a Unicode boundary with a visible marker. The UI and observation use the same window identities and scroll positions.

`splitWindow(reference, orientation, path?, line?)` opens the optional workspace-relative file and positions the new window at the start of the optional 1-based line in one commit. Invalid positions or stale references leave the session intact. Writer retains a single trailing dynamic system message; file read references and tool evidence follow their existing contracts.

The Vim Action declaration, service and observation builder own this change. Update the Vim and Writer workflow READMEs, both prompt languages, and the service and request-level tests. Acceptance covers same-buffer and cross-file splits, focus and tab changes, failed split rollback, and bounded Unicode content across sixteen panes.

### 6.3 Visual linkage

```mermaid
flowchart LR
    Calls[Tool calls and XML Actions] --> Commands[VimCommand]
    Input[Native editor intents] --> Commands
    Commands --> Session[VimSession]
    Text[Writer literal source stream] --> Session
    Session --> Snapshot[VimSnapshot and sequence]
    Snapshot --> Context[Visible tab viewports]
    Snapshot --> Surface[VimSurfaceModel]
    Surface --> Tree[File tree and tabs]
    Surface --> View[Text, caret, selection and matches]
    Surface --> Receipt[Applied presentation sequence]
```

| Intent or tool | Committed operation | Required visualization |
| --- | --- | --- |
| Open file / openMatch / `:edit` | `openBuffer` | Reveal selected tree row, change active path, display text and caret. |
| `42G`, `gg`, mark jump | `moveCursor` or `jump` | Move caret, scroll to location, update line indicator. |
| Search / `n` / `N` | `search` | Update search field, highlight visible matches and current match, reveal caret, report wrap/no-match. |
| Edit / substitute / paste | `editText` | Update source and dirty marker, show resulting caret and bounded changed ranges. |
| begin/append/finish/cancel | `beginInsert` / `appendInsert` / `finishInsert` / `cancelInsert` | Show Insert mode and provisional source, follow growing caret, settle or restore text. |
| Split / tab selection | `splitWindow` / `focusTab` | Rebuild layout by stable IDs and restore each window's viewport. |
| File move / directory change | `movePath` / `changeTree` | Update tree, paths and titles in one snapshot. |
| Undo / redo | `undo` / `redo` | Restore content and cursor, recompute dirty state and invalidate render evidence. |
| Write | `writeBuffer` / `saveWorkspace` | Update saved revision and dirty marker after persistence succeeds. |
| Failure | Failed VimReceipt | Display the actual error beside the current editor state. |

VimSurfaceModel subscribes to the session before its initial snapshot read. Notifications carry a sequence and at most one pending wake signal. The surface rereads the latest snapshot, applies it on the main actor and reports `appliedSequence`. Intermediate display snapshots can be coalesced. Every command retains its own execution result. Semantic completion occurs when the session commits. Presentation status separately records whether the visible surface has applied that sequence. A hidden view retains the latest snapshot and catches up on return. UI animation success never establishes persistence success.

The native editor initially follows the active model session. A manual cursor move or edit submits a typed intent with the displayed reference and advances the same view revision. An in-flight model command then fails if that reference has become stale. During an insertion stream, a user can cancel the insertion before taking control. Native inspection can also use an independent read session. The surface records which session it follows explicitly. Local rendering callbacks tagged with an already-applied sequence must not resubmit commands, preventing feedback loops.

Vim file tree, text, status, tabs and search rendering belong to Actions/Tree/Vim. VimPresentation registers a separate content renderer through the generic Home window host. EditorWindow provides the existing backend surface. A native surface records its backend and session explicitly. [Editor reference view](../../../MobileHarness/Actions/Tree/Editor/Presentation/EditorWindow.swift) · [UI window host](../../../MobileHarness/UI/Components/Window/README.md)

### 6.4 Current State delivery and the Writer integration gap

Actions and States are sibling declarations in a capability Node. Action declarations reflect callable names, arguments and documentation. State declarations reflect schemas and their reader values. A native function schema carries the Action input contract. The Agent message builder must separately include State observations in the model request.

The current implementation has the following behavior.

| Path | Current behavior |
| --- | --- |
| Assistant | AgentChatContextBuilder requests a sampled tree before generation. ActionTreePrompt.sampled invokes mounted State readers and embeds their values in the Actions reflection. Assistant places that reflection in its system instructions. |
| Writer tools | WriterControlDomain.projection uses mount.view, toolContexts and instructions. It returns a registry and static instructions. It does not call treeSnapshot or sample State readers. |
| Writer feedback | WriterWorkflow executes calls and appends their observations as tool-role messages paired by call ID. The next request sees those results. |
| Writer refresh | WriterTools.refresh currently flushes the artifact preview. It provides no State observation to the request builder. |
| Editor | Current Editor and Editor.Files declare Actions and have no public States. Vim owns the three new State paths in this design. |

[Assistant context builder](../../../MobileHarness/Agents/Support/Chat/AgentChatContextBuilder.swift) · [State sampler](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionTreePrompt.swift) · [Writer projection](../../../MobileHarness/Agents/Writer/Workflow/WriterToolProjection.swift) · [Writer control loop](../../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterControlLoop.swift) · [Writer port binding](../../../MobileHarness/Agents/Writer/Workflow/Editing/WriterEditingOperations.swift)

### 6.5 State publication and session binding

The current BoundAppState reader is a zero-argument closure bound to an application owner. The shared installed catalog supplies those bindings. A session-specific mount selects visibility, but does not automatically retarget a Vim reader to a caller's editing session. The current shared-State contract and this proposal's caller-specific view require an explicit publication extension before implementation. [Bound readers](../../../MobileHarness/Actions/Support/Contracts/ActionStateSchema.swift) · [Current State contract](../../../MobileHarness/Actions/Support/Contracts/README.md#multimodal-state-interface)

Vim keeps zero-argument State readers and resolves the caller through `VimStatePublication`, a Vim-owned task-local that carries the caller's editor identity. A host that samples Vim State for a caller wraps the read in `VimStatePublication.reading(editorID:)`. Vim captures one immutable snapshot for that caller and projects its three readers from it. Application-wide State readers keep their ordinary binding. Writer does not read these States directly. It calls the internal `Vim.inspect` Action, which runs with the caller's execution identity and returns the same projection as `Vim.context`.

The shared capability-tree publication contract is unchanged. Schema and canonical paths remain owned by the App Node. The model supplies ordinary operation arguments and receives references. Caller/session binding comes from the execution host. An unscoped read of a session-owned State must report the missing publication context. Never select the most recently active caller implicitly.

| State path | Request projection from the same captured snapshot |
| --- | --- |
| `Vim.workspace` | Selected workspace ID/title/entry, editor session ID, lifecycle and saved/draft facts. |
| `Vim.Files.tree` | Tree revision, selected path, bounded visible rows, expansion state and pagination. |
| `Vim.context` | Common sequence/reference, open-buffer metadata, active tab/window/buffer, mode, cursor, selection, visible pane viewports, search status, insertion progress and bounded undo/register/mark metadata. |

Full buffer text, undo text and register payloads remain in their runtime owners. The normal State projection contains the visible tab’s source panes and metadata needed to decide the next command. Broader buffer/layout metadata can be paged through the existing listing tools. Hidden buffers contribute identity and dirty state. Reading State does not load additional files or move a cursor.

All three Vim projections carry the same `sessionID` and `sequence`. Their common captured snapshot prevents a mode from one edit being paired with text from a later edit. Other Apps retain their own sampling consistency contracts. Empty library mode supplies empty editor facts. Closing the session invalidates its publication and references. A failed editor sample reports an error and prevents a dependent editing request from using an earlier viewport as current.

### 6.6 Writer request cycle and real-time updates

`WriterTools.sampleContext` is an optional asynchronous port bound by WriterWorkspaceOperations. The Vim backend binds it to the internal `Vim.inspect` Action and returns the rendered context, including its sequence. The Editor backend leaves it unset and preserves its existing tool definitions, instructions and observation path. Node instructions stay once in the stable system context.

Immediately before every control ChatRequest in the editing domain, WriterWorkflow calls sampleContext when it is bound. The observation is appended to that request only and never stored in the message history, so each request carries exactly one current editor observation. The Editor branch supplies its existing context without introducing Vim States. Take tools and States from the same frozen mount publication. Apply history compaction first, then add the fresh bounded observation so it cannot be dropped as old history. Count the observation against the request budget. Preserve tool-call/result pairs when replacing older source-bearing history.

```text
Request N
  tools       reflected Vim Actions for the selected Writer backend
  messages    role instructions + goal + paired call history
              + current Vim State observations at sequence 40

Model emits Vim.keys(reference=vim_ref_40, keys="42G")
  Actions validates reference and commits cursor/view changes
  VimSnapshot.sequence becomes 41
  State change notification wakes subscribed presentation consumers
  Tool result records completed jump and sequence 41

Before request N+1
  Writer awaits terminal results for the issued calls
  sampleContext captures the latest Vim snapshot, at least sequence 41
  replace old dynamic observation with sequence 41 or a later valid snapshot
  model sees line 42, its surrounding text, current mode and new reference
```

A command result reports what that invocation completed. The subsequent State sample reports the latest observable editor state. A manual edit may advance the sequence again before sampling. The next request uses that newer coherent snapshot. A change after sampling can make a generated call stale, and execution returns staleReference for a subsequent refresh. Dependent calls should be issued in separate model requests when they need references created by an earlier call.

ActionStateChanges is a wake notification, and the subscriber rereads its owner. UI consumers can update during model generation. The provider request holds its frozen input until that request completes. New state enters the next model request. State notifications alone do not start another inference or append arbitrary text to an active provider stream. An idle Writer retains the latest state and samples when its normal workflow resumes.

Source-only generation captures its viewport at beginInsert and keeps that request fixed. Each awaited append advances provisional state for native display. Successful finishInsert returns control to the Writer loop, whose next sample includes the final buffer and Normal mode. Tool errors, cancellation and manual takeover follow the same next-request refresh boundary. Model request records store the sampled sequence and State paths so runtime logs can show exactly which editor state the model used.

Acceptance must verify a newly added State appears in Writer messages without an explicit model read call, that refresh alone still has only its preview role, and that two concurrent Writer sessions capture their respective file/viewport. Test a failed State read, a close during publication, a manual change between tool completion and sampling, and stream-progress updates during a frozen source-generation request.

## 7. Sibling source directory layout

The approved Vim directory is a sibling of Editor. The root owns Vim lifecycle, commands, state and presentation. Files owns the Vim.Files child. The implemented layout is:

```text
MobileHarness/Actions/Tree/
  Editor/                            existing Editor backend; ArtifactService implements WorkspaceDraftAccess
  Vim/
    README.md / TODO.md
    VimActionApp.swift               root Actions, States and VimStatePublication
    VimService.swift                 caller sessions, admission, sync, commits, insertion, streaming bridge
    VimSession.swift                 session state, references, insert transaction, reconciliation
    VimModels.swift                  editor state, windows, split layout, tabs, registers, effects
    VimText.swift                    buffer lines with identities, marks, undo entries
    VimKeys.swift                    key notation, error codes, limits
    VimPattern.swift                 Vim pattern translation and replacement expansion
    VimMachine.swift                 key loop, Normal and Visual dispatch, undo grouping, dot repeat
    VimNavigation.swift              motions, search, text objects
    VimEditing.swift                 operators, registers, put, undo, shifts, joins, increments
    VimInsert.swift                  Insert and Replace mode, literal insertion
    VimExCommands.swift              Ex parsing, ranges and commands
    VimLayout.swift                  buffers, windows, tabs, path rules
    VimObservation.swift             reflected State values and bounded projections
    VimSurfaceModel.swift            surface snapshots and the sequence-following model
    VimPresentation.swift            renderer registration and window lifecycle
    VimWindow.swift                  iOS SwiftUI surface: tabs, tree, panes, status line, key input
    Resources/                       Vim.xcstrings and bilingual guides
    Files/
      README.md
      VimFiles.swift                 child Actions and State
      VimFileTree.swift              tree projection and structural operations
      VimFileSearch.swift            bounded cross-file search
      Resources/                     Vim.Files.xcstrings and bilingual guides
MobileHarness/Actions/Tree/Editor/WorkspaceDraftAccess.swift   shared draft port
MobileHarness/Agents/Writer/Workflow/WriterEditingBackend.swift      backend selection
Tests/Actions/Vim/                   differential, engine and service tests (VimTests target)
Tests/Agents/Writer/WriterVimBackendTests.swift                      Writer business cases on Vim
```

Actions/AGENTS.md applies to the subtree. The root catalog uses `keys.doc`, `keys.parameters.reference.doc` and `context.fields.mode.doc` in Vim.xcstrings. The child uses App-relative `Files.findText.doc` in Vim.Files.xcstrings. Node summaries use `Vim.summary` and `Vim.Files.summary`. UI operation IDs and diagnostic names use the corresponding canonical paths.

VimService binds the existing workspace session, source-file operations and write leases through the WorkspaceDraftAccess port. Both Apps operate on the same persisted workspace format. Each owns its buffers, commands, references and recovery namespace. Reuse existing public storage and presentation contracts. When reuse requires exposing a currently private Editor mechanism, define and review a narrow port at its owner and test behavior for both callers. Keep business code in its owning App and preserve the Support target boundaries. Vim calls its own handlers for its Actions.

Writer/Workflow adds WriterEditingBackend.swift and adapts WriterControlDomain, WriterTools, WriterContentGeneration and WriterLocalTools to select the corresponding adapter. Writer/Output records the backend in request and result presentation. Assistant mounts either App by canonical path. Actions/Support/Contracts and CapabilityTree own the proposed request-bound State publication mechanism. Composition binds Vim's service and renderer independently. Storage's existing owners implement any required directory persistence extension. Tests reuse existing Actions and Agents/Writer directories. Register the new App, resources, documentation exclusions and Xcode navigation when implementation lands.

## 8. Transactions, ownership and limits

VimService owns authenticated Vim sessions. Storage supplies the shared workspace write lease used by both Vim and Editor. VimSession serializes all cursor, layout and text changes for its caller. Pure commands evaluate a complete candidate and publish one sequence after successful commit. A failed parse or stale reference leaves the previous candidate intact. Session serialization also applies to direct concurrent Tools and native intents. Admit one mutation at a time with immediate `vimBusy` on overlap. Use an initial Vim service admission bound of eight operations without a waiting queue.

Buffer state distinguishes `bufferRevision` from `savedRevision`. Completed edits are recoverable dirty drafts. `writeBuffer` persists one buffer and advances its saved baseline. `saveWorkspace` persists all completed dirty buffers. Implement Vim dirty drafts in its own recovery namespace and apply completed source writes through the shared workspace lease. Editor continues using its existing checkpoint lifecycle during coexistence. Storage extensions must preserve its persisted-file behavior. Verify saved files can be reopened by either App and reject stale snapshots after cross-backend writes. Render evidence tracks the exact draft revision being rendered, and any subsequent change invalidates it.

Undo history is buffer-owned. Registers, last search and repeat command are session-owned. Windows own cursors and remembered positions. A buffer change transforms positions in every window referencing that buffer, invalidates match references and publishes one consistent snapshot. A failed transform clamps the cursor to a valid character boundary and clears an invalid selection explicitly. Workspace savepoint restoration invalidates affected undo branches. Dirty buffers can survive hidden windows. Caller shutdown cancels and joins insertion work, journals recoverable drafts and releases leases.

Proposed initial limits are tunable implementation values with explicit overflow behavior.

| Resource | Initial limit | Overflow policy |
| --- | --- | --- |
| Active source view | 40 lines and 8 KiB encoded text | Center around cursor and mark clipped edges. |
| Tree or match result | 100 entries and 8 KiB | Revision-bound next-page cursor, explicit truncation. |
| Session layout | 8 tabs, 16 windows, 32 buffers | Reject new allocation with `vimCapacity`. |
| Key/Ex input | 16 KiB | Reject before execution. |
| Command work | 100,000 primitive steps and a 2-second cooperative budget | Abort candidate with `commandLimit`. Search scans use the same cancellation budget. |
| Insert chunk | 64 KiB | Backpressure awaited append calls. Reject oversized chunks. |
| Dirty drafts and recovery | Existing 8 MiB journal budget | Reject growth with `recoveryCapacity`, preserve recoverable content. |
| Undo | 100 entries per buffer and 8 MiB total per session | Evict oldest undo entries, report retained depth. |
| Registers | 26 named plus unnamed, 1 MiB total | Reject additions exceeding capacity. |
| Marks and jumps | 26 named marks and 100 jump entries | Replace named mark, evict oldest jump on overflow. |
| Retained insertion receipts | 64 terminals per session | Evict oldest receipt, retired IDs still reject appends. |
| Presentation | Latest snapshot and one pending wake per surface | Coalesce display updates and reread latest sequence. |

Source-file limits continue to follow the workspace validator. Any pending partial insertion consumes the same recovery budget. Capacity changes must be reflected in instructions and tests.

Failures use stable names `missingBuffer`, `staleReference`, `staleTree`, `staleMatch`, `vimBusy`, `editingBusy`, `closedEditing`, `invalidChunkSequence`, `unsupportedCommand`, `incompleteCommand`, `patternNotFound`, `invalidRange`, `dirtyBuffer`, `vimCapacity`, `commandLimit`, `recoveryCapacity`, `cancelled` and `persistenceFailed`. Error results preserve completed file effects and cleanup failures. A write followed by close can report a completed save and a failed close. Retry a write only after reading the reported revision or inspecting current state.

## 9. Writer backend selection, coexistence and experiments

### 9.1 Backend selection

`WriterEditingBackend` supports `editor` and `vim`. A Writer execution records `editingBackend` when it starts. The initial implementation used `editor` by default while Vim developed. A configured task or experiment can explicitly select either backend. Both routes use the same Writer model and control loop through backend-specific tool, context and streaming adapters.

| Adapter concern | Editor backend | Vim backend |
| --- | --- | --- |
| App mount | Editor and Editor.Files | Vim and Vim.Files |
| Tool registry | Existing Editor declarations and current aliases | Vim declarations with reversible provider encoding |
| Control observations | Existing tool-result feedback | Tool receipts plus current Vim State snapshot |
| Content generation | Existing prepareEdit and source-generation flow | generateInsert with begin/append/finish/cancel lifecycle |
| UI | Existing Editor surface | Vim surface following VimSnapshot |
| Recovery | Existing Editor recovery identity | Vim-owned recovery identity |

Select tools, instructions, observation policy, streaming ports and renderer from the same backend binding. Include `editingBackend` in every request record, tool receipt presentation and experiment result. Preserve canonical call names when reading history. Rebuild provider context when changing backends so old tool schemas, references and source observations cannot be dispatched through the new adapter. A Vim failure is reported with its backend and actual effect. Any deliberate fallback is recorded as a separate backend run.

The initial design fixes one backend per Writer execution. Users can run Writer with either backend. To continue a workspace through the other backend, settle the current execution, save or explicitly discard its dirty draft, close its session and release its lease, then start an execution with the other backend and reopen saved files. In-flight insertions must finish or cancel before handoff. A failed save or cleanup blocks the handoff with its actual error. This explicit boundary keeps comparison runs attributable.

#### Physical-device trial

Set the app runtime fallback to `vim` for the physical-device trial so a normal Home Screen launch selects Vim without an Xcode launch environment. Change `WriterEditingBackend.configured` in `MobileHarness/Agents/Writer/Workflow/WriterEditingBackend.swift` and preserve explicit `editor` and `vim` overrides through `MH_WRITER_EDITING_BACKEND`. `AgentRuntime` passes the selected backend and its matching streaming port to `WriterContainer`, which constructs the Writer instance with the matching tool catalog. Update the workflow and architecture READMEs and cover the runtime selection in the Writer tests. Build and install the signed app for hands-on validation. The long-term default and Editor retirement remain part of the maturity review.

### 9.2 Shared workspace and independent lifetimes

Both Apps preserve workspace_N identities and saved source paths. Buffers, cursor references, undo histories and insertion handles are owned by their respective backend. Recovery namespaces include backend and session. The shared workspace lease admits one writer across both Apps. Read sessions can coexist and must refresh after another backend commits. Savepoint and render evidence carry the backend's session and source revision. Publishing checks current source evidence after handoff.

Vim's file/directory features must preserve compatibility with Editor's workspace reads, binary assets and exports. Keep schema additions backward-readable by the existing Editor path and cover older projects explicitly. A failed Vim experiment must leave its original fixture and the separately prepared Editor trial available for inspection.

### 9.3 Comparison plan

Run paired Editor and Vim trials on separate copies of an identical starting workspace. Pin model/version, task prompt, model settings, repository content, model limits and overall time budget. Record backend-specific tool descriptions, State projections and instruction text as part of the tested interface. Use repeated trials with randomized order. Report cancellations, budget exhaustion, retries, failed subtasks and incomplete outputs individually.

Measure exact output correctness and preservation of unrelated text before comparing calls, total input/output tokens, elapsed time and peak model context. Include isolated word edits, multiline insertion, structural text movement, repeated substitutions, large-file navigation, cross-file work, stale-reference recovery and interruption. Score source bytes and executable checks appropriate to the task. Report setup, navigation and recovery costs in the totals.

Use a shared-conditions experiment to compare the two editing interfaces. Record additional tuned-interface experiments separately when prompts or budgets are optimized for each backend. Add native UI acceptance for synchronization, manual takeover and recovery. Engineering fixtures belong in Tests. Executable model comparisons and raw outputs belong to an approved experiments task. Authored reports belong in docs/validation. This plan schedules the comparison design and leaves actual experiment runs to the implementation stages.

### 9.4 Later replacement decision

Keep both backend adapters available throughout development and comparison. Vim maturity requires correctness, persistence/recovery, bounded context, full tool/text routing, native UI acceptance and representative model evidence. Review task-level regressions alongside any efficiency gains. After that review, explicitly choose whether to make Vim the default. Track retirement of Editor as a later migration with caller inventory, workspace compatibility, historical-name support and rollback criteria. Default selection and retirement have separate acceptance decisions.

## 10. Implementation sequence and acceptance

| Stage | Deliverable | Acceptance evidence |
| --- | --- | --- |
| 1. Naming and ownership | Review this catalog, DTO fields, directory proposal and UI operation mapping. | Every named tool has an owner, inputs, result and visible effect. Documentation links resolve. |
| 2. Single-window editor | Session, one buffer/window, references, inspect, motions, literal search, keys edits, undo and insertion lifecycle. | Mounted XML and native Tools produce identical state. Test stale calls, literal control-looking text, cancellation and replay. |
| 3. Workspace structure | File tree, cross-file matches, file/directory operations and saved-draft persistence migration. | Older workspaces and binary files reopen. Move/delete interrupted at each persistence step preserves recoverable state. |
| 4. Layout and command profile | Buffer switching, splits, tabs, marks, regex profile and Ex aliases. | Per-window cursor restoration, shared-buffer edits, offscreen substitution and bounded context match specified behavior. |
| 5. Dual-backend integration | WriterEditingBackend, Editor/Vim adapters, Vim State publication, sampleContext and generateInsert, Assistant mounts and localization. | Both backends execute the same task entry point. Verify selected tool sets, saved-workspace handoff and separate history. Twenty Vim navigations retain one active source view. |
| 6. Native UI | File tree, tabs, splits, cursor, selection, search, Insert progress and failure presentation. | Observe actual iOS editing, file switching, jumps, searches, undo and generation. Surface appliedSequence catches up after hiding. Manual input invalidates stale model references. |
| 7. Comparative evaluation | Paired Editor/Vim runs and regression analysis with both routes available. | Correctness, failures, calls, tokens, time and native acceptance recorded per backend. |
| 8. Maturity review | Decide default selection and prepare any later Editor retirement plan. | Approved evidence and compatibility/rollback criteria precede replacement. |

Interpreter fixtures run identical supported sequences through headless Vim with fixed options and the Swift evaluator. Compare final bytes, cursor, selection and register type. Profile-specific transaction and layout limits receive independent tests. Include word changes, counted deletes, linewise paste at EOF, regex errors, long lines, Unicode, `%s` over unseen lines, named marks, dirty close, literal `<Esc>` and source containing Action-like XML.

Protocol tests cover the full native tool schema, XML escaping, partial provider arguments, an unexpected native call in a source request, cancellation during append, duplicate chunks, missing stream completion and uncertain final commit. UI acceptance checks model and screen path/cursor/selection against the same sequence, including manual moves during model generation and hidden-window restoration.

Run `./scripts/check.sh` and `./scripts/build-ios.sh` for implementation stages under the repository validation rules. Model evaluation compares existing editing tools with Vim control on the same tasks, files, models and prompts. Measure exact source preservation, successful completions, calls, retries, total tokens and elapsed time. Research datasets and runners belong to an approved experiment task. Authored evidence belongs in docs/validation. This naming proposal has documentation validation only.
