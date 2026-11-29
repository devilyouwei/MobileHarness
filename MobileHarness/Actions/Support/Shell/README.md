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

[ChannelScheduler](Scheduling/ChannelScheduler.swift) owns the source main queues and the business sub-channels within the App-scoped Shell. Each registered Agent incarnation has a main FIFO. Agent Signals supply the incarnation from the first token. Scopes opened through the ownerless host interface use a source-only main FIFO. The ordered sender receives a short admission receipt for each token and can append more tokens while that FIFO is blocked. Actions reserves capacity at admission. It transfers the job to its configured business FIFO when the main queue releases it. This transfer on the Shell actor determines order between sources.

![Assistant and Writer each handle waits on their own main FIFO. The Shell routes released Actions to the shared Speech, Caption, Expression or Camera FIFO.](../../../../imgs/actions-shell-channels.svg)

| Token at the main queue head | Condition for advancing |
| --- | --- |
| Ordinary Action | Append it to its business FIFO and read the next token immediately. Each business Channel runs one job at a time and remains occupied through cleanup. |
| `<wait>` | Wait for all earlier releases from this main, including jobs still queued on a business Channel. Push a new frame. Its actions can start as they arrive. |
| `<wait time="3">` | Admit the opening and pause together. After all prior releases settle, push the frame and run the timer before releasing its body. |
| `</wait>` | Wait for the current frame's released work to settle. Pop the frame and advance. Nested frames close last in, first out. |
| `<wait time="3"/>` | Start one three-second timer on reaching the head. On expiry, advance. Earlier released jobs continue on their business Channels. |

For a five-second A and B on an independent idle Channel, `<wait>A</wait><wait time="3"/>B` starts B at second eight. `A<wait time="3"/>B` starts B at second three, or second five if both use the same Channel. In `A<wait><wait time="3"/>B</wait>` the opening holds the timer until A finishes, so B starts at second eight. The shorthand `A<wait time="3">B</wait>` has the same timing and closing barrier. Another Agent can release to Camera during any of these waits. Its position depends on when it reaches Camera.

The typed scope identifies which jobs, frames and timer to join or cancel. Each scope validates tag pairing at admission even when its main queue has yet to reach those tags. Round End seals its lane and joins buffered calls, trailing waits and effects. Session and endpoint interruption retire the selected work from both queues and join its timer, preparation, credential disposal and running cleanup. The timer checks the scope lifetime on wake. Independent scopes retain their work and surviving jobs retain their business FIFO order.

| Boundary | Limit / policy |
| --- | --- |
| Tracked scheduling scopes | 64 until finish/cancel |
| Live Channel names | 16 per Shell |
| Unfinished Actions per Channel name | 32 across preparing, main-queued, business-queued and running calls |
| Cumulative Actions / paired waits | 120 Actions and 32 paired waits per scope |
| Pending directives | 256 across scopes, including a reserved close per open group. Admission rejects overflow. |
| Timed wait | 1–60,000 ms each, 120,000 ms cumulative per scope. |
| Runtime wait depth | Eight frames plus the root. The parser also bounds lexical depth. |
| Preparation admissions | 128 concurrent |
| Finish | One terminal signal and one waiter; duplicate finish rejects |

Preparation reserves Channel capacity before the asynchronous prepare hop, validates matching envelope/context and registered endpoint scope, and rechecks scope and admission after actor hops. Actions resolves required resources from the prepared ticket and selects the supplied lease or the current matching owner lease. Rejection discards the credential; each accepted job retains the same report store. On cancellation, removing a queued job releases admission capacity immediately. The scope joins disposal of its credential, and a released job counts toward its main's outstanding work through disposal. A running job retains its business Channel through cleanup. The Shell executes under ResourceCoordinator's permit; action budgets apply during execution, not queue residence, and Channel/wait has no hidden overall timeout. finish seals a root and joins accepted work; unclosed waits fail invalidSchedule and cancel. A handler failure keeps its terminal report and advances later eligible work. Explicit cancellation removes dormant work and joins running handlers before advancing lanes or releasing resources. Executed effects are not rolled back.

### Instance control

The scheduler creates the per-execution [ActionControlRuntime](Scheduling/ActionControlRuntime.swift) for definitions that declare controls. If the Action supports pause or resume, the scheduled handler registers its controller before start feedback advertises the capabilities. Single-instance cancellation is performed by the scheduler and the existing execution cleanup still produces the terminal result. Runtime state changes and control receipts are delivered independently of execution results. A newer control can replace an in-flight transition, and a scheduled execution joins controls during cleanup before posting its terminal result. Each runtime has one active transition, one pending control, and up to 16 outstanding receipts. A bounded delivery worker can merge intermediate state under pressure and redelivers immutable feedback until acceptance, closure or expiry. The original Channel position, resource permits and deadline still apply during pause.

### Direct calls

Tool calls have no scheduling Channel. Each admitted call goes from ActionExecutionCoordinator.execute to DirectExecutionDispatcher in its own task, independently of other calls, including calls to the same function. A Tool never enters a source main FIFO or a business FIFO and an Action wait cannot hold it. A Skill’s optional channel is ignored for Tools. The Gateway channels `tool.call` and `tool.call.result` carry the request and its result. Resource permits, admission capacity and explicit ordering chosen by the caller still apply.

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
