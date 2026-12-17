# Writer workflow

Workspace sampling and screenshot reads use typed Nodes from the shared CapabilityTree. Each layer filters bilingual Actions workflow sections against its installed tool registrations and renders their callable aliases. Entry projects catalog guidance; editing projects backend, Files and render-window guidance. Writer owns selection, generation, recovery, render and completion policy. Shell XML examples belong to scheduled Action calls.

[Development guide](../../AGENTS.md) · [Writer](../README.md)

WriterControlLoop drives one delegation through native tool requests. WriterToolRouting resolves provider IDs and scalar arguments against the active layer. Workspace operations share the NodeInvocation path with generated editing requests. AgentTask and Workspace receive invocation-scoped authority through the direct execution port. Actions owns every workspace State: the catalog page, the workspaces open for Writer's editor, the one it has selected and the render evidence. Writer keeps no copy of it. Before every control request Writer samples those States, derives the layer and assembles that layer's prompt and tools. Writer controls inference, final publication, preview and history. Workspace coordinates the editing backend and render service.

```mermaid
flowchart TD
    Sample["Sample Editor and Web States"] --> Layer{"Entry matches selection?"}
    Layer -->|"No active binding"| Entry["Catalog operations and send"]
    Layer -->|"Selected"| Ready["update, send or workspace.close"]
    Layer -->|"Unrecorded requester input"| Amendment["update only"]
    Layer -->|"Declared and current"| Editing["Backend tools, render, send, finish, cancel"]
    Entry --> Request["Stable policy, rolling history and current layer with State"]
    Ready --> Request
    Amendment --> Request
    Editing --> Request
    Request --> Calls["Execute native calls"]
    Calls -->|"Transition or external change"| Sample
    Calls -->|"Write"| Content["Source-only content request"]
    Content --> Sample
    Calls -->|"Management report"| Done
    Calls -->|"Question and yield"| Wait["Await follow-up"]
    Calls -->|"finish"| Done["Record result and return"]
```

## Layers

| Layer | Dynamic guidance | Tools |
| --- | --- | --- |
| Workspace entry | control.workspaceEntry presents the catalog and its operations. | workspace.search, workspace.page, workspace.open, workspace.create, workspace.close, workspace.delete, send |
| Selected, awaiting declaration | control.ready identifies the workspace. Opening alone can end after a report. A question followed by WAIT yields for a reply. | update, send, workspace.close |
| Amendment | control.amendment identifies the selected workspace. User messages contain only new requester inputs. | update |
| Editing | control.editing acknowledges the recorded requirements and includes Editor or Vim guidance and the applicable Actions workflows. | Backend editing and Files tools, web.inspect, web.navigate, render, send, finish, cancel and generateInsert with Vim |

Every control request ends with one System message holding `Editor.workspaceContext`, `Editor.workspaceCatalog`, `Editor.openWorkspaces`, `Web.workspaces` and `Editor.selectedWorkspace` as JSON under the `stateHeading` text. The Vim backend also appends one current editor view before it while editing. Neither is stored in the history.

Every new delegation starts in workspaceEntry, including when the editor retains a selection. A successful open or create enters ready:workspace_N. For editing the model must call update alone and receive a successful receipt. A premature write is refused before dispatch with taskRequired. The layer then becomes editing:workspace_N with a #vim suffix for Vim. Changes to the selected workspace invalidate an active editing binding. Editing omits update and its workflow instructions. An external stop can still cancel a worker at any checkpoint.

The first successful update covers the brief and all accepted replies up to that call. WriterDelegationState reserves registration before awaiting storage and advances its recorded input count only on success. Concurrent or repeated registration cannot append the same batch. Failure releases the reservation for retry. New accepted inputs suspend editing and open amendment:workspace_N#count with just the unrecorded suffix. A single update covers that batch. System guidance, tool results and the model’s own messages cannot trigger this step. Both routing and task mutation recheck eligibility. The next editing request reads the updated AgentTask.list.

The delegation retains parked contexts across questions and pauses. The control loop parks Entry and up to six recent editing contexts. It restores a workspace's own history when its content fingerprint matches, appends only inputs received since parking and samples fresh State. Changed content or eviction starts a fresh editing context. Each native call and result stays in the originating domain. Only recent transition summaries and a short switch failure can cross domains. Writer discards the temporary amendment window after registration. A worker resuming after a question can recover the editing domain from the journal when it has no parked window.

Control requests have three parts.

