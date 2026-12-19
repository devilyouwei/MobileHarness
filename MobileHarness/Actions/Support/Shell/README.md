# Execution Shell

The Shell schedules Actions and records their results. Callers account for model usage when parsing calls. The [round](../Contracts/Round.swift) routes prompt commands to the owner’s System.prompt field and submits business Actions to the scheduler.

```mermaid
flowchart LR
    Caller -->|push| Round
    Round --> Scheduler
    Scheduler --> Ledger
    Ledger -->|ExecutionResult| Collector
    Collector -->|RoundResult| Caller
```

[Shared execution](../Execution/README.md) owns direct Node calls, admission and resource arbitration. The scheduler consumes the same preparation port and permits. A direct call has no Shell batch, Channel or ledger entry.

[ExecutionBatches](ExecutionBatches.swift) opens one scheduled Action batch per owner and round. End waits for reserved admissions, seals once and joins the scheduler's execution and result delivery. [Shared limits](../Execution/Config.swift) bound admission, retention and feedback.

### Scheduling

Register a container-issued OwnerCredential with optional [Agent and Gateway services](../Injection/README.md). A second binding for the same live lease must match each underlying service by reference. All live handles for one type share a selection. The same root lease requires the same bound prompt handle. RootChannel.start creates the round, with trusted adapters supplying input and batch correlation. RoundGate processes load and unload in admission order outside paired groups. It invokes the System handler with the authenticated lease, records the start and terminal through RoundResults and skips the business queues. A rejected candidate preserves the previous projection. The next model request sees committed changes. Missing owner authority fails the command without changing State. Missing business services fail scheduled execution with missingDependency before start. System set and unset follow ordinary root scheduling and commit shared values at execution. Scheduled Actions check required slots before acquiring resources. Other work continues.

[RoundResults](../Contracts/RoundResult.swift) reserves a slot for each execution ID before submission. The index rejects duplicate IDs and routes each terminal result to its original position. A rejected submission releases its slot and call ID. Settlement retains ordered evidence for replay and clears transient indexes. Only reserved executions can contribute start and finish events.

The installation owns one [ActionShell](../Contracts/ActionShell.swift). The container’s [OwnerRegistry](../Contracts/ManagedState.swift) keeps up to 64 private domains keyed by Swift type. The Shell verifies optional credentials by object identity and manages up to 64 execution leases independently. Closing a lease preserves the grant. Unregistering the owner invalidates its grant and Channels while preserving State until installation shutdown. The router may supply a manager-issued lease ID. Otherwise the Shell acquires one after validation. Reusing a lease preserves State observations. Shared Speech event streams belong to the Node and outlive individual Channels. Cancelling active rounds leaves these subscribers attached. Closing a Channel cancels its rounds and releases only the matching lease generation. Direct calls keep their own lifetimes. Each RootChannel tracks up to 128 active rounds and the last 128 retired IDs. A failed opening cancels only its batch. The role adapter retains up to 128 opening or active rounds. Each round serializes up to 128 pending admissions including the active one. Excess work fails explicitly. Sealing fences new calls and waits for earlier admission decisions. Repeated end calls share one settlement task. The scheduler retains its own bounds on work, controls and delivery. Round closure leaves the root lease with the owner.

Scheduled native handles receive their terminal outcome in PhaseExecution.retire, after phase cleanup. A pair returns the opening handle on close. [ActionResultLedger](Results/ActionResultLedger.swift) publishes starts and terminals to the round collector before delivery retries. Feedback-disabled native handles also contribute. Each logical opening reserves a slot before enqueue. Rejected admission releases it. The closing tag uses the prepared opening identity. [RoundResult](../Contracts/RoundResult.swift) reads slots in original order after scheduled work and feedback settle, independently of diagnostic history eviction. Only completed facts are available as partial evidence if joining fails. The collector belongs to the round and has no global registry. Waiting for admission never waits for the effect.

[`Scheduling/`](Scheduling/) holds the scheduler, its Channel Tree, the lexical scope types, phase execution and the passive observation records.

| File | Responsibility |
| --- | --- |
| [ChannelScheduler.swift](Scheduling/ChannelScheduler.swift) | Actor state, admission, close matching, finish and cancellation |
| [ChannelTree.swift](Scheduling/ChannelTree.swift) | `ChannelID`, per-Channel FIFOs, forwarding, forwarded sets and per-prefix reservations as a value type; lexical readiness is supplied at each drain |
| [SchedulingScope.swift](Scheduling/SchedulingScope.swift) | `ScheduledPhase`, `PairFrame` and the per-scope state |
| [PhaseExecution.swift](Scheduling/PhaseExecution.swift) | Running a phase, settlement, discard, instance controls and observer publication |
| [PhaseTerminal.swift](Scheduling/PhaseTerminal.swift) | One projection of a settled phase into the execution ledger, result ledger and diagnostics |
| [ActionDiagnostics.swift](Scheduling/ActionDiagnostics.swift), [ActionExecutionLedger.swift](Scheduling/ActionExecutionLedger.swift), [ActionControlRuntime.swift](Scheduling/ActionControlRuntime.swift) | Payload-free history, observable execution records and per-execution controls |

