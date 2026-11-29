# Execution Shell

Like an operating-system shell, the Shell takes invocation requests and handles scheduling, resource arbitration, execution and result return. ActionsContainer owns the execution Shell that runs admitted Agent → Action invocation Signals and produces Action → Agent feedback Signals. Agents binds the neutral [ActionExecutionEndpoint](../Contracts/ActionExecutionEngine.swift) to Gateway using the host supplied by App. Gateway carries the registered requests and replies. Actions uses neutral contracts for identity and feedback. The Shell compiles in ExecutionRuntime; its invocation/result contracts (ExecutionEnvelope, ScheduledAction, ExecutionResult, ActionSchedulingError) compile in FunctionContracts.

```mermaid
flowchart LR
    Agents["Agents · invocation Signal"] --> Gateway["Gateway · SignalTransport"]
    Gateway --> Receive["Actions · ActionExecutionEndpoint"]
    Receive --> Shell["ActionExecutionCoordinator"]
    Shell --> Scheduler["ChannelScheduler · Action calls"]
    Shell --> Direct["DirectExecutionDispatcher · Tool calls"]
    Scheduler --> Resources["ResourceCoordinator"]
    Direct --> Resources
    Scheduler --> Port["Container prepare / execute"]
    Direct --> Port
    Scheduler --> Ledger["ActionResultLedger"]
    Ledger -->|"Action terminal"| Results["CallResultSignal"]
    Direct -->|"Tool terminal"| Results
    Results --> Gateway
    Gateway -->|"addressed result"| Agents
```

[ActionExecutionCoordinator.swift](ActionExecutionCoordinator.swift) is the facade. ActionsContainer builds it from the container's own preparation/execution and the resource definitions supplied at composition; it owns an ActionsAdmission that opens at start and closes at invalidation or stop. suspend cancels and joins scheduler, direct and resource work and releases leases so the Shell can reopen. shutdown additionally closes the Shell permanently and preserves primary and cleanup failures. Agents binds the execution host once at service startup through bindSignals, supplying the endpoint-identity check and the feedback exit; before binding, scope checks pass and feedback reports closed. Direct Tool calls, scheduled Action calls and resource leases use the same preparation, permit and cancellation contracts. State nodes are `actions.scheduler`, `actions.direct` and `actions.resources`.

### Scheduling

[`Scheduling/`](Scheduling/) holds ChannelScheduler, its Channel lanes, diagnostics and the passive execution ledger.

The Shell maintains one FIFO per Channel across all callers, with scoped wait trees and separate resource arbitration. [ChannelScheduler](Scheduling/ChannelScheduler.swift) owns ordering, admission, finish, cancel and passive execution observation. Each task root contains phases and nested wait groups. A wait joins preceding parent work, executes ordinary per-Channel FIFO internally and releases its continuation only when closed and all children complete. Open active phases may execute received calls; dormant groups hold no resource locks. The caller selects this tree by sending an ActionCall and supplies the Channel on the scheduled request.

The scheduler keys each root by producer and typed scheduling scope. The execution coordinator admits each round separately on the Action and Tool call lanes. It closes admission at each lane’s End and returns a settlement handle. Finishing or cancelling a round selects that root even when an input uses the same ID string. Session and endpoint cancellation continue to select all matching roots.

The main track is a logical FIFO per scope. A prepared job is stored once in its phase lane with a Shell-wide sequence number. The oldest pending timer marks the first unreleased position. The write stack can accept more jobs and nested opens and closes while this timer runs. A structural close records its sequence, so the execution cursor crosses it only after release and completion of the corresponding phase. Each scope runs at most one timer, even if several pauses have already been acknowledged. A timer starts when reached in token order, including in a dormant group. Expiry never waits for running jobs on other Channels.

```mermaid
flowchart LR
    I["action.call"] --> W["Admit in token order"]
    W -->|"job: reserve Channel position"| P["Phase lanes in the wait tree"]
    W -->|"open / close: push / pop"| P
    W -->|"timed marker"| T["One active timer per scope"]
    T -->|"expiry releases later positions"| E["Eligible head of active phase"]
    P --> E
    E --> F["Earliest outstanding job on its Channel"]
    F --> R["Resource permit and execution"]
    U["tool.call"] --> D["Concurrent direct calls"]
    D --> R
```