1. The leading System message comes from Writer's localized Instructions and output language. It stays identical across phases and retries. The current phase supplies its own completion policy.
2. The rolling window contains earlier workspace projections, the original User input, chronological updates and answers, and the model's replies and native calls with matching receipts. A control request records the number of accepted revisions. On recovery, the journal places each revision before the first response that saw it, even if the same text arrives twice. Inputs without a recorded position follow the recovered groups. Clearing prompt logs does not remove this position.
3. The trailing System message contains current layer instructions, requester identity, Editor workspace State, Vim.context when applicable and transient runtime notices. Editing adds AgentTask.list from shared storage on every decision.

[WriterRuntimeState](ControlLoop/WriterRuntimeState.swift) holds Writer's own notices (`retry`, `recovery`, `recoveredEvidence`, `finishRequired`, `transitionFailure`, `stalled`, `repeatedCall`, `transitions`): one notice per kind, rendered in that priority order within 2 KiB, consumed after the request they were meant for and dropped on a layer change. A failed model request is retried with a `retry` notice rather than extra conversation messages. Resuming a delegation restores whole call/result groups and passes the previous failure and unavailable-tool evidence as notices. Results of a specific tool call stay `tool` messages, and the screenshot stays a `user` message because ModelKit requires that role for images. See [Writer-Runtime-Messages.md](../../../../docs/requirements/technical/Writer-Runtime-Messages.md). Pending updates block completion. Publication requires current render evidence.

[WriterWorkspaceHistory.swift](Delegation/WriterWorkspaceHistory.swift) reads up to five earlier workspace runs within 6 KiB. Each labelled projection includes the original input and persisted edit or failure evidence. It does not synthesize an earlier model report.

Each control window includes both System messages in its limit of 160 messages and 120,000 UTF-8 bytes. Text and call identities use the same accounting as ModelKit. Native argument payloads and media follow their own transport limits. Eviction removes the oldest projection pairs, User messages and complete Assistant and Tool groups first. If the required messages cannot fit, the request fails with a capacity error. The Vim backend's current view is all panes of the active tab, sharing 8 KiB of source with up to 40 lines per pane; larger ranges come from `read` (`Vim.Files.viewLines`), whose results stay valid while the file's `revision` is unchanged. After sending a question, the model yields with an empty tool turn. A follow-up enters history as the next user message.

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
| finish or cancel | Unchanged | All sessions and windows stay open |

## Transitions and completion

The [Workspace Node](../../../Actions/Tree/Workspace/README.md) executes open, create, close and render. The assignment port checks caller, input, session and delegation. For a new workspace it reserves the ID once per title and entry and reuses unfinished reservations. Successful source selection binds message attribution before raising the Web window. A failed companion window leaves the source selection intact. Closing a selected workspace releases attribution. Writer resamples live State after any failed transition.

The [AgentTask Node](../../../Actions/Tree/AgentTask/README.md) supplies update, finish and cancel. Writer supplies a scoped TaskMutation operation to the direct dispatcher independently of its workspace and sender dependencies. Writer resolves the calling request within the authenticated execution before committing a change. WriterWorkspaceState reads AgentTask.list using the Writer credential from the Actions container. Neither lookup nor direct Tool dispatch opens a Channel. Each scoped operation returns a committed task receipt. Actions updates the Writer type’s in-memory list by record ID. The first update and terminal invocation supply the opening and closing request identities. Runtime failure can close a task without a model call. After a question, an editing turn without calls waits for a reply. During management and declaration the model returns WAIT alone to wait. An ordinary turn without calls after a report completes management. Writer accepts revisions from the authenticated requester.

The model calls publishWorkspace after checking current render evidence, or saveWorkspace for a draft. It sends a report explicitly. A separate finish records the task result and ends the control loop. Only workspace.close closes an editor session. Cancel runs alone, records the reason and ends the loop. A requester stop independently revokes the worker and joins file operations. Only a declared active task receives a terminal result. Cleanup failure remains visible on the execution.

## Directories and files

