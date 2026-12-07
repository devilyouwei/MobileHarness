# Execution Shell

ActionExecutionCoordinator routes scheduled actions and direct tools through shared resource admission. The result ledger retains their outcomes and the coordinator joins outstanding work during shutdown.

ActionsContainer exposes the coordinator directly to its caller and injects an optional admission observer. Before enqueue the coordinator asks the observer for a completion callback. It invokes that callback once per accepted admission ticket. ActionsContainer binds this interface to caller-local mount accounting. Rejections, direct Tools and late credits after session closure or node reload cannot retain a node.

```mermaid
flowchart LR
    Caller --> Container[ActionsContainer]
    Container --> Scheduler
    Container --> Direct[Direct tool dispatcher]
    Scheduler --> Ledger
    Ledger -->|ExecutionResult| Caller
    Direct -->|ActionCompletion| Caller
```

[ActionExecutionCoordinator.swift](ActionExecutionCoordinator.swift) is the facade. ActionsContainer builds it from the container's own preparation/execution and the resource definitions supplied at composition; it owns an ActionsAdmission that opens at start and closes at invalidation or stop. suspend cancels and joins scheduler, direct and resource work and releases leases so the Shell can reopen. shutdown additionally closes the Shell permanently and preserves primary and cleanup failures. Agents binds the execution host once at service startup through bindFeedback, supplying the endpoint-identity check and the feedback exit; before binding, scope checks pass and feedback reports closed. Direct Tool calls, scheduled Action calls and resource leases use the same preparation, permit and cancellation contracts. The direct dispatcher rejects a second active call with the same owner, execution ID, input and batch before starting its handler. State nodes are `actions.scheduler`, `actions.direct` and `actions.resources`.

[Config.swift](Config.swift) provides Shell defaults and policy bounds. Active work, pending result delivery and settled history each have explicit capacity. Existing constructor overrides are validated by the owning component.

### Scheduling

[`Scheduling/`](Scheduling/) holds ChannelScheduler, diagnostics and the passive execution ledger. Inside ChannelScheduler, each Channel holds its queued jobs and one running job.

The scheduling rules apply to every registered Action. A source, scheduling scope, lane, tag phase and unfinished dependencies determine when a job can run. The scheduler compares Action identifiers when matching an end to its opening. It delegates argument validation and effects through the injected [ActionsExecutionPort](../Contracts/ActionsExecutionPort.swift). Adding a handler that uses the existing tag forms and lane rules requires changes only to its capability and registration. For example, the [Wait handler](../../Tree/SystemActions.swift) implements its own delay.

[ChannelScheduler](Scheduling/ChannelScheduler.swift) owns the Channel Tree. Each source incarnation has its own root FIFO. Ownerless calls use a root keyed by source. All roots feed the same business nodes. For example, Speech.Playback.speak visits its source root, Speech and Speech.Playback. The scheduler actor orders arrivals at each node across sources. Each node forwards descendant phases in order and runs one local phase at a time. Forwarding releases the transit slot immediately.

![Assistant and Writer route through shared Speech to its Playback and Detection children.](../../../../imgs/actions-shell-channels.svg)

| Phase at its destination | Ordering |
| --- | --- |
| Ordinary call | Execute when the FIFO reaches it. Previously forwarded work may continue on child Channels. |
| Start | Wait for this node's previously forwarded unfinished phases. A shared node includes every source. A root includes only its source. An already completed start contributes no dependency on its future end. Release the slot after start succeeds and enable its lexical body. |
| End | Join lexical descendants before entering the route. The source holds later calls through the closing path. Other sources can still enter it while the close awaits its body. Execute end at the opening's destination. |

For `<express emotion="smile">Hello.</express>`, one expression spans the two independent text effects.

```mermaid
sequenceDiagram
    participant M as Source root
    participant E as Expression FIFO
    participant S as Speech.Playback via Speech
    participant C as Avatar FIFO
    M->>E: Release express.start
    E-->>M: Smile presented, lane free
    par Mapped speech
        M->>S: Speak Hello
        S-->>M: Playback finished
    and Mapped caption
        M->>C: Print Hello
        C-->>M: Caption finished
    end
    M->>E: Release express.end
    E-->>M: Previous expression restored
```

