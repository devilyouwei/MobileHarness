# TODO — Move task ownership to Actions

## Scope

- [ ] Make [AgentTask](../../../MobileHarness/Actions/Tree/AgentTask/README.md) the single owner of task rules, active records, transitions, publication, cleanup and recovery. Keep the Storage module responsible for database access and transactions. Connect its repository to the Node through Actions composition.
- [ ] Initialize the Node on Actions startup, reconcile interrupted work, and populate each in-memory list from eligible records. Persist business changes inside the Node before publishing committed values. Specify cancellation, failure and shutdown ordering. Never replay interrupted work automatically.
- [ ] Remove task repositories, task mutation ports, initialization, settlement and storage injection from Agents, including Assistant invocation ports and Writer delegation. Preserve peer messaging, execution authorization, workspace checks and model correlation at their owning boundaries. Provide explicit Actions operations for runtime termination and UI presentation.
- [ ] Verify startup, repeated registration, multiple owners and conversations, failed writes, completion, cancellation, restart, history and UI consistency. Replace transitional tests and update cross-module documentation.

State itself stays in memory. Task persistence belongs to this business lifecycle. This work is independent of changing private State ownership to a Swift type.

## Target boundary

Follow the [owner State and visibility design](Actions-Owner-State-and-Visibility.md). Keep `AgentTask.list` visible, owner scoped and read-only to consumers. The Node owns its mutations equally for Assistant scheduled Actions and Writer direct Tools. Agents reports workflow facts and consumes typed receipts. The existing peer delegation protocol, model input queue and execution history are separate concerns. This plan supersedes the generic task dictionary proposed in [State generalization](State-Generalization-Task-Removal.md) for active tasks.

### Identity and authorization

- Resolve a private domain from the authenticated instance credential. A registered type can have multiple active tasks across conversations. Keep the existing single running record per business agent and session. A session identifies the target record within the domain. A terminal operation must match the expected task ID and active status. A stale cancellation must never end a replacement task.
- Keep durable business labels and request IDs for history. Bind the supported Assistant and Writer types to their existing storage identities in trusted composition. Reject collisions and unknown persistent bindings. Never persist a Swift metatype address or use a database label, JSON agent ID or request parameter to authorize access. Registration of arbitrary classes and actors must continue to work without a repository identity.
- A production task mutation requires a configured repository and validated business context. Allow an explicitly selected in-memory repository for standalone hosts and fixtures. Never fall back to volatile success after a storage or authorization failure.
- Preserve Assistant input and request validation. Preserve Writer's live delegation, selected workspace, task workspace, outstanding revision and terminal checks in [WriterDelegationState](../../../MobileHarness/Agents/Writer/Workflow/Delegation/WriterDelegationState.swift). Trusted dispatch binds validated operation identity and correlation to one invocation. Reject stale facts before the write. Writer advances its registration and completion bookkeeping only from the receipt. No model argument or injected task-writing callback can claim this authority.

### Transaction and publication

1. At App composition bind the repository once to the AgentTask factory. Use the [StorageTasks contract](../../../MobileHarness/Storage/Database/AgentTasks/AgentTaskRepository.swift) through an explicit Actions target dependency or a Node-owned adapter in composition. Keep database implementation details out of FunctionContracts. Verify database scope with conversation and Writer history at assembly.
2. Serialize transitions for an owner's list. Keep the existing single pending commit per field with explicit busy rejection. Validate capacity before persistence. Bound active records per type, recovery pages, mutation input and history reads. Choose the active-record cap from the simultaneous session and delegation bounds and test the exact limit and overflow before cutover.
3. Have Storage return the committed active record or ended ID in the same transaction as the change. Today update and active lookup are separate awaits. Capture the operation identity for idempotent settlement. A failed write leaves the previous list and observers untouched. Apply the receipt by task ID, preserving all other sessions. Emit one State change for a changed list.
4. Recheck liveness around asynchronous work. If storage commits while cancellation or revocation wins, suppress stale delivery and reconcile from the committed record before accepting new operations or serving an outdated list. Never retry an append blindly. Retain cleanup in the Node independently of Agent lifetime. Report failures explicitly.
5. Publish the authorized foreground task summary through [AgentTaskPresentation](../../../MobileHarness/Actions/Tree/AgentTask/AgentTaskPresentation.swift). Keep this session-level UI projection separate from owner reads. Recheck foreground identity and revision after asynchronous reads. A UI or Island failure cannot turn a committed write into a retry. Preserve the [separate Writer progress lifecycle](Agent-Island-Ownership.md#producers-and-proposed-ownership).

### Stop and recovery

| Event | Proposed Node behavior |
| --- | --- |
| Close a round, mute, pause or cancel speech | Keep the active task. |
| Replace an Agent instance or revoke its grant | End old access and subscriptions. Preserve active records unless an independent business event ends one. A replacement does not automatically resume execution. |
| Explicit finish, cancel, abandoned conversation or failed execution | Settle the identified task once with the appropriate outcome. Runtime failure requires trusted lifecycle authority. Preserve peer and history receipts. |
| Installation shutdown | Stop admission, cancel or join pending operations, reconcile committed writes, finish presentation cleanup and release cells before closing storage. Surface outstanding business interruptions. |
| Fresh launch | The Node reconciles interrupted records once before serving tasks. Preserve the existing failed outcome for abandoned running work. Initialize a private list only from eligible records for the verified type. Never infer permission from a stored record or replay a model call. |

Today [Assistant stop](../../../MobileHarness/Agents/Assistant/Workflow/AssistantChatLifecycle.swift) calls failTask and [SQLite startup](../../../MobileHarness/Storage/Database/SQLiteRepositories.swift) invokes agentTasks.recoverInFlight(). Move the decision about interrupted task records into AgentTask. Storage provides an idempotent transaction. Retire the unconditional task recovery call as the Node takes over. Keep message and Writer execution recovery independent. Define an explicit stop reason at the lifecycle boundary so ordinary replacement cannot masquerade as failure.

## Cutover and verification

- Bind the Node through Actions composition and App ServiceFactories. Preserve the request-boundary query used by [HistoryFullReadService](../../../MobileHarness/Actions/Tree/History/Reading/HistoryFullReadService.swift) through a narrow read-only projection. Remove writable task references from AssistantRecordStore and AssistantHistoryStore once that reader is wired. Preserve existing task IDs, request boundaries, history pagination and database scope.
- Migrate AssistantTaskActions and Writer registration and terminal reporting to the same Node. Remove AgentTaskProviding, AgentTaskWriting, taskWriter, directTask, direct task retirement from Agents, AgentTaskPublication and repository plumbing in AgentRepositories, AgentRuntime, WriterContainer and WriterAgent. Audit both package and Xcode dependencies. Keep a single writer during cutover.
- Cover two owners, two sessions for one owner, stale terminal IDs, concurrent admission, denied access, interrupted writes before and after commit, repeated startup, stop reasons, no automatic replay, history boundaries, UI switching and registration without a Shell. Test real SQLite and explicit in-memory fixtures separately. Update Actions, AgentTask, Agents, Assistant, Writer, Storage, History and App composition documentation when implemented.