| Path | Responsibility |
| --- | --- |
| [ControlLoop/](ControlLoop/) | The native tool loop shared by all layers: [WriterLayer](ControlLoop/WriterLayer.swift) (layers, the current assignment, State observation and tool ports), [WriterControlLoop](ControlLoop/WriterControlLoop.swift) (layer selection, rounds and settlement), [WriterModelRequest](ControlLoop/WriterModelRequest.swift) (dispatch, bounded retry and request recording), [WriterContextWindow](ControlLoop/WriterContextWindow.swift) (budgets, rolling inputs, complete-group eviction and excerpts), and the history, recovery, diagnostics, failure and outcome types. |
| [Delegation/](Delegation/) | One delegation's run lifetime: [WriterDelegationRun](Delegation/WriterDelegationRun.swift) runs the loop and reports the outcome, [WriterDelegationCancellation](Delegation/WriterDelegationCancellation.swift) handles cancellation and background expiry, and [WriterDelegationState](Delegation/WriterDelegationState.swift) holds Writer-owned facts: creation reservations, edited workspaces and the last opened workspace. |
| [WorkspaceEntry/](WorkspaceEntry/) | The entry layer: [prompt and State message](WorkspaceEntry/WriterWorkspaceEntryPrompt.swift), [search and deletion](WorkspaceEntry/WriterWorkspaceEntryOperations.swift), and [open, create, close and deselect](WorkspaceEntry/WriterWorkspaceTransitions.swift). |
| [Editing/](Editing/) | The editing layer: [backend and shared Action paths](Editing/WriterEditingBackend.swift), [the editing prompt](Editing/WriterEditingTools.swift), [editing receipts, images and completion settlement](Editing/WriterEditingOperations.swift), and [source content generation](Editing/WriterContentGeneration.swift). |
| [WriterToolProjection.swift](WriterToolProjection.swift) | Each layer's aliases and tool registry from the installed Actions. |
| [WriterToolRouting.swift](WriterToolRouting.swift) | Builds the layers' ports for one delegation and routes each call by canonical path. |
| [WriterWorkspaceState.swift](WriterWorkspaceState.swift) | Samples the workspace States through Writer's editor identity and derives the layer, the open workspace IDs and whether the selected content has current render evidence. |

## Editing backends

WriterEditingBackend constructs typed Editor or Vim requests for workspace lifecycle operations. Open, create, close and render use Workspace. Previews and snapshots use the generated Web namespace. Workspace reads use generated State keys.

[WriterEditingBackend](Editing/WriterEditingBackend.swift) selects `vim` (Vim and Vim.Files) by default for the app runtime. Set `MH_WRITER_EDITING_BACKEND=editor` to select Editor and Editor.Files when the WriterAgent is constructed. The backend fixes the editing tools, the lifecycle Actions Writer calls itself and the streaming port. Both backends use Editor's catalog, open-workspace and selection States and Web's render windows. Writer edits through one fixed editor identity, `AgentTaskScope.writerEditorID`, so open sessions outlive a delegation.

With the Vim backend, editing tools are Vim's keys, ex, insert, buffer, window and tab Actions and all Vim.Files Actions, with the usual aliases. `generateInsert(reference, entry, instruction)` projects `Vim.prepareInsert`, describes the cursor position with the text before and after it and the replaced selection, and returns a `.write` outcome. Content generation then streams source through VimService's `ArtifactStreaming` bridge with the same retry and cleanup as Editor edits. `Vim.inspect` supplies the current editor view before every editing request.

For image-capable models, `render` takes a snapshot of the render window and attaches the `Web.screenshot` image after shared Chat image preparation. Recovered native tool evidence retains its call/result pairing. When a tool is unavailable in the current layer, Writer summarizes earlier execution as assistant history.

During repairs the loop compares observed content fingerprints across edit rounds. Twelve recent rounds suffice to recognize repeated no-net-change receipts and cycles of two or three states repeated twice. At the same starting fingerprint and editor focus it rejects replay of the implicated operation before dispatch and pairs the refusal with the original call ID. A different repair or a diagnostic action remains available. Reads and renders preserve the evidence. Scope changes, fresh runs and new requirements clear it. Earlier failed delegations may carry their recorded cycle refusal or most recent render failure as historical evidence.

A Vim receipt with outcome error enters tool correction. The executed call retains its raw receipt, error code and editor reference. Writer remembers rejected commands at the sampled workspace fingerprint and editor focus, ignoring the changing reference when comparing commands. A matching retry with a current reference receives a failed tool result before dispatch. Successful state-changing calls, a new requirement or a workspace change invalidate the remembered errors. Three failed correction attempts stop the delegation.

For Vim repairs the read result carries the range reference used by replace. The dynamic system message continues to show the cursor reference for keys, ex and insert. Both backends expose the same replace argument names. Writer keeps source text and edit receipts in tool history.