For a five-second A and B on an independent idle Channel, `<wait>A</wait><wait time="3"/>B` starts B at second eight. `A<wait time="3"/>B` starts B at second three, or second five if both use the same Channel. In `A<wait><wait time="3"/>B</wait>` the opening holds the timer until A finishes, so B starts at second eight. The shorthand `A<wait time="3">B</wait>` has the same timing and closing barrier. Another Agent can release to Camera during any of these waits. Its position depends on when it reaches Camera.

The Wait handler owns its argument range and cancellable sleep. A timed opening occupies one start phase, like every other opening.

The admission stack records the opening instance of each paired call. The Shell reserves its closing credential and matches closes last in, first out. Each main retains unfinished phases and their earlier dependencies. A release scan keeps blocked jobs in source order on their lane. A business end enters the global FIFO only after its body settles. A nested main opening can therefore join prior work without waiting on the eventual end of its still-open ancestor.

Both phases use the opening invocation and result slot. The close request has its own admission ticket. Start failure cancels unstarted descendants, joins cleanup and retains the original failure. A missing close fails settlement. A failed end marks cleanup unconfirmed even under silent feedback. The scope joins its remaining phases and preserves the primary and cleanup errors together. During cancellation the Shell fences fresh admissions, discards queued credentials, joins running phases, and invokes retained ends from deepest to shallowest. Other sources keep their own release order. A handler must make end safe after a partial start and restrict cleanup to its own instance.

| Boundary | Limit / policy |
| --- | --- |
| Tracked scheduling scopes | `maximumTrackedScopes` defaults to 64 until finish/cancel. The `actions.scheduler` snapshot reports this count under `inputs`. |
| Live Channel names | 16 distinct active business prefixes per Shell |
| Unfinished Actions per Channel name | 32 reservations per business prefix. Transit reservations release at forwarding. The destination reservation is retained through settlement, including the end of a pair. Accepted closing phases use their reserved credentials and group budget. |
| Cumulative Actions / paired groups | `ActionCallLimits.callsPerScope` (120) logical Action calls and 32 paired groups per scheduling scope. The Agents parser applies the same constant to one response. |
| Buffered main jobs and paired boundaries | 256 across scopes, including a reserved close per open group. Admission rejects overflow. |
| Paired Action nesting depth | Eight frames plus the root. The parser also bounds lexical depth. |
| In-flight admission tasks | 128, including tasks preparing invocations. The `preparing` snapshot field reports preparations in progress. |
| Finish | One terminal signal and one waiter; duplicate finish rejects |

Preparation reserves Channel capacity before the asynchronous prepare hop, validates matching envelope/context and registered endpoint scope, and rechecks scope and admission after actor hops. Actions resolves required resources from the prepared ticket and selects the supplied lease or the current matching owner lease. Rejection discards the credential; each accepted job retains the same report store. On cancellation, removing a queued job releases admission capacity immediately. The scope joins disposal of its credential, and a released job counts toward its main's outstanding work through disposal. A running job retains its business Channel through cleanup. The Shell executes under ResourceCoordinator's permit; action budgets apply during execution, not queue residence, and Channel/wait has no hidden overall timeout. finish seals a root and joins accepted work; an unclosed paired Action fails with invalidSchedule and triggers cleanup. A handler failure keeps its terminal report and advances later eligible work. Explicit cancellation removes dormant work and joins running handlers before advancing lanes or releasing resources. Executed effects are not rolled back.

### Model-facing prompts

The Shell owns the model-facing description of its own behavior. The text is bilingual Markdown compiled into the Actions index by `ActionAppIndexPlugin` and exposed by [ActionPrompts.swift](../../Composition/ActionPrompts.swift) with exact-language selection and English fallback. It is independent of the tree, and the caller places it directly before the tree.

| Source | Interface | Content |
| --- | --- | --- |
| [ShellPrompt.en.md](ShellPrompt.en.md), [ShellPrompt.zh-Hans.md](ShellPrompt.zh-Hans.md) | `ActionShellPrompt(language:)` | Ordinary and paired call forms, root commands outside pairs, Channel FIFO and forwarding, the opening and close waits, the `wait` forms, timing examples, failures and limits. It states that the tree below follows these rules. |

`{{name}}` placeholders in the Shell text render from `ExecutionLimits`, so the stated pair, depth, Channel and live-Channel limits match enforcement. A missing text or an unresolved placeholder throws `ActionPromptError`. The examples follow the scheduler rules above and the timing cases asserted in ChannelSchedulerTests. The Agents prompt tests parse every XML example with the real parser.

