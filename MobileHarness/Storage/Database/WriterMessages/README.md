# Writer requests and delegated executions

This directory owns two independent records. A writer_executions row starts at delegation admission and records waiting, cancellation, completion and retirement. A writer_messages row starts when a model request dispatches. Its delegation and workspace identity preserve the scope at dispatch.

`workspaceHistory` returns finished executions that sent requests in a workspace, excluding the current delegation, with the count of completed edit-tool calls in that workspace whose receipts changed content.

The execution repository commits state transitions, the workspace that subsequent messages are attributed to, input supplements and terminal outcomes. `createWorkspace` always allocates a new workspace for a running delegation, `prepareWorkspace` moves the attribution to a ready workspace, `releaseWorkspace` clears it, and `workspaceIDs` lists every workspace a delegation recorded messages in, in first-use order. The message repository stores control and content requests, responses and tool evidence. Diagnostic wire bytes use the shared request log. Clearing a log keeps business evidence available for history.

WriterHistoryStore and WriterRecordStore expose delegation and workspace views. Message queries page by stable record identity. The workspace list orders ready rows by content modification time (creation time when missing) and numeric ID descending. The cursor identifies the boundary row for that pair. Each list row includes the count of dispatched requests in the same read transaction. Bounded tool previews include the target workspaceID so an entry request can identify its destination independently of its own scope. Recovery marks interrupted work and preserves evidence. Reopening history never restarts a model or file operation.

ModelRequestLogRepository owns request logs. Individual request detail attaches ordered prompt attempts for inspection. Clearing logs preserves inputs, tool catalogs, results, delegations and workspaces. Late callbacks do not recreate cleared logs.

Task admission authenticates the original requester rather than an Assistant/Writer sender pair. Follow-up and cancellation must match the original sender and task association; the live role additionally verifies session ownership. Progress, terminal and rejection reports are published once to that requester. Assistant is the current user-facing caller, not protocol-level authority.

This directory stores no publication or delivery state; a report that is not delivered is recorded only in Writer's runtime deliveryFailure snapshot.

Failed workspace history also projects bounded repair evidence from that execution's tool receipts in the same workspace. Across the newest eight relevant calls it retains the latest recorded cycle refusal and includes render diagnostics only if the latest render failed. This uses the existing message journal without a schema change.
