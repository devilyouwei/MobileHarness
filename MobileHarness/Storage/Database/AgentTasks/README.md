# Shared agent task repository

[AgentTaskRepository.swift](AgentTaskRepository.swift) defines the StorageTasks port and its in-memory implementation. [SQLiteAgentTaskRepository.swift](SQLiteAgentTaskRepository.swift) implements the same contract in StorageSQLite. All agent roles use the same table. AgentTask owns the write port. updateRecord returns the committed row within the write transaction. The ID-only update delegates to the same implementation. end compares the expected active identity. Each takes a request ID or nil when no model call exists. Optional opening and closing request IDs describe the calls that created and settled a task. They are provenance, independent of conversation ownership, deletion and workspace membership. Appending requirements preserves the opening ID. Runtime settlement can omit the closing ID. Writer history joins on the opening ID through the execution’s recorded messages. Task data stays independent of workspace lifetime.

The read-only AgentTaskBoundaryReading boundaries query looks up an agent and at most 50 request IDs against two indexes. It returns each matching task once in ID order. More than 100 matching tasks fail the read explicitly. Neither query path loads unrelated task history.

## Lifecycle

A partial unique index permits one running row per agent. Update starts a row or appends a requirement. Consecutive equal requirements are idempotent. A task accepts up to 64 requirements totaling 16,384 UTF-8 bytes. A single requirement, result or failure reason is limited to 4,096 UTF-8 bytes. Invalid input fails before mutation.

End compares task ID, agent and running status within one write. Completion stores a summary. Cancellation and failure have distinct statuses and share the reason column. All terminal writes set finishedAt and remove the record from the active list. The synchronous active(agent:) lookup returns the one running record for startup. Actions uses interruptActive only for the owner whose execution cannot resume. No execution session is stored or used to select task rows. History filters by agent and pages by descending task ID, up to 50 rows per request.