### Instance control

The scheduler creates the per-execution [ActionControlRuntime](Scheduling/ActionControlRuntime.swift) for definitions that declare controls. If the Action supports pause or resume, the scheduled handler registers its controller before start feedback advertises the capabilities. Single-instance cancellation is performed by the scheduler and the existing execution cleanup still produces the terminal result. Runtime state changes and control receipts are delivered independently of execution results. A newer control can replace an in-flight transition, and a scheduled execution joins controls during cleanup before posting its terminal result. Each runtime has one active transition, one pending control, and up to 16 outstanding receipts. A bounded delivery worker can merge intermediate state under pressure and redelivers immutable feedback until acceptance, closure or expiry. The original Channel position, resource permits and deadline still apply during pause.

### Direct calls

Tool calls have no scheduling Channel. Each admitted call goes from ActionExecutionCoordinator.execute to DirectExecutionDispatcher in its own task, independently of other calls, including calls to the same function. A Tool never enters a source main FIFO or a business FIFO and an Action wait cannot hold it. Tool requests use the direct execution interface and return results in process. Resource permits, admission capacity and explicit ordering chosen by the caller still apply.

[DirectExecutionDispatcher.swift](DirectExecutionDispatcher.swift) admits up to 128 active Tool calls and rejects overflow with directCapacityExceeded. Each accepted ToolCall starts its own task and can run alongside other calls. A caller that requires ordering awaits each completion before submitting the next call. The dispatcher validates endpoint scope, prepares the Tool, rechecks admission and acquires the shared resource permit before execution. It discards preparation on every terminal path. Caller cancellation, suspension and stop join actual work.

### Resources

[`Resources/`](Resources/) holds ResourceCoordinator.

ResourceCoordinator ([Shell/Resources](Resources/ResourceCoordinator.swift)) is the actor-owned arbiter for declared function and host resources, with live permits, bounded handoff and joined cleanup. Agents-authored opaque owner/preemption policy and Actions-supplied native stop callbacks reach it through ResourceDefinition at composition. holdings is the sole occupancy authority; device health, physical stop and Channel ordering are separate. Public snapshots are unlocked or locked(ExecutionOwner?), where nil means host use; release or late completion removes only its matching token. A definition declares owners, lease requirement, executionGroup, explicit preempts and a stop callback; intersecting multi-resource siblings retire together.

run reserves the actual writer before starting its task, binds owner and held IDs with a ResourceExecutionPermit and removes matching transient holdings after joined return. Effects validate the inherited permit; ended, revoked or handed-off uses reject. Caller cancellation remains cancellation unless a returned report carries an independent real execution or cleanup failure. Lease-bound effects also check the live lease and deadline. Direct use fails immediately on contention. A scheduled job using one resource with waitsForScheduledUse enabled can await temporary occupancy in its existing Channel slot. Up to 256 cancellable waiters per coordinator observe release and revalidate before claiming the resource. All affected siblings are reserved before awaiting stop/cancel/revoke/join, and a successful handoff stays reserved until the exact requester grants or retires it. The handoff itself waits for revocation, native stops and prior uses to finish, with no internal timeout. If a stop stalls, the resources remain occupied. After cleanup, acquisition rechecks cancellation and admission before granting a lease. Software cleanup never proves hardware stop, arrival or clearance.

| Boundary | Limit / policy |
| --- | --- |
| Resource definitions / owners each | 64 / 128 |
| Standalone lease request | One to eight resources |
| Resources per invocation | Up to eight through the FunctionContracts invocation limit |
| Live leases | 32 |
| Active uses / retained cleanup attempts | 256 / 32; unfinished cleanup retained |
| Cleanup subscribers | Eight observers per in-flight handoff, sharing its cleanup task |
| Lease duration | >0 through 60 seconds, explicit renewal |
| Resource waiting queue | None; conflicts and capacity fail explicitly |

The [Shell coordinator](ActionExecutionCoordinator.swift) connects resource revocation to cancellation of scheduled Actions. ResourceCoordinator invokes the supplied revoke callback and joins cleanup.

Production camera capture requires its persistent lease, acquired through CameraResourceBinding over the same Shell. NexArm's six motors share a writer group and run through the Shell's current-context resource run. Manual Settings control is an explicit host bypass.

