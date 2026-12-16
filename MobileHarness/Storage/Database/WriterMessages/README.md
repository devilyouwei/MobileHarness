# Writer requests and delegated executions

A writer_request_scopes row tracks the authenticated input, current workspace, execution state, runtime errors and retirement of a request. Writer messages capture each dispatch and its workspace. beginRequest takes a single original input and derives the sender context from the incoming message. The shared agent_tasks table owns task requirements and results.

`workspaceHistory` returns finished executions that sent requests in a workspace, excluding the current delegation, with the count of completed edit-tool calls in that workspace whose receipts changed content.

The execution repository admits follow-ups from the original sender and session, consumes each message once and records cancellation and completion. Waiting for an answer is live Writer state.

WriterHistoryStore and WriterRecordStore expose delegation and workspace views. Message queries page by stable record identity.

historyOwnerForInput and historyOwnerForMessage resolve message ownership independently of task identity. An input with multiple execution owners fails with a conflict.

The inbox pages agent_messages addressed to Writer by descending creation time and message ID. A reply resolves to the original execution. Management previews select catalog calls and management replies after opening. SQLiteWriterMessagePersistence clears workspace attribution for completed management requests and refused edits. An opening update keeps the selected ID pending task commitment.

Workspace editing history joins the Writer task opening request to its workspace and execution. Only requests between that opening and the closing request in the same execution and workspace are eligible. Active tasks and forced failures without a closing call extend to the final request in that execution. The same bounds apply to previews, counts, search and previous-work context. The shared task owns ordered requirements and the terminal summary or reason. Running edits sort above settled edits. A descending end-time and task-ID cursor disambiguates equal times. Search filters the workspace before pagination across task ID, input, requirements, outcome, message text and target path. The query accepts up to 1,024 UTF-8 bytes and pages of 1 to 50 rows.

The workspace list orders ready rows by content modification time (creation time when missing) and numeric ID descending. The cursor identifies the boundary row for that pair. Each list row and detail count includes dispatched requests within task boundaries in the same read transaction. Bounded tool previews include the target workspaceID so an entry request can identify its destination independently of its own scope. Recovery marks interrupted work and preserves evidence. Reopening history never restarts a model or file operation.

ModelRequestLogRepository owns request logs. Individual request detail attaches ordered prompt attempts for inspection. Clearing logs preserves inputs, tool catalogs, results, delegations and workspaces. Late callbacks do not recreate cleared logs.

Task admission authenticates the original requester rather than an Assistant/Writer sender pair. Follow-up and cancellation must match the original sender and task association; the live role additionally verifies session ownership. Progress, terminal and rejection reports are published once to that requester. Assistant is the current user-facing caller, not protocol-level authority.

This directory stores no publication or delivery state; a report that is not delivered is recorded only in Writer's runtime deliveryFailure snapshot.

Failed workspace history also projects bounded repair evidence from that execution's tool receipts in the same workspace. Across the newest eight relevant calls it retains the latest recorded cycle refusal and includes render diagnostics only if the latest render failed. This uses the existing message journal without a schema change.
