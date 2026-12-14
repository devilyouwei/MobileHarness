# Writer workflow

Workspace sampling and screenshot reads use typed Nodes from the shared CapabilityTree. Each layer filters bilingual Actions workflow sections against its installed tool registrations and renders their callable aliases. Entry projects catalog guidance; editing projects backend, Files and render-window guidance. Writer owns selection, generation, recovery, render and completion policy. Shell XML examples belong to scheduled Action calls.

[Development guide](../../AGENTS.md) · [Writer](../README.md)

WriterControlLoop drives one delegation through native tool requests. WriterToolRouting resolves provider IDs and scalar arguments against the active layer. Workspace operations share the NodeInvocation path with generated editing requests. Writer handles its local control decisions within the delegation. Actions owns every workspace State: the catalog page, the workspaces open for Writer's editor, the one it has selected and the render evidence. Writer keeps no copy of it. Before every control request Writer samples those States, derives the layer and assembles that layer's prompt and tools. Writer owns the lifecycle: it sequences the editing backend, Editor catalog and Web render Actions and records history.

```mermaid
flowchart TD
    Sample["Sample Editor and Web States"] --> Layer{"Entry matches selection?"}
    Layer -->|"No"| Entry["Workspace-entry layer: catalog guidance, search/open/create/close/delete, ask, finish"]
    Layer -->|"Yes"| Editing["Editing layer: backend editing and render tools, transitions, ask, finish"]
    Entry --> Request["Stable policy, rolling history and current task with State"]
    Editing --> Request
    Request --> Calls["Execute native calls"]
    Calls -->|"Transition or external change"| Sample
    Calls -->|"Write"| Content["Source-only content request"]
    Content --> Sample
    Calls -->|"ask"| Wait["Persist question and suspend"]
    Calls -->|"finish"| Done["Publish or save, clear the selection, report"]
```

## Layers

| Layer | Dynamic guidance | Tools |
| --- | --- | --- |
| Workspace entry, awaiting a matching binding | The `control.workspaceEntry` policy and the catalog workflows for registered workspace tools. The delegation and each accepted follow-up stay separate user messages. | `workspace.search` (Editor.searchWorkspaceCatalog), `workspace.page` (Editor.pageWorkspaceCatalog), `workspace.open`, `workspace.create`, `workspace.close`, `workspace.delete` (Editor.deleteWorkspace), `ask`, `finish` |
| Editing, verified workspace binding | `control.editing`, the backend policy (`editingGuide.vim` or `editingGuide.editor`) and the applicable shared workflows rendered with registered native tool names and the selected workspace ID. Both layers use the same completion policy. | The backend's editing Actions and Files child with their aliases, `web.inspect` and `web.navigate` for the render window, `render`, `workspace.open`, `workspace.create`, `workspace.close`, `ask`, `finish`, and `generateInsert` with Vim |

Every control request ends with one System message holding `Editor.workspaceContext`, `Editor.workspaceCatalog`, `Editor.openWorkspaces`, `Web.workspaces` and `Editor.selectedWorkspace` as JSON under the `stateHeading` text. The Vim backend also appends one current editor view before it while editing. Neither is stored in the history.

Every new delegation starts in `workspaceEntry`, including when the editor retains a selection. A successful open or create establishes this delegation's entry. The layer becomes `editing:workspace_N` (with a `#vim` suffix for Vim) while Actions selects that target. The same check governs tool routing and finalization. Reopening the selected workspace raises its windows and keeps the active context.

The delegation retains parked contexts across questions and pauses. The control loop parks Entry and up to six recent editing contexts. It restores a workspace's own history when its content fingerprint matches, appends only inputs received since parking and samples fresh State. Changed content or eviction starts a fresh editing context. Each native call and result stays in the originating domain. Only recent transition summaries and a short switch failure can cross domains. A resumed worker recovers its current domain from the delegation journal.

Control requests have three parts.

1. The leading System message comes from Writer's localized Instructions and output language. It stays identical across Entry, editing, retries and workspace switches. It asks the model to check current requirements against verified results at every turn and after edits, then issue finish alone when complete.
2. The rolling window contains earlier workspace projections, the original User input, chronological updates and answers, and the model's replies and native calls with matching receipts. A control request records the number of accepted revisions. On recovery, the journal places each revision before the first response that saw it, even if the same text arrives twice. Inputs without a recorded position follow the recovered groups. Clearing prompt logs does not remove this position.
3. The trailing System message combines the current layer's guidance, live observations, any runtime notices and the assignment. [WriterAssignment](ControlLoop/WriterLayer.swift) encodes the original request and ordered revisions as JSON data. The latest correction supersedes only conflicting requirements. This section survives eviction and is never appended as another User message. The file generator receives the updated goal independently of this control prompt.

