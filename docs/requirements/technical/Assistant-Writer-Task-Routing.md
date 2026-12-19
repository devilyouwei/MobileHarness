# Shared agent tasks and message routing

This design supersedes earlier foreground task, message compression and Writer completion proposals. See [Node injection](Typed-Node-Client.md), [agent integration](Agents-Action-Tree-Migration.md) and [Writer lifecycle](Writer-Delegation-Lifecycle.md).

## Requirements

An agent declares its own sustained work. Forwarding a request through System.send creates no task on behalf of the recipient. A recipient uses AgentTask.update(text:) to record its first requirement and append subsequent amendments. The installation’s OwnerCredential identifies the authenticated caller. The [task ownership plan](AgentTask-Ownership.md) defines restoration across runtime sessions. AgentTask.list shows only that owner’s active entries. Check the latest requirements before each decision and after edits. Newer conflicting instructions take precedence. AgentTask.finish(summary:) commits the result. Only runtime code may fail a running task with a reason. Completion never sends messages, edits files or compacts a conversation.

## Implementation boundaries

- [Storage/Database/AgentTasks](../../../MobileHarness/Storage/Database/AgentTasks/README.md) and Package.swift own a single agent_tasks repository, one active record per owner, ordered bounded requirements, terminal results, recovery and paginated history. Preserve declared requirements and request boundaries. Remove assistant_tasks, message membership, summary folding and writer_executions. Keep chat, files and independent Writer request recovery facts. Upgrade only affected structures on existing installations.
- Actions/Tree/AgentTask and Support/Contracts replace foreground begin/current with update/list. Preserve invocation authority. AgentTask instructions and loaded State supply goals. Workspace owns explicit publication and close. System.send uses trusted routing for questions and reports. Remove the Delegation node.
- App composition binds one repository to the Actions Node. Preserve raw ordered history with the bounded model window. Keep conversation rotation independent of task history. Separate runtime cancellation and error cleanup from model success. Retain scope and grant checks. Writer reads loaded editor and Vim State, sends its own report and finishes separately.
- Actions/Tree/AgentTask owns the combined task projection and publication. Actions wakes the committing owner’s AgentTask.list observers. The shared publication updates the presentation without going through Assistant admission or a worker stream. A later refresh supersedes an older pending snapshot.
- Actions/Tree/History and UI/Settings present original messages annotated with agent task results with requirements, status, times and failure reasons. Progress surfaces consume committed active tasks.
- Update MobileHarness/README.md and the owning Storage database, Actions, Agents, UI and test READMEs with the new flow.

## Explicit cancellation

AgentTask.cancel(reason:) closes the authenticated caller's active record and removes it from AgentTask.list. An empty reason or a reason larger than 4,096 UTF-8 bytes fails the invocation. A model cancellation requires active work. Native conversation replacement succeeds when idle. The managed State context uses the same credential check as finish. Only the runtime may mark failure. A reply interruption keeps the task active.

- AgentTaskActionApp, its bilingual resources, AssistantActionBindings and WriterToolProjection expose one contract for scheduled Actions and direct Tools. Writer runs cancel alone and exits its loop after the receipt. The caller handles notification, workspace operations and cleanup separately.
- Send a stop request to the responsible agent through System.send. Writer admission validates ownership, revokes pending work and joins execution. Record cancellation with its reason after successful cleanup. A cleanup failure is an execution failure. A stop before task declaration creates no record. Never overwrite a committed result.
- AgentTasks and SQLiteSchema version 20261219 use an explicit cancelled status and a reason for cancellation or failure. Retain shared records from 20261215 without guessing the intent of older failures. Preserve unrelated data. Assistant boundaries and Writer edit blocks project the stored status in their message lists. Both distinguish cancellation from failure.
- Update the owning AgentTask, History, Agents, Writer, Storage and architecture READMEs. Verify invalid arguments, session and caller fences, cancellation via both routes, retries, migration and display projection.

Agents/Support/Communication and AssistantChatPeerEvents retain explicit message delivery, ordering, terminal tracking and authenticated routing. Remove the obsolete Writer milestone, declined and question event vocabulary and the unused per-peer goal and fact cache. Keep fixed-task UI input handling independent. Update the Writer and Assistant fixtures to exercise the shipped message format.

WriterMessages.beginRequest stores the original input once and reads sender context from the authenticated message. Remove the unused goal and source-dialog arguments. WriterRecordContracts and WriterRecordsView present original input once, localize execution status and show the cancellation reason separately from runtime failure.

## Assistant task boundaries in history

AgentTask uses the authenticated model request ID from the execution context on first update and model settlement. AssistantChatGeneration records session identity in local request metadata. AgentTasks stores optional opening and closing request IDs on the single task row, independently of message retention. SQLiteSchema indexes both boundaries and preserves the existing shared history on upgrade. Leave unanchored records in task history. Never infer membership from similar text or time alone.

AssistantHistoryStore owns a typed preview query in StorageChat so Actions keeps its existing dependency boundary. HistoryFullReadService reads Assistant boundaries in a bounded indexed batch for each conversation page. Only native conversation detail receives the presentation values. ConversationHistoryState merges by task ID. ConversationHistoryPresentation applies the loaded intervals in dispatch order within the displayed dialog, even across restarts. A cancellation without a closing request can end an anchored interval at the last request before settlement. ConversationHistoryView places the requirements before the opening request, tints the member rows and shows the stored result or reason after settlement. Keep requests visible and individually navigable. Preserve cursors, request counts, prompts and model history.

Update the architecture, database, AgentTasks, AssistantMessages, Assistant workflow, History presentation, UI Settings and Assistant test READMEs. Test pagination, same-round settlement, session changes and independent owners, unanchored records, running and terminal outcomes, and SQLite reopening in the existing Assistant tests.

