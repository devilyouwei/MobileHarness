# AgentTask ownership in Actions

## Scope

- [x] Make [AgentTask](../../../MobileHarness/Actions/Tree/AgentTask/README.md) the single owner of task rules, active records, transitions, publication, cleanup and recovery. Keep the Storage module responsible for database access and transactions. Connect its repository to the Node through Actions composition.
- [x] Initialize the Node on Actions startup, reconcile interrupted work, and populate each in-memory list from eligible records. Persist business changes inside the Node before publishing committed values. Specify cancellation, failure and shutdown ordering. Never replay interrupted work automatically.
- [x] Remove task repositories, task mutation ports, initialization, settlement and storage injection from Agents, including Assistant invocation ports and Writer delegation. Preserve peer messaging, execution authorization, workspace checks and model correlation at their owning boundaries. Provide explicit Actions operations for runtime termination and UI presentation.
- [x] Verify startup, repeated registration, multiple owners and conversations, failed writes, completion, cancellation, restart, history and UI consistency. Replace transitional tests and update cross-module documentation.

State itself stays in memory. Task persistence belongs to this business lifecycle. This work is independent of changing private State ownership to a Swift type.

## Target boundary

Follow the [owner State and visibility design](Actions-Owner-State-and-Visibility.md). Keep `AgentTask.list` visible, owner scoped and read-only to consumers. The Node owns its mutations equally for Assistant scheduled Actions and Writer direct Tools. Agents reports workflow facts and consumes typed receipts. The existing peer delegation protocol, model input queue and execution history are separate concerns. This plan supersedes the generic task dictionary proposed in [State generalization](State-Generalization-Task-Removal.md) for active tasks.

### Identity and authorization

- One authenticated owner has at most one active task. The registered Swift metatype determines the private domain. Trusted composition maps that type to the stable database key assistant or writer. Instance replacement, a different execution session, a new round and a process restart cannot select a different task for that role. The original task ID guards terminal writes.
- Remove execution session from the task schema, repository APIs, private ledger, Island grouping and history timeline. Keep the execution lease and incarnation checks in dispatch. Keep Writer delegation checks to prevent a late report settling another job. Preserve request IDs for UI history across restarts and without producer metadata.
- Keep conversation history and pending requirements through the upgrade. When multiple older execution sessions left running rows for one owner, keep the latest update active and retain earlier records as failed with an explicit supersession reason. Use the largest ID to break ties. Do not replay external work or reopen terminal rows.

### Transaction and publication

