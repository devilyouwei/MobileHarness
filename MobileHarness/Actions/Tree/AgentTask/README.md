# Agent tasks

[Actions](../../README.md) mounts AgentTask once. [AgentTaskActionApp.swift](AgentTaskActionApp.swift) declares the following interface.

| Member | Contract |
| --- | --- |
| AgentTask.update(text) | Start the caller’s task or append a requirement. |
| AgentTask.finish(summary) | Finish the active task with a verified result. Missing active work fails the call. |
| AgentTask.cancel(reason) | Cancel the caller’s active task. Model calls require an active task. Native conversation replacement also succeeds when idle. |
| AgentTask.list | Read only the current owner’s active entries, with id, agent and ordered requirements. |

## Identity and admission

[AgentTaskTypes](AgentTaskTypes.swift) defines the visible record and private State access. The private list lives in the registered type’s State domain. Channel reads, observation and prompt reflection share that in-memory value. Tool callers use the same credential without creating a Channel. Anonymous writes fail.

App composition binds two distinct Swift types to the durable labels assistant and writer. A label from a model or execution session cannot authorize access. The Node verifies the credential and checks the endpoint against the execution context. Execution leases are validated separately by dispatch. The router validates the Assistant round before scheduling. Writer checks the live delegation, selected workspace and revision before Tool dispatch and records success on return. Both paths carry request provenance through the execution context. Actions never calls back into the registered object for task authorization.

An authenticated native cancellation targets the single current Assistant task. It has no execution endpoint, model parameters for identity or delegation authority. A missing record produces no write or notification. A busy field or failed write propagates to the caller before history rotation.

A standalone Node with no durable binding creates a private memory repository for each type. It keeps the original display label when the same owner switches from a direct Tool to a native Channel. It never substitutes for a failed database binding.

## Commit and presentation

The field permits one transition at a time and rejects concurrent writes. The ledger tracks one active task per type across execution sessions. A Writer delegation must match the one that opened the task. For Assistant, a peer message’s delegation ID has no effect on the current conversation task. Each argument must contain non-whitespace text within 4,096 UTF-8 bytes. [Storage](../../../Storage/Database/AgentTasks/README.md) checks aggregate bounds and returns the committed record from the update transaction. Terminal writes compare the stored task ID, role and running status.

A failed write leaves the ledger, observers and UI unchanged. After a commit the Node reconciles the receipt before rechecking caller liveness, even if cancellation or revocation won during the write. Only a changed list emits a notification. [AgentTaskPresentation](AgentTaskPresentation.swift) receives the active records in Assistant then Writer order. The presentation worker coalesces updates and handles Island failures independently.

## Lifetime

Before dispatch opens, the Node loads the running Assistant row and initializes its private State through the installation registry. Trigger admission, read, observation, presentation and the first prompt see the same task. The original ID, requirements and opening request survive a new process. Restoring the row never schedules model or device activity. A startup read error fails startup.

A failed turn, an interrupted reply, listening shutdown or a new Agent instance leaves the task active. A new conversation explicitly cancels only Assistant work. On shutdown the Node drains pending writes and clears presentation while retaining unfinished Assistant work. Writer runs under a separate delegation. Its runtime failure path matches the delegation and its orphaned rows are retired at shutdown or the next startup, when the old execution grant cannot continue. History reads use a separate read-only boundary interface.