## Writer management inbox and workspace task history

WriterToolProjection, WriterLayer, WriterWorkspaceState and WriterControlLoop distinguish catalog management, a selected workspace awaiting declaration and editing. The Writer bundle configures Editor and Workspace at startup and supplies localized phase guidance. Management exposes search, page, open, create, close, delete and send without AgentTask tools or AgentTask.list. Opening or creating a workspace selects it without starting work. The next step for an edit must be update. A management report can conclude without declaring a task. A clarification can wait for the requester. Do not infer a task from a command or synthesize a finish.

WriterToolRouting and WriterDelegationState reject edits before dispatch unless the authenticated execution has successfully declared its task for the live workspace. Recheck late amendments before update as well as before settlement. Preserve retry limits, cancellation, history and terminal cleanup. Do not transfer grants on focus changes. Editor and Vim use the same gate. Only the task owner can amend or settle the current task. Opening and closing requests are included in history. Failed attempts before declaration retain diagnostic evidence only.

WriterMessageRepository and SQLiteWriterMessageQueries page received agent_messages for Writer. Resolve management requests by their execution scope. Store original request evidence once. Derive task membership from the indexed agent_tasks opening and closing request IDs, matching writer_messages workspace and execution, with the execution end bounding unanchored runtime failures. This avoids a second writable task ID and a database reset. SQLiteWriterExecutions uses the same membership for workspace list and detail counts. SQLiteWriterCompletion applies both boundaries to prior edit counts and repair evidence. Use this membership for search, expansion and previous-work context. SQLiteWriterMessagePersistence keeps management and refused pre-declaration calls outside the workspace even after selection. A pending declaration retains the selected workspace key so its committed task can anchor the block. Never group management messages into workspace blocks.

WriterRecordQueries projects the inbox and both histories to WriterRecordContracts. WriterRecordsView links a separate inbox above the workspace list. Display incoming messages in reverse order with sender and time. Link management operations to the existing detail page. Preserve workspace task status, requirement order, paging, search, expansion and chronological request details. Keep Task outside the inbox and workspace metadata. WriterRecordQueries exports the same scoped requests and only their execution records, preserving chronological order and the existing byte limit.

Update the architecture, Writer workflow and output, Storage WriterMessages, UI Settings and History presentation guides. Verify the production tool sets, management-only completion, rejected writes, task boundaries, amendments, cancellation, failures, search, paging and detail navigation with Writer tests and native UI fixtures.

### Writer registration and amendment isolation

WriterAgent.capabilities includes the union of all authorized Tools. WriterToolProjection, WriterTools and WriterWorkspaceState select a smaller catalog for each request. A selected workspace exposes the initial update alongside send and close. Committing update covers the original request and all accepted inputs seen by that call. Editing exposes finish and cancel, excludes update and omits the associated registration guide. The bilingual Writer prompts acknowledge the committed requirements in AgentTask.list. Tool results, screenshots, instructions and observations never count as requester amendments.

When the authenticated request has additional accepted inputs, WriterControlLoop temporarily parks editing and requests only update for the unrecorded suffix. Only one successful call is allowed for that batch. Return to the existing editing conversation, including its prior tool receipts and questions, after the commit. A resumed worker must restore earlier editing messages from its journal if the editing window is absent. Keep registration calls in their original history domain. No edit, publication or finish may bypass pending amendments. External stop and runtime failure retain their existing settlement paths.

WriterToolRouting validates the live stage before dispatch. WriterDelegationState checks ownership, workspace, in-flight registration and the accepted input count at the mutation boundary. Failed writes remain retryable without advancing the recorded count. Previously committed inputs cannot be registered again. Keep the shared AgentTask Actions, schema and Assistant policy unchanged.

Update the Writer and Workflow READMEs, the Agents role overview and the Writer test guide. Verify both languages and editing backends, first declaration, repeated calls without new input, real follow-ups, restoration, cancellation, management-only requests and completion using scripted tests. Run the engineering checks and iOS build.

## Task ownership and protocol cleanup

The AgentTask Node defines the shared mutation path for authenticated Assistant Shell calls and Writer direct calls. Both attach the calling request, mutate the same repository and publish the committed list. AgentOutputRouter retains live round checks and WriterDelegationState retains invocation checks and terminal loop control. WriterWorkspaceState uses the declared AgentTask.list key. Runtime cleanup only settles an existing record.

Keep one update and one end requirement on AgentTaskRepository, with optional request anchors. WriterMessageRepository looks up message history owners independently of business task IDs. Keep schema upgrade steps for existing installations.

AgentFixedTaskCoordinator keeps the request ledger for typed inputs and replies. Only AssistantChatContext retains peer receipts for sequencing, recovery and cancellation. Remove unused receipt projections from Memory, ApplicationControl and CameraRequestContext. No perception or control request declares work on the shared task list.

ConversationHistoryState and WriterRecordContracts share one history status. History presentation uses the same symbols, colors and labels on both pages. Remove retired task page copy and compression fixtures. Update the Agents, Storage, UI, History and test guides. Verify peer recovery, owner continuity across sessions, role separation, request anchoring, terminal outcomes, and message history.

## Verification

WriterAgentTests must invoke workspace publication explicitly for both the large-file and revoked-editor cases. A task finish only records a summary. Verify publication persists the document and revocation prevents publication.

Check concurrent agents, session isolation, append and terminal transitions, recovery, history order, UI projection, direct and scheduled calls, Writer routing and workspace checks. Run scripts/check.sh and scripts/build-ios.sh. Separate fixture results from model and device acceptance.