[WriterRuntimeState](ControlLoop/WriterRuntimeState.swift) holds Writer's own notices (`retry`, `recovery`, `recoveredEvidence`, `finishRequired`, `transitionFailure`, `stalled`, `repeatedCall`, `transitions`): one notice per kind, rendered in that priority order within 2 KiB, consumed after the request they were meant for and dropped on a layer change. A failed model request is retried with a `retry` notice rather than extra conversation messages. Resuming a delegation restores whole call/result groups and passes the previous failure and unavailable-tool evidence as notices. Results of a specific tool call stay `tool` messages, and the screenshot stays a `user` message because ModelKit requires that role for images. See [Writer-Runtime-Messages.md](../../../../docs/requirements/technical/Writer-Runtime-Messages.md). The host checks pending updates and applicable render evidence before accepting finish.

A fresh editing context for a workspace starts with the earlier delegations that edited it, projected by [WriterWorkspaceHistory.swift](Delegation/WriterWorkspaceHistory.swift): the persisted goal as a user message and the persisted terminal result as a labelled assistant message (completed summary, or failed, cancelled or interrupted with the host failure reason). Each projection states how many completed edit calls that workspace received, so a failed multi-workspace delegation does not read as a failure in a workspace that was edited. At most five delegations and 6 KiB are projected, oldest dropped first, and each pair can age out together. No extra model call is made. See [Writer-Context-History.md](../../../../docs/requirements/technical/Writer-Context-History.md).

Each control window includes both System messages in its limit of 160 messages and 120,000 UTF-8 bytes. Text and call identities use the same accounting as ModelKit. Native argument payloads and media follow their own transport limits. Eviction removes the oldest projection pairs, User messages and complete Assistant and Tool groups first. If the required messages cannot fit, the request fails with a capacity error. The Vim backend's current view is all panes of the active tab, sharing 8 KiB of source with up to 40 lines per pane; larger ranges come from `read` (`Vim.Files.viewLines`), whose results stay valid while the file's `revision` is unchanged. An `ask` settles with `{"status":"waitingForInput","questionID"}`; the question text is persisted and the answer arrives as the next user message.

## Selection, sessions and windows

Writer's single editor identity can hold up to 6 open workspaces in the backend. Each keeps its own editing session (Vim buffers, layout, cursors and undo history, or Editor tabs and savepoints) and its own source window; Web keeps one render window per workspace. Writer edits only the selected workspace. Window focus belongs to UI and never changes the selection: the user may look at another workspace's window while Writer edits the selected one.

```mermaid
flowchart TB
    Writer["Writer"] --> Selected["Editor.selectedWorkspace = B"]
    subgraph Backend["Editor / Vim sessions"]
        A["A: open"]
        B["B: open, selected"]
        C["C: open"]
    end
    Selected --> B
    subgraph Windows["UI WindowState"]
        AE["A source"]
        AP["A render"]
        BE["B source"]
        BP["B render"]
        CE["C source"]
        CP["C render"]
    end
    A --> AE
    A -.-> AP
    B --> BE
    B -.-> BP
    C --> CE
    C -.-> CP
    User["User"] --> AE
```

| Event | Selection | Windows |
| --- | --- | --- |
| `workspace.open(A)` | A, resuming its session when open | A's source window, then its render window, are restored and raised |
| `workspace.open(B)` while B is selected | B | B's window group is raised again; the receipt says `selected` |
| `workspace.create(B)` | B | B's windows are created and raised |
| Writer edits | Unchanged | Content updates without raising windows |
| The user raises, minimizes or closes a window | Unchanged | A closed source window reopens when its workspace is selected again |
| `workspace.close(B)` | Cleared when B was selected | B's session and both windows close |
| `finish` | Cleared | All sessions and windows stay open |

## Transitions and completion

`workspace.open` calls the backend's `resumeWorkspace`, and its receipt lists `openWorkspaces` with a note when the workspace was already open, which parks the selected session and resumes or opens the target, then binds the delegation's message attribution and opens the Web render window; it changes no content. `workspace.create` allocates a workspace, initializes its entry file (default `index.html`) and selects it; a retried creation reuses its reservation for the same title and entry. On a failed switch Writer checks the previous binding against Actions and releases a mismatched attribution before returning to Entry. At the open limit the backend fails with `openLimit`, and the prompts tell the model to close a workspace it no longer needs. `workspace.close` closes an open workspace's session through the backend and its render window through Web; closing the selected one returns to the entry layer. `workspace.delete` refuses an open workspace. A render-window failure is reported in the receipt but does not undo a selection.

`finish` ends the delegation. With a selected workspace it publishes changed renderable work, or saves other work, only when `Web.workspaces` reports a full render of exactly the selected content without errors; otherwise it returns `renderRequired`. Opening without changes needs no publication. After the result is final, Writer clears the selection through the backend's `deselectWorkspace`; a failure appears in the receipt as `selectionRelease`. The optional `description` is stored with the confirmed save.

## Directories and files