The scheduling rules apply to every registered Action. The scheduler compares Action identifiers when matching an end to its opening. It delegates argument validation and effects through the injected [ActionsExecutionPort](../Contracts/ActionsExecutionPort.swift). Adding a handler that uses the existing tag forms requires changes only to its capability and registration. For example, the [Wait handler](../../Tree/SystemActions.swift) implements its own delay.

A phase is the executable unit: an ordinary call, or the start or end of a paired call. The host registers fixed sources at assembly. Agents maps a validated interaction to an ExecutionOwner and acquires its root lease. Each new ExecutionOwner has a fresh opaque operation ID, even for the same endpoint and incarnation. The Shell admits calls with the matching lease generation. Interruption selects one operation and retains its settlement boundary. Full retirement targets an explicit set of handles. Producer shutdown joins all work belonging to the endpoint incarnation. The default pool permits 64 active owner leases. Queued and preparing calls share the root admission limit. Paired calls reserve closing capacity at opening. Business Channels are the dotted prefixes of the Node path and are shared by every root. Speech.Playback.speak travels its source root, Speech and Speech.Playback. Root calls such as `wait` stay on the root.

```mermaid
flowchart LR
    Assistant[Assistant generation] --> Round[ActionShell round]
    Round --> Root[Leased owner root]
    Root --> Speech --> Playback[Speech.Playback]
    Root --> Avatar
    Playback --> Function[Installed function]
    Avatar --> Function
    Workflows[Agent workflows] --> Direct[Direct Tool] --> Function
```

Scheduled presentation and direct Tools share the installed functions and resource checks. Only the Assistant generation route enters the Channel tree from Agents.

Admission appends every phase to its source root in emission order; a close is appended when the model emits it. Each Channel is a FIFO with at most one running local phase, drained by `ChannelTree.drain`:

| Head of an idle Channel | Ordering |
| --- | --- |
| Phase for a descendant | Forward it to the next Channel on its path at once and record it as forwarded until it finishes. Transit capacity is released on forwarding. At the source root, a pending body or close waits for lexical readiness before entering a shared branch. Later phases on that branch and root openings stay behind it. Other branches can advance. |
| Ordinary call | Run it. Nothing behind a running local phase leaves the Channel until it finishes; work already forwarded keeps running on descendants. |
| Start | Wait until the Channel's forwarded set is empty, holding the whole FIFO. A shared Channel includes every source, a root only its own. A later parent opening therefore waits for every earlier descendant phase, including closes still waiting for their bodies. |
| End | Run at the opening's destination once its frame is ready. |

The root checks lexical dependencies before forwarding so a peer opening cannot wait on a forwarded phase that depends on that opening. The destination checks readiness before execution. A body phase is ready when its enclosing frame's opening has succeeded. A close is ready when its opening has finished and its frame has no unfinished body unit. A phase that is not ready stays in place: later phases of its own source stay behind it at that Channel, and other sources pass it. Per-source order is preserved at every Channel. Completion clears the forwarded marks along the path, and every state change drains the tree again.

For `<express emotion="smile">Hello.</express>`, one expression spans the two independent text effects.

