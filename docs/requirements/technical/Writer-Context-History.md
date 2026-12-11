# Writer Context History

Defines how earlier delegations, the current delegation's tool history and the live editor state reach each Writer request, and who owns each.

## Principles

1. **Earlier delegations use the persisted terminal record.** The model's last output may be an unexecuted call or a failed `finish`; the host's `writer_executions` result and failure are what actually happened.
2. **The current delegation keeps its full, valid ReAct history**: search, read, edit and render calls with their receipts.
3. **The dynamic System message holds only the present state**: selected workspace, open workspaces, catalog, render evidence and, for Vim, the cursor's view. There is one per request and it is never stored.
4. **Assistant messages are the model's real output or a clearly labelled history projection.** Runtime facts come from the host.
5. **Calls and receipts stay paired**, and trimming removes whole call groups.
6. **History is kept per workspace.** Switching to a workspace restores that workspace's own conversation and the State is sampled again.

## Request layout

```text
System        Writer identity, output language, editing guide
User          earlier delegation goal                     ┐ per workspace, labelled projections of the
Assistant     [Earlier delegation result …]               ┘ persisted result, at most 5 and 6 KiB
User          this delegation's goal and accepted follow-ups (pinned)
Assistant/Tool  this delegation's calls and receipts in this workspace
System        dynamic State (and, for Vim, the editor view), replaced every request
```

## Earlier delegations

When the editing layer starts for a workspace, Writer asks Storage for the finished delegations that recorded messages in that workspace, excluding the current one, newest five, oldest first. Each becomes a user message with its goal and an assistant projection:

| Terminal state | Assistant projection |
| --- | --- |
| completed | `[Earlier delegation result in this workspace]` and the delivered summary |
| failed | `[Earlier delegation did not finish]`, the first line of the recorded failure and the edit evidence |
| cancelled | `[Earlier delegation was cancelled]` and the edit evidence |
| interrupted | `[Earlier delegation was interrupted by an app restart]` and the edit evidence |

The edit evidence is counted per workspace from that delegation's completed edit-tool calls attributed to the workspace: "N completed file edits were made in this workspace and may be unverified or unpublished", or "no file edits were made in this workspace". A delegation that failed overall but edited workspace A successfully therefore reads correctly when A is opened, and nothing claims an edit that has no receipt.

## Current delegation, per workspace

Writer keeps one conversation per workspace it has selected in the delegation. Leaving a workspace stores its conversation; selecting it again restores it with the latest pinned goal and the new transition round, and closing the workspace discards it. A workspace selected for the first time starts with the editing prompt, its earlier-delegation history and the pinned goal. The runtime note of recent transitions remains.

## Search and read

Tool history keeps what each `search` matched and what each `read` returned with the file's `revision`. The Vim view in the State shows where the cursor is now. While a file's revision is unchanged its earlier read results stay valid; when it changes they are earlier evidence and the model reads the affected range again.

## Files and acceptance

| Area | Change |
| --- | --- |
| Storage `WriterMessages` | `workspaceHistory(workspaceID:excluding:limit:editTools:)` with the terminal state, goal, result, failure and completed edit-call count. |
| `Workflow/ControlLoop` | Context window with history before the goal, per-workspace conversations, history fetch through `WriterTools`. |
| `Workflow/Delegation` or `Editing` | The projection of records into messages and its Writer.bundle templates. |

Tests cover the query, the projections for each state including per-workspace evidence, restoring a workspace's conversation after switching away and back, and the request layout. `./scripts/check.sh` and `./scripts/build-ios.sh` pass; real-model behavior is checked separately.
