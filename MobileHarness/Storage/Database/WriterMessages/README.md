# Writer requests and delegated executions

This directory owns two independent records. A writer_executions row starts at delegation admission and records waiting, cancellation, completion and retirement. A writer_messages row starts when a model request dispatches. Its delegation and workspace identity preserve the scope at dispatch.

The execution repository commits state transitions, selected workspace, input supplements and terminal outcomes. The message repository stores control and content requests, responses and tool evidence. Diagnostic wire bytes use the shared request log. Clearing a log keeps business evidence available for history.

WriterHistoryStore and WriterRecordStore expose delegation and workspace views. Queries page by stable record identity. Recovery marks interrupted work and preserves evidence. Reopening history never restarts a model or file operation.

ModelRequestLogRepository owns request logs. Individual request detail attaches ordered prompt attempts for inspection. Clearing logs preserves inputs, tool catalogs, results, delegations and workspaces. Late callbacks do not recreate cleared logs.

Task admission authenticates the original requester rather than an Assistant/Writer sender pair. Follow-up and cancellation must match the original sender and task association; the live role additionally verifies session ownership. Progress, terminal and rejection reports are published once to that requester. Assistant is the current user-facing caller, not protocol-level authority.

This directory stores no publication or delivery state; a report that is not delivered is recorded only in Writer's runtime deliveryFailure snapshot.