The Shell decodes authorized `wait` calls and acknowledges each admitted directive immediately. A timed marker occupies no business Channel. Ordinary Action calls reserve their Channel position even behind a timer. For example, given `A <wait> <wait time="2"/> B </wait>`, B waits for both the two-second timer and A. Those waits can overlap. Consecutive timers in the same scope run in sequence. Finish joins trailing timers even in a scope containing only waits. Interruption cancels the timer and joins queued credential disposal and running cleanup. The original wait receipt remains an admission receipt.

| Boundary | Limit / policy |
| --- | --- |
| Tracked tasks | 64 until finish/cancel |
| Live Channel names | 16 process-wide |
| Unfinished Actions per Channel name | 32 across all tasks, including running/dormant |
| Cumulative Actions / waits per task | 120 / 32; root additional, at most 65 phases |
| Pending directives | 256 across scopes, including a reserved close per open group. Admission rejects overflow. |
| Timed wait | 1–60,000 ms each, 120,000 ms cumulative per scope. |
| Runtime wait depth | Eight; parser also bounds combined lexical depth |
| Preparation admissions | 128 concurrent |
| Finish | One terminal signal and one waiter; duplicate finish rejects |

The Shell assigns a sequence number on successful admission. An active phase can start its Channel head once all earlier admissions on that Channel have finished or been removed. This includes earlier jobs in dormant wait phases across all scope trees. Running jobs hold their Channel through cancellation cleanup. Other Channel heads can start independently. Caller identity identifies the result recipient and the work selected for control, cancellation and settlement. Overflow never evicts admitted work and offers no backpressure or retry queue: the Agents adapter records the failure and cancels the owning tree.

Preparation reserves Channel capacity before the asynchronous prepare hop, validates matching envelope/context and registered endpoint scope, and rechecks scope and admission after actor hops. Actions resolves required resources from the prepared ticket and selects the supplied lease or the current matching owner lease. Rejection discards the credential; each accepted job retains the same report store. Caller cancellation and matching scope cancellation join preparation as well as queued/running work. The Shell executes under ResourceCoordinator's permit; action budgets apply during execution, not queue residence, and Channel/wait has no hidden overall timeout. finish seals a root and joins accepted work; unclosed waits fail invalidSchedule and cancel. A handler failure keeps its terminal report and advances later eligible work. Explicit cancellation removes dormant work and joins running handlers before advancing lanes or releasing resources. Executed effects are not rolled back.

### Instance control

The scheduler creates the per-execution [ActionControlRuntime](Scheduling/ActionControlRuntime.swift) for definitions that declare controls. If the Action supports pause or resume, the scheduled handler registers its controller before start feedback advertises the capabilities. Single-instance cancellation is performed by the scheduler and the existing execution cleanup still produces the terminal result. Runtime state changes and control receipts are delivered independently of execution results. A newer control can replace an in-flight transition, and a scheduled execution joins controls during cleanup before posting its terminal result. Each runtime has one active transition, one pending control, and up to 16 outstanding receipts. A bounded delivery worker can merge intermediate state under pressure and redelivers immutable feedback until acceptance, closure or expiry. The original Channel position, resource permits and deadline still apply during pause.

### Direct calls

[DirectExecutionDispatcher.swift](DirectExecutionDispatcher.swift) admits up to 128 active Tool calls and rejects overflow with directCapacityExceeded. Each accepted ToolCall starts its own task and can run alongside other calls. A caller that requires ordering awaits each completion before submitting the next call. The dispatcher validates endpoint scope, prepares the Tool, rechecks admission and acquires the shared resource permit before execution. It discards preparation on every terminal path. Caller cancellation, suspension and stop join actual work.

### Resources

[`Resources/`](Resources/) holds ResourceCoordinator.

ResourceCoordinator ([Shell/Resources](Resources/ResourceCoordinator.swift)) is the actor-owned arbiter for declared function and host resources, with live permits, bounded handoff and joined cleanup. Agents-authored opaque owner/preemption policy and Actions-supplied native stop callbacks reach it through ResourceDefinition at composition. holdings is the sole occupancy authority; device health, physical stop and Channel ordering are separate. Public snapshots are unlocked or locked(ExecutionOwner?), where nil means host use; release or late completion removes only its matching token. A definition declares owners, lease requirement, executionGroup, explicit preempts and a stop callback; intersecting multi-resource siblings retire together.

