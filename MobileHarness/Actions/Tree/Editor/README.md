# Editor workspaces

[Development guide](../../AGENTS.md)

## Public interface and ownership

EditorActionApp owns workspace operations. Its [Files child](Files/README.md) owns file operations at Editor.Files. Both bind the same ArtifactCapability service, retaining one editor identity, draft, mutation gate and cleanup lifetime. The App explicitly registers ArtifactFiles.nodeDefinition and combines both owners' generated bound functions. Optional host binding omits the entire App when the workspace service is unavailable.

| Node | Actions | States |
| --- | --- | --- |
| Editor | closeWorkspace, compareWithSavepoint, createSavepoint, createWorkspace, deleteWorkspace, describeWorkspace, openWorkspace, previewWorkspace, publishWorkspace, renameWorkspace, renderWorkspace, restoreSavepoint, resumeWorkspace, saveWorkspace, searchWorkspaces | None |
| Editor.Files | applyEdits, closeFile, createFile, deleteFile, deleteTree, findText, listFiles, moveFile, openFile, prepareEdit, replaceText, viewLines | None |

```mermaid
flowchart LR
    Host[Composition] --> App[EditorActionApp]
    Caller[Mounted caller] --> App
    App --> Files[ArtifactFiles]
    App --> Ports[Storage and UI ports]
    Files --> Ports
```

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

Loading Editor exposes the workspace Actions and the unexpanded Files summary/load hint. Loading Editor.Files adds the file Actions and its workflow guide. Unloading Files preserves workspace operations; unloading Editor preserves an independently loaded Files child. Editor exposes no public State. Startup policy belongs to the caller; unloading does not abandon a draft or close a window.

## Source window and editing

[EditorWindow](EditorWindow.swift) owns the native editor, file selection, bounded syntax highlighting, search, local editing and undo. The generic UI window host registers its renderer, handles geometry and dispatches window operations. Add Editor-specific controls here. Shared window primitives and their Actions belong with UI. A user save passes through ApplicationControl and the same Actions workspaces used by Writer and Assistant. Text is private to the editor. Saving a source project persists its files independently of rendering and publication.

The file menu groups relative paths by directory and displays binary entries as metadata. Opening a workspace reports its identifier, entry and presentation status. Explicit content queries return source selections.

The window retains an original for each modified file. Saving checks all touched originals under the workspace lock before changing any file. Busy writers and stale files produce explicit failures. The private recovery journal retains unsaved text separately from accepted project files. Assistant opens a read session and acquires the workspace write lease on its first mutation. Closing the workspace releases that lease. The production Assistant also releases its conversation editor on shutdown. Writer owns its generation and uses revision-bound edit streams.

## Source layout and resources

Root files own workspace persistence, dispatch, export and presentation. [ArtifactWorkspace.swift](ArtifactWorkspace.swift) owns workspace storage and [ArtifactService.swift](ArtifactService.swift) implements the injected capability. [Files](Files/README.md) owns its annotated Node, editing transaction and content parser. Root [Resources](Resources/) owns Editor.xcstrings; the child owns [Editor.Files.xcstrings](Files/Resources/Editor.Files.xcstrings) with Files-prefixed member keys. Both Resources directories own matching English and Chinese guides. Editor.summary and Editor.Files.summary describe discovery. [Root Instructions](Resources/Instructions.en.md) describe workspace lifecycle and publication; [file Instructions](Files/Resources/Instructions.en.md) describe read-before-edit and reference handling.

## Business contracts

<a id="执行与续写生命周期"></a>

### Editing lifecycle

[Editing](Files/ArtifactEditing.swift) validates the path, file revision and range before opening a stream. A read reference belongs to one file and session. Editing invalidates references to that file. Literal replacement requires exactly one match within the referenced range. Removing the entry file fails. [Workspace](ArtifactWorkspace.swift) checkpoints source through Storage and maintains the SQLite file index.

```mermaid
flowchart LR
    Read["Read file and revision"] --> Edit["Validate reference and open stream"]
    Edit --> Append["Append source and checkpoint draft"]
    Append --> Preview["Optional script-free preview"]
    Append --> Complete["Commit file and index"]
    Complete --> Render["Render current revision"]
    Render --> Publish["Check diagnostics and publish"]
```

