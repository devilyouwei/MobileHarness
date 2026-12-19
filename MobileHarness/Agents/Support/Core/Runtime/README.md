# Runtime — Instances, private context and task budgets

AgentManager manages role registration and lifecycle. The task budget and result inbox track the work admitted within a role execution scope.

## Boundaries

Runtime owns generic registration, lifecycle, context, short admission, Task authorization and result intake. Roles own subscriptions and workers; persistence and native cleanup are injected by their owners.

```mermaid
flowchart LR
    Roles["Roles / private repositories"] --> Runtime["AgentCore.Runtime"]
    Adapters["Agents input/output adapters"] --> Runtime
    App["App composition"] --> Runtime
```

## Files

| File | Responsibility |
| --- | --- |
| [AgentManager.swift](AgentManager.swift) | Incarnations, private bounded registry, lifecycle, root Channel acquisition via ActionScheduling, execution/Task grants, stop observation and revocation. Task diagnostics distinguish peer deliveries from completed local retirement. |
| [AgentStatus.swift](AgentStatus.swift) | AgentLifecycle and content-free lifecycle/queue/processed-count snapshot. |
| [ProcessingContext.swift](ProcessingContext.swift) | Local request and causality identity; AgentInput adaptation. |
| [SignalProcessing.swift](SignalProcessing.swift) | Input classification, batches with supplied or generated identities, bounded priority inbox and short admission gate. |
| [AgentContext.swift](AgentContext.swift) | Private evidence, work and Task snapshots, context capacities, validation and optional persistence port. |
| [AgentDecisionContext.swift](AgentDecisionContext.swift) | Immutable decision selection and batch consistency. |
| [AgentTaskBudget.swift](AgentTaskBudget.swift) | Cross-round usage with optional request/call limits. |

```mermaid
flowchart LR
    Manager["Manager + private registry"] --> Status
    ProcessingContext --> Admission["Admission gate / inbox"] --> Context
    Context --> Round["Result inbox"] --> Budget
```

## Identity and Task authorization

The manager-isolated registry admits at most 64 roles and rejects duplicates/overflow. Registration creates an incarnation with optional session binding. AgentManager retains up to 64 execution routes. Each live producer and session pair reuses its Actions-issued operation across grants, calls, feedback and resource leases. A new route at capacity fails with capacityExceeded. Interaction retirement removes the mapping before cleanup. Producer stop removes all its mappings. Reopening a session creates a distinct operation and old receipts fail validation. Each Task has at most 32 execution scopes; at most 32 active Task grants are retained. The grant table uses the delegation ID as its key. Validation takes the complete AgentTaskScope and the participant. The stored scope must match, including the delivery session, and the participant must still hold its original registration. The role owns business admission.

Beginning termination atomically checks executor/scope, closes admission and returns the grant generation and registered executions. Bound ports validate incarnation before treating a missing grant as already retired. Retirement and cleanup recovery can be generation-scoped.

Stop retires grants owned by the stopping executor. A requester departure preserves the executor’s grant. A reporting executor may publish an interruption during orderly stop while its endpoint is still valid. Delivery is best effort. Registration and new grants remain fenced during shutdown. Concurrent stops join the same cleanup. Up to four stop observers cancel transport alongside role cleanup. Their completion callbacks run after both have joined so final task settlement precedes credential revocation. A stopped instance cannot restart: replacement requires removal and a new instance. Role pause semantics are independent. ProcessingContext is causality, not an inbound Signal or authorization.

## Context and transactions

Context schema version 1 validates agent/scope/revision, at most 8,192 records (512 KiB each), 8,192 consumed batches, 256 work/Task records and 32 MiB logical Data. The record, consumed-batch and work capacities apply to both live changes and snapshot restoration. Only terminal work is evictable. Overflow rejects unless rolling retention is explicit. Record initialization preserves an explicit ID or creates a UUID and throws only for validation. DecisionContext validates explicit batch members without Storage dependencies.

Common work phases are queued, running, awaitingFeedback, continuation and terminal completed/failed/cancelled/interrupted. Core rejects transitions for missing/terminal work; it does not prescribe every nonterminal transition. Recovery marks interrupted work without replaying effects. Persistence ownership and transactional publication belong to [Context](../../Context/README.md).

## Admission, selection and results

SignalInbox capacity is 1–8,192, ordered by descending priority then FIFO. Same-session/task fusion has at most 128 members; replacement requires an explicit same key. There is no implicit TTL. take(excluding:) skips blocked input; takeAll freezes same-session members by admission sequence in one actor operation. Caller policy selects primary input and exclusions; Core does not infer decision semantics.

AgentAdmissionGate protects short permits and a bounded FIFO with a lock. Cancellation removes waiters; close wakes them with failure. Every owner exit releases its permit, including cancellation after grant. Model/device work cannot hold the permit.


AgentTaskBudget saturates usage counters and applies optional positive limits across continuation rounds. Production request/native limits are nil. Every new user decision has its own budget even while the same business task remains active. Provider and Action deadlines have independent owners.