run reserves the actual writer before starting its task, binds owner and held IDs with a ResourceExecutionPermit and removes matching transient holdings after joined return. Effects validate the inherited permit; ended, revoked or handed-off uses reject. Caller cancellation remains cancellation unless a returned report carries an independent real execution or cleanup failure. Lease-bound effects also check the live lease and deadline. Unconfigured conflicts fail busy. All affected siblings are reserved before awaiting stop/cancel/revoke/join, and a successful handoff stays reserved until the exact requester grants or retires it. A timed-out request abandons its reservation and fails while coordinator-owned cleanup continues and unlocks only after all old writers end. Cleanup has no default time limit; uncooperative work stays occupied, and software cleanup never proves hardware stop, arrival or clearance.

| Boundary | Limit / policy |
| --- | --- |
| Resource definitions / owners each | 64 / 128 |
| Requested resource set / live leases | Eight / 32 |
| Active uses / retained cleanup attempts | 256 / 32; unfinished cleanup retained |
| Cleanup subscribers | Eight capacity-one completion streams |
| Lease duration | >0 through 60 seconds, explicit renewal |
| Resource waiting queue | None; conflicts and capacity fail explicitly |

Production camera capture requires its persistent lease, acquired through CameraResourceBinding over the same Shell. NexArm's six motors share a writer group and run through the Shell's current-context resource run. Manual Settings control is an explicit host bypass.

### Results and feedback

[`Results/`](Results/) holds the result ledger; ExecutionResult itself is a [contract](../Contracts/ExecutionResult.swift).

[ExecutionResult.swift](../Contracts/ExecutionResult.swift) preserves status, effect certainty, completion, report and failure separately. Queued cancellation is `notStarted`, a failure or cancellation after starting may leave an unknown effect, and success is `contractCompleted`. The scheduler-owned [ActionResultLedger.swift](Results/ActionResultLedger.swift) reserves one of 512 terminal slots by default (configurable 1–1,024) before admitting a feedback-producing action; overflow rejects admission. The feedback policy is `none`, `failuresOnly` or `terminal`. For feedback-enabled Assistant model calls, the ledger records actual execution start before the terminal result. A queued cancellation records the terminal after discarding preparation. A single worker redelivers immutable evidence through the Gateway result signal with backoff capped at one second until acceptance, scope closure, shutdown or a 60-second limit measured from result completion. A temporarily unconfirmed delivery past the limit ends as `expired`, keeps its result and invocation snapshot as evidence and counts toward `expiredResults`. finishRoundDelivery treats `expired` like `closed` and fails the round with resultDeliveryFailed, and reports unconfirmed native cleanup after the round’s deliveries settle. History keeps 256 outcomes with counted oldest eviction, and retained invocation evidence is limited to 32 MiB.

Direct Tools send their value or execution error through the same addressed result exit. The Actions endpoint awaits delivery under the original request's bounded lifetime, retrying temporary pressure without executing the Tool again. Its request reply acknowledges the execution ID after result delivery. Scheduled Action request replies acknowledge enqueue admission. The direct dispatcher attaches the authenticated execution owner before invoking the handler. Independent Tools require no scheduler scope or round seal.

Execution envelopes carry the immutable ActionInvocationSnapshot captured by the producing adapter before effects, so archived references survive scheduling and retries. Agents owns schema projection; Storage owns large evidence archives.

### Passive execution observation

Diagnostics retains 256 records by default (configurable 1–4096) with counted oldest overwrite. ActionExecutionLedger retains all active executions and 100 terminal entries with an eviction count. Eight observers receive newest-one complete snapshots, including initial and final state, and the optional App callback also receives each update; no observer await can block execution. The canonical function path, bounded parameter previews (2048 UTF-8 bytes each, credentials masked) and completion evidence are retained; failure text is limited to 512 characters. Tools never appear in this ledger. Rejected admission has no execution record.
