# Assistant request history

Each dispatched model request creates an Assistant message. A batch shares one row and a follow-up request gets a new row linked to its cause. The input key enforces idempotency and position determines order. Prepared or discarded inputs remain outside durable message history.

AssistantHistoryStore serializes history mutation. It exposes the optional database scope for composition. Actions History reads task boundaries independently of this store. Under the dispatch write gate, resetUndispatchedInput releases a failed preparation’s transient requests, rendered messages, tool definitions and batch membership. The admitted input can then be prepared again. A dispatched invocation or terminal turn prevents a reset. AssistantRecordStore uses separate conversation, message and model log ports. Indexed history orders original model requests by dispatch order. Previews project recorded action observations. Actions History resolves task boundaries using the request IDs on each conversation page, independently of any producer session metadata.

The SQLite writer trims leading and trailing whitespace and newlines from the assembled Assistant reply. Interior whitespace is preserved across streamed fragments. When trimming changes the body, the original generation remains available for interruption byte ranges.

Business input, generated text, tool calls and action outcomes survive clearing the request log. Diagnostic prompt images come from that log. Recovery preserves interrupted request evidence and leaves execution decisions to Assistant.

The model identity is saved at dispatch for the first round and each ReACT round. Timeline pages carry up to 240 characters of the recorded action observations with an ellipsis when shortened. Individual request detail reads the full observations and attaches ordered prompt attempts from ModelRequestLog. Clearing request logs removes transport evidence and leaves the business text available.

Interruption settlement updates the dispatched request by ID. Storage validates and concatenates unique UTF-8 ranges in submission order. The response stores structured `replyTruncation` evidence alongside the retained text and original generation. The SQLite writer removes the reserved interruption marker from Assistant text and drops legacy `markerText` metadata. Full model traffic remains in [ModelRequestLog](../ModelRequestLog/README.md). The same settlement can be retried. Conflicting results are rejected. Tool pairing and the Action journal are preserved. Confirmed keyword decisions are also associated with the matching admitted ASR input when available.

Request metadata records sampled Actions State paths and the action and tool catalogs. The table reserves the old `skills_json` column in its existing schema so installed databases remain readable. Request readers and writers use the current fields.
