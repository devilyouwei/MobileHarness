# Editor workspaces

EditorAssembly binds its connected workspace service and attaches the editor window installer to that binding.

[Development guide](../../AGENTS.md)

This directory owns [ArtifactStreaming](ArtifactStreaming.swift), [WorkspaceDraftAccess](WorkspaceDraftAccess.swift). These public contracts compile in FunctionContracts.

## Public interface and ownership

EditorActionApp owns workspace operations. Its [Files child](Files/README.md) owns file operations at Editor.Files. Both bind the same ArtifactCapability service, retaining one editor identity, draft, mutation gate and cleanup lifetime. The App explicitly registers ArtifactFiles.nodeDefinition and combines both owners' generated bound functions. Optional host binding omits the entire App when the workspace service is unavailable.

| Node | Actions | States |
| --- | --- | --- |
| Editor | closeWorkspace, compareWithSavepoint, createSavepoint, createWorkspace, deleteWorkspace, describeWorkspace, deselectWorkspace, openWorkspace, publishWorkspace, renameWorkspace, restoreSavepoint, resumeWorkspace, saveWorkspace, pageWorkspaceCatalog, searchWorkspaceCatalog | workspaceCatalog, workspaceContext, openWorkspaces, selectedWorkspace |
| Editor.Files | applyEdits, closeFile, createFile, deleteFile, deleteTree, findText, listFiles, moveFile, openFile, prepareEdit, replaceText, viewLines | None |

```mermaid
flowchart LR
    Host[Composition] --> App[EditorActionApp]
    Caller[Mounted caller] --> App
    App --> Files[ArtifactFiles]
    App --> Ports[Storage and UI ports]
    Files --> Ports
```

Workspace uses the editor’s single actor read of selection and open IDs to coordinate window transitions without reading file contents. Existing backend lifecycle admission still applies.

## Internal flow

```mermaid
flowchart TD
    Root[Workspace Actions] --> Adapter[Injected ArtifactCapability]
    Child[File Actions] --> Adapter
    Adapter --> Service[ArtifactService and editing lifetime]
    Service --> Storage[Workspace index and source files]
    Root --> Bind[Combined host bindings]
    Child --> Bind
    Bind --> Tree[Shared tree and Markdown reflection]
```

Loading Editor exposes the workspace Actions, its States and the unexpanded Files summary/load hint. Loading Editor.Files adds the file Actions and its workflow guide. Unloading Files preserves workspace operations; unloading Editor preserves an independently loaded Files child. Startup policy belongs to the caller; unloading does not abandon a draft or close a window.

Rendering belongs to [Web](../Web/README.md). Editor and Web never call each other; Actions composition fans workspace deletion and window labels out to both, and a caller such as Writer sequences their Actions.

## Source window and editing

[EditorWindow](Presentation/EditorWindow.swift) owns the native source editor, file selection, search, local editing and undo. Its content sits in UI's `LandscapeContent`, so a window taller than wide shows the editor rotated to landscape. After each change it recolors the whole text with UI's `CodeHighlighter` for the file's language and keeps bracket matching. It shows source only; the rendered page is a separate Web window. [EditorPresentation](Presentation/EditorPresentation.swift) keeps one source window per open workspace, refreshes it after saves and closes it on `closeWorkspace`; on platforms without the native editor it reports `status: source` without a window. The generic UI window host registers its renderer, handles geometry and dispatches window operations. Add Editor-specific controls here. Shared window primitives and their Actions belong with UI. A user save passes through ApplicationControl and the same Actions workspaces used by Writer and Assistant. Text is private to the editor. Saving a source project persists its files independently of rendering and publication.

The file menu groups relative paths by directory and displays binary entries as metadata. Its workspace list reads `searchWorkspaceCatalog`, whose receipt includes the page rows for native window callers. Opening a workspace reports its identifier, entry and source window. Explicit content queries return source selections.

The window retains an original for each modified file. Saving checks all touched originals under the workspace lock before changing any file. Busy writers and stale files produce explicit failures. The private recovery journal retains unsaved text separately from accepted project files. Assistant opens a read session and acquires the workspace write lease on its first mutation. Closing the workspace releases that lease. The production Assistant also releases its conversation editor on shutdown. Writer owns its generation and uses revision-bound edit streams.

## Source layout and resources

[Presentation](Presentation/) — Window integration renders the current source and reports the live window reference.