```mermaid
sequenceDiagram
    participant M as Source root
    participant E as Expression FIFO
    participant S as Speech.Playback via Speech
    participant C as Avatar FIFO
    M->>E: Release express.start
    E-->>M: Smile presented, Channel free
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

Each paired call owns a [PairFrame](Scheduling/SchedulingScope.swift) with its opening state, its reserved close and a count of unfinished body units. Ordinary calls in the body count as one unit each; a nested frame counts as one unit of its parent until its own close finishes, so closes run innermost first. The admission stack holds frames whose close the model has not emitted and matches closes last in, first out. A nested opening never depends on its open ancestor's close, which has not been emitted yet.

Both phases use the opening invocation and result slot. The close request has its own admission ticket. A failed or discarded opening discards every queued phase inside it, releases its close for cleanup and retains the original failure; a discarded opening disposes of its reserved close without running it. A missing close fails settlement. A failed end marks cleanup unconfirmed even under silent feedback. The scope joins its remaining phases and preserves the primary and cleanup errors together. During cancellation the Shell fences fresh admissions, removes and discards queued phases, cancels running ones and, once they have joined, releases the closes of every opened frame deepest first; frame readiness then runs them innermost first. Other sources keep their own order. A handler must make end safe after a partial start and restrict cleanup to its own instance.

| Boundary | Limit / policy |
| --- | --- |
| Tracked scheduling scopes | `maximumTrackedScopes` defaults to 64 until finish/cancel. The `actions.scheduler` snapshot reports this count under `inputs`. |
| Live Channel names | 16 distinct active business prefixes per Shell |
| Pending phases at a root | 1,024 queued or preparing phases per owner. A closing phase uses the reservation of its opening even at capacity. |
| Unfinished Actions per Channel name | 256 reservations per business prefix. Transit reservations release at forwarding. The destination reservation is retained through settlement, including the end of a pair. Accepted closing phases use their reserved credentials and group budget. |
| Cumulative Actions / paired groups | `ActionCallLimits.callsPerScope` (256) logical Action calls and 128 paired groups per scheduling scope. The Agents parser applies the same constant to one response. |
| Buffered boundary phases | 2,048 root calls and pair boundaries across scopes, including a reserved close per open pair. The `actions.scheduler` snapshot reports unfinished ones under `pendingBoundaryPhases`. Admission rejects overflow. |
| Paired Action nesting depth | Eight frames plus the root. The parser also bounds lexical depth. |
| In-flight admission tasks | 128, including tasks preparing invocations. The `preparing` snapshot field reports preparations in progress. |
| Finish | One terminal signal and one waiter; duplicate finish rejects |

On a full root or business prefix, Round.push waits up to five seconds for a capacity change. The 128 admission tasks bound the waiters. The scheduler exposes their count as capacityWaiters. Cancellation wakes a suspended admission. Each wake rechecks the root and available capacity before taking a reservation. A pair that would need its own future close to free the destination fails immediately. Closing tags bypass this wait. Expiry reports channelCapacityExceeded with the saturated name. Low-level enqueue without a Round still rejects overflow immediately. An explicit capacityPerChannel override sets a uniform ceiling for both Channel types.

Preparation reserves Channel capacity before the asynchronous prepare hop, validates matching envelope/context and registered endpoint scope, and rechecks scope and admission after actor hops. Actions resolves required resources from the prepared ticket and selects the supplied lease or the current matching owner lease. Rejection discards the credential; each accepted job retains the same report store. On cancellation, removing a queued job releases admission capacity immediately. The scope joins disposal of its credential, and a removed phase counts toward its scope and enclosing frame until disposal finishes. A running job retains its business Channel through cleanup. The Shell executes under ResourceCoordinator's permit; action budgets apply during execution, not queue residence, and Channel/wait has no hidden overall timeout. finish seals a root and joins accepted work; an unclosed paired Action fails with invalidSchedule and triggers cleanup. A handler failure keeps its terminal report and advances later eligible work. Explicit cancellation removes dormant work and joins running handlers before releasing closes or resources. Executed effects are not rolled back.

### Model-facing prompts

The guide allows exact model-visible Action paths before a Node is loaded and after it is unloaded. A model reference loads the owning Node for the next prompt even on argument errors. Only explicit System commands produce load receipts. The Shell retains the same admission and execution checks for every call.

The Shell owns XML output and scheduling examples, including serial count-then-expression steps, same-response open and capture on a single channel, escaped attributes, wait barriers, lexical restoration and invalid forms. Direct native-tool requests consume their own schema and the applicable protocol-neutral workflows. The text is bilingual Markdown compiled into the Actions index by `ActionAppIndexPlugin` and exposed by [ActionShellPrompt.swift](../ActionShellPrompt.swift) with exact-language selection and English fallback. It is independent of the tree, and the caller places it directly before the tree.

| Source | Interface | Content |
| --- | --- | --- |
| [ShellPrompt.en.md](ShellPrompt.en.md), [ShellPrompt.zh-Hans.md](ShellPrompt.zh-Hans.md) | `ActionShellPrompt(language:)` | Ordinary and paired call forms, load and unload outside pairs, Channel FIFO and forwarding, the opening and close waits, the `wait` forms, timing examples, failures and limits. It states that the tree below follows these rules. |

`{{name}}` placeholders in the Shell text render from `ExecutionLimits`, so the stated pair, depth, Channel and live-Channel limits match enforcement. A missing text or an unresolved placeholder throws `ActionPromptError`. The examples follow the scheduler rules above and the timing cases asserted in ChannelSchedulerTests. The Agents prompt tests parse every XML example with the real parser.

### Instance control

The scheduler creates the per-execution [ActionControlRuntime](Scheduling/ActionControlRuntime.swift) for definitions that declare controls. If the Action supports pause or resume, the scheduled handler registers its controller before start feedback advertises the capabilities. Single-instance cancellation is performed by the scheduler and the existing execution cleanup still produces the terminal result. Runtime state changes and control receipts are delivered independently of execution results. A newer control can replace an in-flight transition, and a scheduled execution joins controls during cleanup before posting its terminal result. Each runtime has one active transition, one pending control, and up to 16 outstanding receipts. A bounded delivery worker can merge intermediate state under pressure and redelivers immutable feedback until acceptance, closure or expiry. The original Channel position, resource permits and deadline still apply during pause.

### Results and feedback

The Actions root, coordinator and scheduler share the default result delivery timeout in [Config.swift](../Execution/Config.swift). The root passes an explicit caller override through to the ledger.

[`Results/`](Results/) owns the result ledger and [scheduled result delivery](Results/ScheduledResultDelivery.swift). The ledger reserves slots, records delivery outcomes and decides when retries are due. The worker sends starts and terminals in admission order. When nothing is due it sleeps until the ledger's next retry time, and new evidence wakes it at once; it exits when nothing is pending and restarts on the next start or terminal. A batch waiter reads the outcome under its exact execution handle and opaque batch ID and suspends until a ledger change can settle the batch, without polling. Suspension joins the current attempt, and shutdown joins the attempt and the worker. These operations run on the ChannelScheduler actor, so reserving or completing a result stays ordered with queue updates. ExecutionResult is a [contract](../Contracts/ExecutionResult.swift).

[ExecutionResult.swift](../Contracts/ExecutionResult.swift) preserves status, effect certainty, completion, report and failure separately. Queued cancellation is `notStarted`, a failure or cancellation after starting may leave an unknown effect, and success is `contractCompleted`. The scheduler-owned [ActionResultLedger.swift](Results/ActionResultLedger.swift) reserves one of 1,024 terminal slots by default (configurable 1–1,024) before admitting a feedback-producing action; overflow rejects admission. With `none`, completion settles the batch entry locally. With `terminal`, delivery settles the reservation. Round collection and reliable delivery share one terminal result. A worker returning after operation retirement cannot settle the retired reservation twice. For feedback-enabled Assistant model calls, the ledger records actual execution start before the terminal result. A queued cancellation records the terminal after discarding preparation. A single worker redelivers immutable evidence through the caller-bound feedback callback with backoff capped at one second until acceptance, scope closure, shutdown or a 60-second limit measured from result completion. A temporarily unconfirmed delivery past the limit ends as `expired`, keeps its result and invocation snapshot as evidence and counts toward `expiredResults`. finishBatchDelivery treats `expired` like `closed` and fails the batch with resultDeliveryFailed, and reports unconfirmed native cleanup after the batch’s deliveries settle. Diagnostic history keeps 256 outcomes and at most 32 MiB of invocation evidence. The batch ledger retains pending counts, the first failed delivery and cleanup status separately. It reserves up to 1,024 uncollected batches and rejects further openings or admissions at capacity. Empty Action batches register at start. Collection or explicit retirement makes a settled batch eligible for a 256-batch replay window. A lookup after eviction fails with `invalidSchedule`.

Direct Tools return a value or execution error to the waiting caller. Roles that need a Tool result in an active generation deliver it through their in-process feedback adapter. Scheduled calls acknowledge enqueue admission separately from start and terminal receipts. The direct dispatcher attaches the original execution owner before invoking the handler. Independent Tools require no scheduler scope or batch seal.

Execution envelopes carry the immutable ActionInvocationSnapshot captured by the producing adapter before effects, so archived references survive scheduling and retries. Agents owns schema projection; Storage owns large evidence archives.

### Passive execution observation

Diagnostics, the execution ledger and the result ledger serve different consumers: payload-free history, observable execution state and the feedback outbox. One [PhaseTerminal](Scheduling/PhaseTerminal.swift) projection feeds all three when a phase settles. Diagnostics retains 256 records by default (configurable 1–4096) with counted oldest overwrite. ActionExecutionLedger retains all active executions and 100 terminal entries with an eviction count. Eight observers receive newest-one complete snapshots, including initial and final state, and the optional App callback also receives each update; no observer await can block execution. The canonical function path, bounded parameter previews (2048 UTF-8 bytes each, credentials masked) and completion evidence are retained; failure text is limited to 512 characters. Tools never appear in this ledger. Rejected admission has no execution record. Execution IDs are shared across scheduled scopes. Admission rechecks the ID after asynchronous preparation. An original admission ticket can acknowledge its own ID again in the same live scope. Another ticket with that ID is rejected while the scope, execution or result ledger, diagnostics, delivery worker or control history still references it.

The scheduler gives matching opening and closing jobs the same execution identity. Queued body calls capture ancestor identities at admission. Node classes own their scoped business values and use these identities to remove inner values and resolve outer values after a closing phase. The scheduler does not retain business State.