1. At App composition bind the repository once to the AgentTask factory. Use the [StorageTasks contract](../../../MobileHarness/Storage/Database/AgentTasks/AgentTaskRepository.swift) through an explicit Actions target dependency. Keep database implementation details out of FunctionContracts. Verify database scope with conversation and Writer history at assembly.
2. Serialize transitions for an owner's list. Keep the existing single pending commit per field with explicit busy rejection. Validate capacity before persistence. Bound each role to one running row and retain the requirement count, byte and history read limits.
3. Have Storage return the committed active record or ended ID in the same transaction as the change. Do not split update and active lookup across separate awaits. Capture the operation identity for idempotent settlement. A failed write leaves the previous list and observers untouched. Apply the receipt by task ID, preserving all other owners. Emit one State change for a changed list.
4. Recheck liveness around asynchronous work. If storage commits while cancellation or revocation wins, suppress stale delivery and reconcile from the committed record before accepting new operations or serving an outdated list. Never retry an append blindly. Retain cleanup in the Node independently of Agent lifetime. Report failures explicitly.
5. Publish the authorized foreground task summary through [AgentTaskPresentation](../../../MobileHarness/Actions/Tree/AgentTask/AgentTaskPresentation.swift). Keep this combined UI projection separate from owner reads. Publish the active entries in Assistant then Writer order. A UI or Island failure cannot turn a committed write into a retry. Preserve the [separate Writer progress lifecycle](Agent-Island-Ownership.md#producers-and-proposed-ownership).

### Stop and recovery

| Event | Node behavior |
| --- | --- |
| Close a round, mute, pause or cancel speech | Keep the active task. |
| Replace an Agent instance or revoke its grant | End old access and subscriptions. Preserve active records unless an independent business event ends one. A replacement does not automatically resume execution. |
| Assistant input, inference or execution failure, listening shutdown or host session cancellation | Record the turn outcome independently. Preserve the task for the next decision. |
| Model finish or cancel | Settle the identified task once. Missing work is an error. |
| New conversation | After validating ApplicationControl, Assistant awaits a typed AgentTask.cancel with its own credential before history rotation. Missing work succeeds. Preserve Writer and peer receipts. Surface cancellation errors. |
| Writer execution failure or interruption | Preserve delegation-scoped cleanup and terminal reporting. |
| Installation shutdown | Drain pending operations and clear presentation. Preserve the Assistant row. Retire interrupted Writer work separately. |
| Fresh launch | Seed the Assistant owner State at Node startup from the committed running row. Publish it before the first prompt or trigger. Writer execution grants expire at process exit. Preserve existing interruption handling for those delegations. |

## Cutover and verification

See [engineering verification](../../validation/AgentTask-Ownership.md) for test coverage, failures and limits.

- Bind the Node through Actions composition and App ServiceFactories. Preserve the request-boundary query used by [HistoryFullReadService](../../../MobileHarness/Actions/Tree/History/Reading/HistoryFullReadService.swift) through a narrow read-only projection. Remove writable task references from AssistantRecordStore and AssistantHistoryStore once that reader is wired. Preserve existing task IDs, request boundaries, history pagination and database scope.
- Migrate AssistantTaskActions and Writer registration and terminal reporting to the same Node. Remove AgentTaskWriting, taskWriter, directTask, direct task retirement from Agents, AgentTaskPublication and repository plumbing in AgentRepositories, AgentRuntime, WriterContainer and WriterAgent. Audit both package and Xcode dependencies. Keep a single writer during cutover.
- Cover two owners, two sessions for one owner, stale terminal IDs, concurrent admission, denied access, interrupted writes before and after commit, repeated startup, stop reasons, no automatic replay, history boundaries, UI switching and registration without a Shell. Test real SQLite and explicit in-memory fixtures separately. Update Actions, AgentTask, Agents, Assistant, Writer, Storage, History and App composition documentation when implemented.

## Implementation plan

- In Package.swift and scripts/checks/check-modelkit-boundaries.py give Actions access to StorageTasks only in composition, AgentTask and History. Reject direct use of the task repository or mutation ports in Agents. AgentTaskRepository returns the committed record from the update transaction. SQLiteRepositories leaves running tasks untouched. AgentTaskActionApp reconciles interruptions before business installation and after execution drains. There are no eligible running rows after recovery.
- App ApplicationActionAssembly binds the repository and the two concrete types once. ActionsBusinessAssembly checks the conversation scope, wires AgentTaskPresentation directly and passes a read-only boundary reader to HistoryAssembly. AssistantHistoryStore and AssistantRecordStore carry no task repository.
- Update SQLiteSchema, AgentTaskRepository and SQLiteAgentTaskRepository together. Use a partial unique index on agent_id for running rows and a guarded task ID for settlement. Extend the task-table upgrade to preserve existing business records, request boundaries and unrelated tables. Test reopening, owner isolation, duplicate resolution and failed terminal writes.
- Pass the installation registry to the startup hook in CapabilityModules and ActionsContainer. AgentTaskActionApp initializes the private cell through AgentTaskTypes and ManagedState before the first registration. The same cell serves prompt, read, observe, trigger admission and replacement credentials. In a standalone host the opening endpoint labels the record. A switch between a direct Tool and a native Channel with the same credential must keep that ledger. Start and stop never infer Assistant failure from process lifetime.
- Remove the native session selector in CapabilityTree, ActionsContainer, DirectExecutionDispatcher and AssistantChatLifecycle. WriterTaskReports passes only its delegation. HistoryFullReadService, ConversationHistoryState and ConversationHistoryPresentation correlate tasks within the displayed conversation by request ID and terminal time. Align AgentTaskPresentation and the localized AgentTask.list description with owner scope. Update Tests/Agents, Tests/Storage and their fixtures. Document the runtime session audit in MobileHarness/README.md.
- Use one interactionSessionID in AgentRuntime for the execution boundary shared by the host roles. Retain the authenticated Channel and per-session close behavior. Let PromptTree.Publication refer weakly to the exact publishing handle. AgentPromptRegistry checks current membership before sampling or attributing usage. No session or role fields travel in the publication. Test replacement, foreign registries and closed handles in Tests/Agents/Core.
- Keep the transport session comparison in AgentPeerOutput and validate the complete delegation scope in AgentManager. Remove the redundant public ID and session overload and the repeated checks before each typed operation. Verify a substituted session cannot authorize cancellation in AgentArchitectureTests. Align Core/Runtime and Communication documentation. In VoiceSessionCoordinator, let the feedback branch validate the interaction or the current playback once per check. Preserve cancellation and capture gating. Update the Speech and System tree guides.
- Remove the obsolete runtime session marker from AssistantChatGeneration business metadata and AssistantRecordStore previews. Preserve joined input, action observations and separate diagnostic logs. Verify dispatch and SQLite previews in GenerationRoundTests and SQLiteRecordTests. Update the runtime identity table, Actions and Agents context guides, Assistant workflow and AssistantMessages README.
- Update the owning module READMEs, composition, AgentTask, Contracts, History, database and workflow guides and migrate Tests/Agents and Tests/Storage fixtures to this boundary. Run engineering checks and iOS builds separately from model and device acceptance.

## Assistant editor lifetime

ExecutionProjections uses one stable editor key for Assistant across interaction sessions. AssistantExecutionSession and AgentRuntime leave workspace release to Actions shutdown. ArtifactService keeps the native window boundary and the delegated Writer grant independent. Use the same editor key for Assistant Editor and Vim State publication. Verify cross-session selection, distinct Writer access and release. Align the runtime audit, Agents execution, Assistant and Actions Editor guides.