| Path | Responsibility |
| --- | --- |
| [ControlLoop/](ControlLoop/) | The native tool loop shared by both layers: [WriterLayer](ControlLoop/WriterLayer.swift) (layers, the current assignment, State observation and tool ports), [WriterControlLoop](ControlLoop/WriterControlLoop.swift) (layer selection, rounds and settlement), [WriterModelRequest](ControlLoop/WriterModelRequest.swift) (dispatch, bounded retry and request recording), [WriterContextWindow](ControlLoop/WriterContextWindow.swift) (budgets, rolling inputs, complete-group eviction and excerpts), and the history, recovery, diagnostics, failure and outcome types. |
| [Delegation/](Delegation/) | One delegation's run lifetime: [WriterDelegationRun](Delegation/WriterDelegationRun.swift) runs the loop and reports the outcome, [WriterDelegationCancellation](Delegation/WriterDelegationCancellation.swift) handles cancellation and background expiry, and [WriterDelegationState](Delegation/WriterDelegationState.swift) holds Writer-owned facts: creation reservations, edited workspaces and the last opened workspace. |
| [WorkspaceEntry/](WorkspaceEntry/) | The entry layer: [prompt and State message](WorkspaceEntry/WriterWorkspaceEntryPrompt.swift), [search and deletion](WorkspaceEntry/WriterWorkspaceEntryOperations.swift), and [open, create, close and deselect](WorkspaceEntry/WriterWorkspaceTransitions.swift). |
| [Editing/](Editing/) | The editing layer: [backend and shared Action paths](Editing/WriterEditingBackend.swift), [the editing prompt](Editing/WriterEditingTools.swift), [editing, render, insertion and finish](Editing/WriterEditingOperations.swift), and [source content generation](Editing/WriterContentGeneration.swift). |
| [WriterLocalTools.swift](WriterLocalTools.swift) | Declarations of `ask`, `finish`, `open`, `create`, `close`, `render` and `generateInsert`. |
| [WriterToolProjection.swift](WriterToolProjection.swift) | Each layer's tool registry from installed Actions and local declarations. |
| [WriterToolRouting.swift](WriterToolRouting.swift) | Builds the layers' ports for one delegation and routes each call by canonical path. |
| [WriterWorkspaceState.swift](WriterWorkspaceState.swift) | Samples the workspace States through Writer's editor identity and derives the layer, the open workspace IDs and whether the selected content has current render evidence. |

## Editing backends

WriterEditingBackend constructs typed Editor or Vim requests for workspace lifecycle operations. Rendering, previews and snapshots use the generated Web namespace. Workspace reads use generated State keys.

[WriterEditingBackend](Editing/WriterEditingBackend.swift) selects `vim` (Vim and Vim.Files) by default for the app runtime. Set `MH_WRITER_EDITING_BACKEND=editor` to select Editor and Editor.Files when the WriterAgent is constructed. The backend fixes the editing tools, the lifecycle Actions Writer calls itself and the streaming port. Both backends use Editor's catalog, open-workspace and selection States and Web's render windows. Writer edits through one fixed editor identity, `AgentTaskScope.writerEditorID`, so open sessions outlive a delegation.

With the Vim backend, editing tools are Vim's keys, ex, insert, buffer, window and tab Actions and all Vim.Files Actions, with the usual aliases. `generateInsert(reference, entry, instruction)` calls the internal `Vim.beginInsert`, describes the cursor position with the text before and after it and the replaced selection, and returns a `.write` outcome. Content generation then streams source through VimService's `ArtifactStreaming` bridge with the same retry and cleanup as Editor edits. `Vim.inspect` supplies the current editor view before every editing request.

For image-capable models, `render` takes a snapshot of the render window and attaches the `Web.screenshot` image after shared Chat image preparation. Recovered native tool evidence retains its call/result pairing. When a tool is unavailable in the current layer, Writer summarizes earlier execution as assistant history.

During repairs the loop compares observed content fingerprints across edit rounds. Twelve recent rounds suffice to recognize repeated no-net-change receipts and cycles of two or three states repeated twice. At the same starting fingerprint and editor focus it rejects replay of the implicated operation before dispatch and pairs the refusal with the original call ID. A different repair or a diagnostic action remains available. Reads and renders preserve the evidence. Scope changes, fresh runs and new requirements clear it. Earlier failed delegations may carry their recorded cycle refusal or most recent render failure as historical evidence.

A Vim receipt with outcome error enters tool correction. The executed call retains its raw receipt, error code and editor reference. Writer remembers rejected commands at the sampled workspace fingerprint and editor focus, ignoring the changing reference when comparing commands. A matching retry with a current reference receives a failed tool result before dispatch. Successful state-changing calls, a new requirement or a workspace change invalidate the remembered errors. Three failed correction attempts stop the delegation.

For Vim repairs the read result carries the range reference used by replace. The dynamic system message continues to show the cursor reference for keys, ex and insert. Both backends expose the same replace argument names. Writer keeps source text and edit receipts in tool history.