Scoped resource closure joins selected uses, lease revocations and existing handoffs. Every selected stop runs even if a sibling fails. Session and endpoint close throw the collected native errors after these joins. The resource coordinator retains the first cleanup failure for lifecycle observation.

### Results and feedback

The Actions root, coordinator and scheduler share the default result delivery timeout in [Config.swift](Config.swift). The root passes an explicit caller override through to the ledger.

[`Results/`](Results/) owns the result ledger and [scheduled result delivery](Results/ScheduledResultDelivery.swift). The ledger reserves slots, records delivery outcomes and decides when retries are due. The worker sends starts and terminals and retries when the ledger makes a delivery eligible. A batch waiter reads the outcome under its endpoint, incarnation, session and opaque batch ID. Suspension joins the current attempt, and shutdown joins the attempt and the worker. These operations run on the ChannelScheduler actor, so reserving or completing a result stays ordered with queue updates. ExecutionResult is a [contract](../Contracts/ExecutionResult.swift).

[ExecutionResult.swift](../Contracts/ExecutionResult.swift) preserves status, effect certainty, completion, report and failure separately. Queued cancellation is `notStarted`, a failure or cancellation after starting may leave an unknown effect, and success is `contractCompleted`. The scheduler-owned [ActionResultLedger.swift](Results/ActionResultLedger.swift) reserves one of 512 terminal slots by default (configurable 1–1,024) before admitting a feedback-producing action; overflow rejects admission. The feedback policy is `none`, `failuresOnly` or `terminal`. For feedback-enabled Assistant model calls, the ledger records actual execution start before the terminal result. A queued cancellation records the terminal after discarding preparation. A single worker redelivers immutable evidence through the caller-bound feedback callback with backoff capped at one second until acceptance, scope closure, shutdown or a 60-second limit measured from result completion. A temporarily unconfirmed delivery past the limit ends as `expired`, keeps its result and invocation snapshot as evidence and counts toward `expiredResults`. finishBatchDelivery treats `expired` like `closed` and fails the batch with resultDeliveryFailed, and reports unconfirmed native cleanup after the batch’s deliveries settle. Diagnostic history keeps 256 outcomes and at most 32 MiB of invocation evidence. The batch ledger retains pending counts, the first failed delivery and cleanup status separately. It reserves up to 1,024 uncollected batches and rejects further openings or admissions at capacity. Empty Action batches register at start. Collection or explicit retirement makes a settled batch eligible for a 256-batch replay window. A lookup after eviction fails with `invalidSchedule`.

Direct Tools return a value or execution error to the waiting caller. Roles that need a Tool result in an active generation deliver it through their in-process feedback adapter. Scheduled calls acknowledge enqueue admission separately from start and terminal receipts. The direct dispatcher attaches the original execution owner before invoking the handler. Independent Tools require no scheduler scope or batch seal.

Execution envelopes carry the immutable ActionInvocationSnapshot captured by the producing adapter before effects, so archived references survive scheduling and retries. Agents owns schema projection; Storage owns large evidence archives.

### Passive execution observation

Diagnostics retains 256 records by default (configurable 1–4096) with counted oldest overwrite. ActionExecutionLedger retains all active executions and 100 terminal entries with an eviction count. Eight observers receive newest-one complete snapshots, including initial and final state, and the optional App callback also receives each update; no observer await can block execution. The canonical function path, bounded parameter previews (2048 UTF-8 bytes each, credentials masked) and completion evidence are retained; failure text is limited to 512 characters. Tools never appear in this ledger. Rejected admission has no execution record. Execution IDs are shared across scheduled scopes. Admission rechecks the ID after asynchronous preparation. An original admission ticket can acknowledge its own ID again in the same live scope. Another ticket with that ID is rejected while the scope, execution or result ledger, diagnostics, delivery worker or control history still references it.

The scheduler gives matching opening and closing jobs the same execution identity. Queued body calls capture ancestor identities at admission. Node classes own their scoped business values and use these identities to remove inner values and resolve outer values after a closing phase. The scheduler does not retain business State.

## Resource lifecycle completion

ActionExecutionCoordinator joins ResourceCoordinator.closeLifecycle during suspension and shutdown. This internal operation propagates native stop and cleanup failures. There is no separate nonthrowing ResourceCoordinator shutdown adapter; standalone resource tests observe the same throwing lifecycle operation. Execution lease scopes and lexical Action scopes remain distinct from shared app State, which has no caller scope.
