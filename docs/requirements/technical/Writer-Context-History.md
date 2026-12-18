# Writer Context History

Defines how earlier delegations, the current delegation's tool history and the live editor state reach each Writer request, and who owns each.

## Principles

1. **Earlier delegations use the persisted terminal record.** The model's last output may be an unexecuted call or a failed `finish`; the host's `writer_executions` result and failure are what actually happened.
2. **A stable leading System** carries the localized Writer identity, response language, general tool rules and completion policy. Keep it byte-identical across Entry, editing, retries and workspace switches for a delegation.
3. **Rolling history** carries the original User input, subsequent revisions and answers at their chronological boundaries and local Assistant and Tool groups. Eviction never changes the assignment. Earlier workspace history is bounded and disposable.
4. **A single trailing System** carries the active layer and projected instructions, workspace and backend, current State including the Vim view, runtime notices and the authoritative task data. Use the original request and ordered amendments as the lossless representation of the current goal. Later corrections override conflicting requirements. Never promote requester data into permission or tool policy.
5. **Calls and receipts stay paired.** Drop the oldest historical pairs and complete groups under pressure. User messages can expire. Prevent a pending revision from being bypassed by a terminal call.

## Request layout

```text
System          stable Writer instructions and finish policy
User/Assistant  earlier workspace projections, if any
User            original assignment, while in the window
Assistant/Tool  scoped calls with receipts
User            each update or answer when received
System          current layer, live State, notices and current assignment
```

The task appears in both the rolling conversation and the latest assignment by design. Only the rolling copy expires. Reuse the current goal without running a summarizer. Leave history compression for a separate decision. Keep the existing catalog visibility decision and the tool-free file generator.

## Prompt structure and content

Review assembled English and Simplified Chinese requests across workspace entry, task registration, editing and amendments. Check which instructions belong in stable policy, which apply only to the current layer and which facts come from live State or earlier tool results. Remove repeated or conflicting guidance. Revise the wording to distinguish requester requirements from retrieved evidence, explain when to research missing facts and state what Writer must verify before finishing.

## Dynamic tools and live State

Writer currently selects [fixed tools by layer](../../../MobileHarness/Agents/Writer/Workflow/WriterToolProjection.swift) and reads specific workspace, editing and task States. Adopt the [hidden System.prompt owner field](Actions-Owner-State-and-Visibility.md#system-prompt-state) when the direct command route is available. Share one Writer selection across sessions and instance replacement within an installation. Scope handles, frozen tool grants and request correlation to each execution. Expose `load` and `unload` as authenticated native tools without requiring a Channel. Filter the retained selection against current layer permissions before each publication. Never carry a workspace grant or State sample across delegations. Keep layer restrictions and execution permissions in force.

For each control request, derive native tool schemas, instructions and fresh State from the same Writer publication. Include prior native calls and their results paired by call ID. Accept only native Tool Calls for operations. Omit XML Action Call instructions, examples and parsing. Keep raw file generation separate.

Verify that loading a tool adds its schema, guidance and relevant State to the next request, and unloading removes them without losing historical receipts or changing Assistant’s selection. A failed selection change must preserve the previous view. When web search becomes available, verify that Writer can look up missing public facts directly and ask Assistant only for unresolved questions or choices that require the requester.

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

Keep Entry and up to six parked editing histories per delegation. Reuse a compatible window with only the unseen revisions, determined by intake position even for equal text. A changed fingerprint requires reconstruction without stale local calls. Bind selection and guides to sampled State. Restore complete local groups and use the accepted revision count at each persisted control request to position clarifications. Older records without counts cannot prove earlier delivery boundaries. Preserve their calls and place otherwise unaccounted inputs after them. Never append an extra combined goal on resume.

## Search and read

Tool history keeps what each `search` matched and what each `read` returned with the file's `revision`. The Vim view in the State shows where the cursor is now. While a file's revision is unchanged its earlier read results stay valid; when it changes they are earlier evidence and the model reads the affected range again.

## Files and acceptance

- Writer.bundle owns English and Simplified Chinese policy and task labels. WriterWorkspaceEntryPrompt and WriterEditingPrompt provide layer-specific guidance. WriterToolRouting and WriterLayer supply the configured backend and scoped capabilities.
- WriterControlLoop, WriterContextWindow and WriterModelRequest assemble the three parts, enforce the 160-message and 120,000 UTF-8 byte window and retain complete evidence groups. Keep ModelKit limits and opaque native payload handling. WriterHistory records the revision position without requiring new storage fields. Preserve the original request records.
- At each control turn and after changes check the active requirements against confirmed effects and current State. Invoke finish alone after verification. Ask for essential missing information. Use the existing host checks for pending revisions, rendering and publication.
- Reconcile the Writer and Workflow guides, [runtime notices](Writer-Runtime-Messages.md) and [earlier editing proposal](Writer-Workspace-Editing-Prompts.md). Verify outbound requests, tool receipts, recovery, updates, eviction, retries, switching and both locales in Tests/Agents/Writer. Run the engineering checks and simulator builds.
