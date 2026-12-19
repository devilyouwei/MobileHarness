# Writer request lifecycle

## Goals

Execute an authenticated request once, retire its authority once and keep task results independent from workspace and message delivery. Writer depends on shared agent protocols. The [shared task design](Assistant-Writer-Task-Routing.md) defines the model interface.

## Ownership and transitions

| Owner | Facts |
| --- | --- |
| AgentLifecycle | The in-memory role can be registered, running, paused, stopped or failed. |
| writer_request_scopes | One execution grant, its original input, workspace attribution, run state, failure and retirement. |
| agent_tasks | Each owner's declared requirements and terminal result across execution sessions. |

Pause belongs to the role. An individual request can be cancelled or completed. A successful question sent with System.send followed by a turn without calls yields while the request remains running. Follow-ups are authenticated against its requester. The next model request receives the message in chronological order. An explicitly sent report is visible to the requester. Successful scope retirement supplies no second report.

### Completion and retirement

A running request may enter cancelling when the requester asks to stop. Terminal execution states are completed, failed, cancelled and interrupted. Cancellation acknowledges an authenticated stop request or the model’s explicit AgentTask.cancel(reason:). Interruption covers lifecycle loss or process recovery and may leave partial effects. Report interruption through the failed transport status. Clients should inspect workspace evidence before retrying.

Persist completion once. Guard repeated and competing commits with the stored run state and completion marker. Keep the execution slot occupied until retirement succeeds. The single-writer index covers pending and failed retirement. A busy rejection acquires no grant. Record cleanup failures independently from the committed model result. On restart, mark abandoned running or cancelling scopes interrupted, release stale grants and fail abandoned Writer tasks with a reason. Preserve unfinished Assistant tasks. Never replay a user-facing report during recovery.

### Task and UI

The model declares its own task through update and appends amendments. It explicitly saves or publishes, sends its report, and calls finish with a summary. Cancellation records a separate reason and leaves workspace selection unchanged. The host can fail active work on terminal errors. Completion preserves open workspaces and selected buffers. Task history shows results by agent. Writer records retain execution and workspace detail. Assistant uses the shared State and ordinary messages.

## Affected files and acceptance

[SQLiteSchema](../../../MobileHarness/Storage/Database/SQLiteSchema.swift) upgrades the task schema. [WriterMessages](../../../MobileHarness/Storage/Database/WriterMessages/) owns execution persistence. [Writer](../../../MobileHarness/Agents/Writer/) owns admission, messages and grant retirement. [History](../../../MobileHarness/Actions/Tree/History/) presents task records. Exercise concurrent admission, cancellation, requester loss, pause, restart, terminal conflicts, failed retirement, workspace attribution and single delivery in the Storage and Writer suites.