[Workspace](Workspace/) — Workspace services own file access, catalog reads, export and draft recovery.

Root files own workspace persistence, dispatch, export and source presentation. [ArtifactWorkspace.swift](Workspace/ArtifactWorkspace.swift) owns workspace storage, [ArtifactService.swift](ArtifactService.swift) implements the injected capability and [WorkspaceCatalog.swift](Workspace/WorkspaceCatalog.swift) owns catalog argument parsing, receipts and reflected State values. [Files](Files/README.md) owns its annotated Node, editing transaction and content parser. Root [Resources](Resources/) owns Editor.xcstrings; the child owns [Editor.Files.xcstrings](Files/Resources/Editor.Files.xcstrings) with Files-prefixed member keys. Both Resources directories own matching English and Chinese guides. Editor.summary and Editor.Files.summary describe discovery. [Root Instructions](Resources/Instructions.en.md) describe workspace lifecycle and publication; [file Instructions](Files/Resources/Instructions.en.md) describe read-before-edit and reference handling.

## Business contracts

<a id="执行与续写生命周期"></a>

### Editing lifecycle

[Editing](Files/ArtifactEditing.swift) validates the path, file revision and range before opening a stream. A read reference belongs to one file and session. Editing invalidates references to that file. Literal replacement requires exactly one match within the referenced range. Removing the entry file fails. [Workspace](Workspace/ArtifactWorkspace.swift) checkpoints source through Storage and maintains the SQLite file index.

```mermaid
flowchart LR
    Read["Read file and revision"] --> Edit["Validate reference and open stream"]
    Edit --> Append["Append source and checkpoint draft"]
    Append --> Complete["Commit file and index"]
    Complete --> Publish["Publish or save with an optional description"]
```

The editor checkpoints a changing stream at roughly 200 ms intervals, so Storage always holds the current draft that Web renders. Append and complete await file work. A successful file edit invalidates read references for that file.

The service admits up to eight operations with no waiting queue. Each editor identity can hold one mutation and one observation; catalog searches and window labels use the observation lane so they never wait behind content intake. Revocation closes admission and cancels ordinary work. `settle` joins revoked work and aborts an open stream while keeping the caller's sessions; `release` additionally closes every session of the caller and the write lock. The caller receives cleanup failures and any file effects that already committed.

Publication does not check rendering: render evidence belongs to Web and the caller compares it with the selected workspace's content fingerprint. `publishWorkspace` and `saveWorkspace` accept an optional `description`; after a confirmed save it replaces the workspace's searchable description without changing its content time. Export reads one workspace snapshot. ZIP preserves relative paths, while PDF uses a separate confined web surface. The temporary export survives until sharing finishes.

The Actions assembly supplies the application language to artifact defaults and document exports. Workspace source and names already entered by the author are passed through unchanged.

### Catalog, context and selection States

`searchWorkspaceCatalog(query?, page?, order?, type?, from?, to?)` selects the filter and one numbered catalog page for the caller's editor identity. Pages hold 12 ready workspaces ordered by creation, content update or last open time (`createdAtDesc` by default, plus `updatedAt…` and `openedAt…` in both directions), with equal times ordered by workspace ID. `type` limits the catalog to `html`, `markdown`, `text`, `source` or `other` entries. `pageWorkspaceCatalog(number)` changes only the page of the caller's current filter. `from` and `to` are local `yyyy-MM-dd` dates in the host time zone, inclusive and exclusive, each converted at its own start of day. The receipt reports `status` (`ready`, `empty`, `noMatches` or `pageOutOfRange`), `page`, `totalPages`, `totalItems` and `resultCount`; the filter itself is in the State. Invalid arguments and `pageOutOfRange` leave the selected view unchanged. At most 16 callers hold a non-default view; a caller without one sees the newest first page from Actions startup on. Native window callers keep no view and receive the rows in the receipt.

States are scoped by `EditorStatePublication`, which the reading host sets to its editor identity:

| State | Contents |
| --- | --- |
| `workspaceCatalog` | The caller's selected page sampled live from one consistent Storage read: `status`, `totalWorkspaces`, `page` (`current`, `size`, `totalPages`, `totalItems`), `filter` (`order` and, when set, `query`, `type`, `from`, `to`) and up to 12 items with `workspaceID`, bounded `title` and `description`, `type`, RFC 3339 `createdAt`, `updatedAt` (content time) and `openedAt` (null when unknown), `hasDraft` and `availability`, which is `busy` only while another session holds the workspace's write lease. A vanished page reports `unavailable` with `pageOutOfRange`. Derived values such as `hasNext` are not repeated. |
| `workspaceContext` | `currentTime` and `timeZone`, and the ready workspaces with the latest `opened_at` (`lastOpened`) and `content_updated_at` (`lastEdited`). |
| `openWorkspaces` | Every workspace open for the caller, ordered by workspace number: `selectedWorkspaceID`, `count`, `limit` (6) and items with `workspaceID`, `title`, `entry`, `selected`, `hasDraft` and `sourceWindowID` (the Vim or Editor source window the host reports, null when closed). |
| `selectedWorkspace` | The selected workspace with title, entry state, `fingerprint` (`ContentFingerprint.workspace` of its text files), `hasDraft` and whether a stream is open; null without a selection. |

<a id="标题副标题与后台快照"></a>

### Window titles, subtitles and background snapshots

A session accepts its title at start. The first edit can supply a title that persists with the next file checkpoint. Renaming persists independently and subsequent sessions reuse the title. Writer uses `describe` to update the operation subtitle; composition applies it to both the source and the render window. Source files and model context retain their original content.

Editor reads the default project title and save summary from its [domain presentation table](Resources/Editor.xcstrings). Lookup uses the app language at presentation time. A supplied project title passes through verbatim. Window lifetime is independent of any task. The OS controls background execution.

### Shared draft access

ArtifactService implements the FunctionContracts `WorkspaceDraftAccess` port used by [Vim](../Vim/README.md). For a caller's editor identity it returns the current draft, including binary entries and every directory, with a generation that advances on each draft change. `commitDraft` replaces the text-file set and entry only at the expected generation and otherwise fails with `WorkspaceDraftConflict`. `saveDraft` saves the whole draft like saveWorkspace, and `changeDirectories` creates or removes directories through Storage. `openWorkspaceIDs` lists the caller's open workspaces so Vim can drop sessions that Editor no longer holds. A read or parked session acquires the workspace write lease on its first commit, as for Editor tools. These operations use the same admission lanes, stream fencing and recovery checkpoints as the Editor Actions.

### Workspace and editing identities

ArtifactService keeps editing sessions per editor identity. Assistant shares one identity across conversations, runtime sessions and worker replacements until Actions releases the service. Editor and Vim prompt reads use that same identity. Writer uses a separate editor and requires its own delegated write grant. Native windows retain independent session checks. One identity holds up to 6 open sessions, one per workspace, and at most one of them is selected; the service holds at most 12 sessions in total. Selection is independent of UI window focus.

```mermaid
stateDiagram-v2
    [*] --> Selected: createWorkspace / resumeWorkspace
    Selected --> Parked: another workspace selected / deselectWorkspace
    Parked --> Selected: resumeWorkspace
    Selected --> [*]: closeWorkspace
    Parked --> [*]: closeWorkspace(workspaceID)
```

`createWorkspace` and `resumeWorkspace` select a workspace and record `opened_at`. Selecting another workspace parks the current session: an open stream makes the call fail with `busy`, the write lease is released and the session keeps its tabs, savepoints and generation. Resuming a parked or already selected workspace reuses its session, reloads the draft from storage when the session is parked, restores a minimized source window and raises it. Through Editor the call presents the source window; through Vim, Vim shows its own window. `deselectWorkspace` parks the selected session and keeps its windows. `closeWorkspace` releases the selected session, or the given open workspace's session, and closes its source window. Deleting a workspace that is open in any session fails with `busy`. The host supplies the editor identity and workspace access. Only the delegated edit grant may carry the same editing session across caller sessions. Storage derives the writer/workspace_N directory from the typed identity.

### Current workspace persistence

ArtifactWorkspace validates formats and delegates current-directory storage to StorageDatabase.WorkspaceStore.
The neutral repository indexes files in shared SQLite; source bytes live only in StorageFiles at
writer/workspace_N/relative-path. Checkpoints replace current files, and publication marks the current content
accepted. No historical version catalogue or restore-version tool exists. The UUID
current token fences stale publication internally. A successful publish returns workspaceID and summary. Temporary editor savepoints are
in-memory undo state for one open session. Web render and export snapshots remain separately owned,
short-lived copies and never create workspace history. Missing files fail explicitly. Deletion requires an inactive workspace without a write lease.