The editor checkpoints a changing stream at roughly 200 ms intervals. Append and complete await file work. Writer independently requests safe previews. A successful file edit invalidates read references for that file and clears the prior render qualification.

The service admits up to eight operations with no waiting queue. Each delegate can hold one mutation and one preview operation. Revocation closes admission and cancels ordinary work. Release waits for those operations, checkpoints interrupted work and releases the editor and write lock. The caller receives cleanup failures and any file effects that already committed.

An explicit render runs complete content and returns page observations or diagnostics. A hidden window can return deferred verification. A file change invalidates earlier render evidence. Publishing requires evidence for the current draft and rejects reported runtime errors. Export reads one workspace snapshot. ZIP preserves relative paths, while PDF uses a separate confined web surface. The temporary export survives until sharing finishes.

The Actions assembly supplies the application language to artifact defaults, Markdown previews and document exports. Generated diagram labels follow that locale, and render replies preserve English diagnostics. Workspace source and names already entered by the author are passed through unchanged.

<a id="标题副标题与后台快照"></a>

### Window titles, subtitles and background snapshots

A session accepts its title at start. The first edit can supply a title that persists with the next file checkpoint. Renaming persists independently and subsequent sessions reuse the title. Writer uses `describe` to update the operation subtitle. Source files and model context retain their original content. ArtifactPresentation sends the display values to WindowState, which adds a creation-order suffix when active windows share a title.

Editor reads the default project title, draft status, save summary and preview restoration error from its [domain presentation table](Resources/Editor.xcstrings). Lookup uses the app language at presentation time. A supplied project title or diagnostic reason passes through verbatim.

Each of up to twelve projects retains its latest snapshot. While the scene is hidden, rendering returns a deferred result and keeps the latest files. Window creation, preview writes and WebKit calls resume in the foreground. An explicit render can record deferred verification evidence for the final save. Actions owns the restoration task and reads the latest snapshot under each project lock. Closed or deleted projects and minimized windows remain retired from restoration. Scene hiding and Actions shutdown cancel and join this task. A restore failure is recorded on the affected window and in the log. Its snapshot remains available and restoration continues for other windows. A successful render clears the window diagnostic. Writer issues preview and description calls directly through Actions.

Window identity is reserved before the first presentation so backgrounding during acknowledgment preserves the binding. Hiding during rendering produces a deferred result. Screenshot requests return nil when the window is invisible. Explicit file and render requests preserve their original failures. Window lifetime is independent of Writer execution. The OS controls background execution.

### Shared draft access

ArtifactService implements the FunctionContracts `WorkspaceDraftAccess` port used by [Vim](../Vim/README.md). For a caller's editor identity it returns the current draft, including binary entries and every directory, with a generation that advances on each draft change. `commitDraft` replaces the text-file set and entry only at the expected generation and otherwise fails with `WorkspaceDraftConflict`. `saveDraft` saves the whole draft like saveWorkspace, and `changeDirectories` creates or removes directories through Storage. A read session acquires the workspace write lease on its first commit, as for Editor tools. These operations use the same admission lanes, stream fencing and recovery checkpoints as the Editor Actions.

### Workspace and editing identities

Writer passes a workspace_N identity to library, editing and preview interfaces. ArtifactService dispatches by canonical Action path. Each open uses the selected workspace gate and reports its own window result. Library inventory includes workspaceID, title, entry and state. Storage derives the writer/workspace_N directory from the typed identity.

### Current workspace persistence

ArtifactWorkspace validates formats and delegates current-directory storage to StorageDatabase.WorkspaceStore.
The neutral repository indexes files in shared SQLite; source bytes live only in StorageFiles at
writer/workspace_N/relative-path. Checkpoints replace current files, and finish marks the current content
accepted after rendering. No historical version catalogue or restore-version tool exists. The UUID
current token fences stale publication internally. A successful publish returns workspaceID, summary and verification. Temporary editor savepoints are
in-memory undo state for one active session. Web/render/export snapshots remain separately owned,
short-lived copies and never create workspace history. Missing files fail explicitly. Deletion requires an inactive workspace without a write lease.
