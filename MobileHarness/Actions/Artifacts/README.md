# Artifact editing and publication

Artifacts executes file operations for Writer. An authenticated delegate opens a workspace through the Actions Shell. The workspace ID selects the files, and the edit receipt binds a stream to that delegate. Writer supplies source through the backpressured `ArtifactStreaming` interface.

<a id="执行与续写生命周期"></a>

## Editing lifecycle

[Editing](Editing/) validates the path, file revision and range before opening a stream. A read reference belongs to one file and session. Editing invalidates references to that file. Literal replacement requires exactly one match within the referenced range. Removing the entry file fails. [Workspace](Workspace/) checkpoints source through Storage and maintains the SQLite file index.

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

## Window titles, subtitles and background snapshots

A session accepts its title at start. The first edit can supply a title that persists with the next file checkpoint. Renaming persists independently and subsequent sessions reuse the title. Writer uses `describe` to update the operation subtitle. Source files and model context retain their original content. ArtifactPresentation sends the display values to WindowState, which adds a creation-order suffix when active windows share a title.

Artifacts reads the default project title, draft status, save summary and preview restoration error from its [domain presentation table](../Resources/Localization/Artifacts/Presentation.zh-Hans.strings). Lookup uses the app language at presentation time. A supplied project title or diagnostic reason passes through verbatim.

Each of up to twelve projects retains its latest snapshot. While the scene is hidden, rendering returns a deferred result and keeps the latest files. Window creation, preview writes and WebKit calls resume in the foreground. An explicit render can record deferred verification evidence for the final save. Actions owns the restoration task and reads the latest snapshot under each project lock. Closed or deleted projects and minimized windows remain retired from restoration. Scene hiding and Actions shutdown cancel and join this task. A restore failure is recorded on the affected window and in the log. Its snapshot remains available and restoration continues for other windows. A successful render clears the window diagnostic. Writer sends preview and describe commands through the direct Gateway path.

Window identity is reserved before the first presentation so backgrounding during acknowledgment preserves the binding. Hiding during rendering produces a deferred result. Screenshot requests return nil when the window is invisible. Explicit file and render requests preserve their original failures. Window lifetime is independent of Writer execution. The OS controls background execution.

## Workspace and editing identities

Writer passes a workspace_N identity to library, editing and preview interfaces. ArtifactService dispatches by canonical Action path. Each open uses the selected workspace gate and reports its own window result. Library inventory includes workspaceID, title, entry and state. Storage derives the writer/workspace_N directory from the typed identity.

## Current workspace persistence

ArtifactWorkspace validates formats and delegates current-directory storage to StorageDatabase.WorkspaceStore.
The neutral repository indexes files in shared SQLite; source bytes live only in StorageFiles at
writer/workspace_N/relative-path. Checkpoints replace current files, and finish marks the current content
accepted after rendering. No historical version catalogue or restore-version tool exists. The UUID
current token fences stale publication; it is not a retained version. Temporary editor savepoints are
in-memory undo state for one active session. Web/render/export snapshots remain separately owned,
short-lived copies and never create workspace history. Missing files fail explicitly. Deletion requires an inactive workspace without a write lease.
