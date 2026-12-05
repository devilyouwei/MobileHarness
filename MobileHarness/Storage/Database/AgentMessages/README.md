# Agent message records and invocation evidence

SQLite exposes peer messages and immutable invocation evidence through separate repository protocols. The latter reads and writes the existing invocation_evidence table with its original owner context.

AgentMessageRepository stores immutable message bodies, sender and receiver identities, correlation and receipt timestamps. A deduplication key is scoped to the sender and receiver. Reusing it with a conflicting identity or payload fails.

A receiver can associate a message with an existing exchange before consumption. Writer checks consumed status to avoid processing an admitted message twice. Received and consumed timestamps describe handling of the message. The delegated task has its own terminal record. The repository also stores immutable invocation evidence for later inspection.

## Signal evidence

source_session_id records the authenticated submitting session; legacy absence remains unknown.

invocation_evidence stores immutable Data keyed by UUID and owner context, bounded to 4 MiB plus encoding overhead per entry. Conflicting reuse fails. Invocation snapshots reference this archive instead of enlarging agent_messages payloads. Evidence persists for historical replay; no automatic age eviction is applied. New task events use agent.task.events.v1.

received_at/consumed_at record the receiver's own trace of a message. The consuming Agent owns subscriptions; this repository provides no publication state, pending-delivery scheduling or recovery reads.
