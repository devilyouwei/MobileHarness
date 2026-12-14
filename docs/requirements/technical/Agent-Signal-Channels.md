# Agent Signal channel registration

Each bundled role declares its directed execution requests and result ingress alongside peer communication in Agent.json. Agents validates required declarations before activation and registers each endpoint incarnation. Gateway owns bounded, in-memory channel definitions and membership. Identical declarations share a definition while each participant has its own directions and handlers. App can use the same registration facility for system endpoints. The Agents runtime registers its own sender for task termination and activity notifications. Every addressed send carries an authenticated source endpoint.

Agents binds the Actions service using the execution host supplied by composition. The Tool terminal uses `tool.call.result.v1`. The Action terminal uses `action.call.result.v1`. A request travels from the caller to the service once. An execution terminal travels from the service directly to the original caller incarnation once per delivery attempt. Each handler consumes its own direction locally. Transport acknowledgments carry no duplicate business result. The result ingress can settle a pending Tool while its request is still awaiting acknowledgment. The caller can submit independent Tools concurrently or await a dependency before submission. Actions owns Action scheduling and physical resource arbitration.

Migrate the bundled role schema, Agents configuration projection, role binding and execution transport, Gateway membership checks and App startup. Remove the shared results endpoint and the bundled feedback field. Role code owns the projection of execution facts into local model input. Retain typed requests, task-scoped events, finite capacities, stale endpoint rejection, cancellation and cleanup.

Verify missing declarations at load, multiple users of one channel, forbidden senders, same-owner concurrent Tool results, ordered Tool workflows, Action settlement, shutdown and endpoint replacement. Update the Agents, Gateway and App technical descriptions, run the repository checks and iOS build, and report each validation category separately.

Validate bundled peer and publication dependencies at resource load. Propagate cancellation to the owning workflow when an Action settlement races with explicit cancellation.

## Implementation and acceptance

| Owner | Change | Observable acceptance |
| --- | --- | --- |
| Agents resources and AgentConfigurations | Project the six version-15 role resources into version-11 communication declarations. Validate required protocol, direction and unique execution lane names. | Removing a required Assistant protocol reports its role and protocol during load. A Writer request and terminal mapped to one name fail validation. |
| Gateway SignalTransport and SignalRequest | Retain bounded channel definitions in memory. Bind sender, handler and contract to the endpoint token and declared channel. | Writer and Assistant share a definition. Memory cannot send. A retired token fails and the surviving participant continues. A compatible re-registration preserves the handler. |
| Agents AgentContainer, AgentRuntimeAssembly and AgentPeerTransport | Bind the injected Actions execution host when Agents starts, bind each role's actual endpoint and register the runtime sender. | No execution endpoint exists after App configuration alone. Agents startup creates it. Failed startup unwinds in reverse lifecycle order. |
| Agents ActionExecutionTransport and Actions FunctionContracts | Deliver Tool completions and Action terminals on separate named channels. Validate the lane, originating owner, session and execution identity before local consumption. | A request still in flight receives its result. An Action payload on a Tool result route fails. Remapped Tool channel names work without changes to Actions. |
| Agents workflows and Actions Shell | The role selects independent Tool submissions or awaits dependencies. The Shell owns Action scheduling. | Keep Tool A active until B has completed for the caller. Verify each value for one or two caller endpoints. Run the ordered presentation Tool workflow and the Action FIFO/control tests. |

[Verification results](../../validation/Agent-Signal-Channels.md) cover the focused scenarios, broader checks and device acceptance limits.

## Actions Shell main and business channels

The application owns one Shell. Give each source Agent incarnation an ordered main FIFO. Its scheduling scopes retain separate admission fences, cancellation and settlement. The Agent starts its next round only after the preceding round completes, fails or is cancelled. Multiple Agents can submit independently. Agents sends parsed actions in order and awaits only admission. Gateway carries one-way requests and independently addressed terminals. Direct Tools remain concurrent.

At admission, reserve bounded capacity and place each Action or directive in its main FIFO. On release, move an ordinary Action to the tail of its globally shared business Channel. A call held behind a wait has no position in the business FIFO. Start the head when that Channel becomes idle and hold the running position through cleanup. Business Channels on different resources may overlap.

A paired opening at the head waits for all previously released work on that main, then pushes its scope frame. A closing waits for the frame's work and pops it before releasing the continuation. Match nested frames last in, first out. A timed marker starts its timer when it reaches the head and blocks only that main until expiry. It overlaps any previously released work. Later tokens can continue to enter the bounded main FIFO. Round end joins trailing timers and effects. Cancellation removes the selected scope's buffered and released work, joins timers and running cleanup, and fences late admissions and timer wakes.

Implement the algorithm in Actions/Support/Shell/Scheduling/ChannelScheduler.swift. Keep agent transport, result routing and the direct Tool dispatcher intact. Align the architecture, Shell and contract READMEs and both shared output protocols with release-time FIFO. Update scheduler tests and record verification in docs/validation/Agent-Signal-Channels.md.

With a five-second A and B on an idle independent business Channel, verify B starts at second eight for `<wait>A</wait><wait time="3"/>B`, second three for `A<wait time="3"/>B`, and second eight for `A<wait><wait time="3"/>B</wait>`. Also verify streaming nested groups, shared-source buffering, peer release before a held call, consecutive and trailing timers, queue limits, cancellation cleanup and concurrent Tool results.

### Admission, interruption and verification

Preserve 64 tracked scopes, 16 business Channel names, 32 unfinished calls per Channel and 128 concurrent preparations at their default settings. A scope admits 120 jobs, 32 paired groups and eight nesting levels. The Shell caps buffered main jobs and group boundaries at 256 and reserves the closing slot when accepting an open. Each timed wait accepts 1–60,000 ms in the Wait handler. Overflow rejects the new request. Matching retries use the same admission ticket and scope lifetime.

| Boundary | Acceptance |
| --- | --- |
| Ordered producer | The next token can receive a real admission receipt while the previous timer holds dispatch. A subsequent model round starts only after the current round has terminated. |
| Cancellation | Remove selected buffered and business-queued jobs. Record cancelled/notStarted and join credential disposal. Running jobs retain their lane until cleanup. Keep matching incarnation, session and scope fences through cancellation and preparation. |
| Resource safety | Resolve the prepared ticket's resource requirements once, validate its owner's lease and acquire the execution permit at dispatch. A held main does not claim a device. |
| One-way results | Direct Tools progress during a held main. The second Tool may return while the first remains active. Both use the calling incarnation's Tool result channel. Action execution terminals use their separate channel. |
| Lifecycle | Normal finish joins the queue tail, timers, effects and required result deliveries. Unbalanced input fails and triggers cleanup. Interruptions use the out-of-band management port. Joined cancellation and cleanup failure remain visible to the role. |

Use [scheduler tests](../../../Tests/Actions/Execution/ChannelSchedulerTests.swift) for queue and timer ordering, [Gateway tests](../../../Tests/Gateway/Output/GatewayContainerTests.swift) for admission and result routing, and [generation-round tests](../../../Tests/Agents/Core/GenerationRoundTests.swift) for round transitions and interruption.

### Timed opening wait

Extend the [original wait syntax](Action-Multi-Channel-Wait.md) with an optional opening delay. Accept `<wait time="3">B</wait>` as one scoped Action call. On its source main FIFO the opening joins earlier released work, then delays for three seconds before releasing B. The matching close joins B. This is equivalent to placing a bare timer immediately inside an ordinary opening. FunctionTokenParser and AgentGenerator preserve the attribute on the opening. ChannelScheduler admits the prepared opening and reserves its closing slot under the same retry identity. Invalid opening syntax or a rejected structural boundary must not release the body without its barrier. Keep the existing self-closing timer semantics and result routes. Cover byte-split parsing, nested matching, timer origin, cancellation, capacity and duration rejection. Update the generation and Shell READMEs and the bundled English and Chinese protocol and Skill instructions.

Keep the bundled wait teaching in BasicInteraction in English and Simplified Chinese. Show the same three-second delay measured from two different events, the closing barrier before a following action, nested pairing and the effect of a busy business Channel on actual start time. Shared OutputProtocol owns the tag grammar. Parse the localized examples from the packaged Skill against the Assistant catalog and compare their Action ordering with the controlled-clock scheduler cases.

### Independent expression and caption Actions

Bind both expression Actions to the shared Expression FIFO. Bind Assistant caption turn setup and printing to the shared Caption FIFO and retain the Speech FIFO for playback. Verify the derived catalog, text mapping, per-track ordering and independent execution. Update the model instructions, architecture, Shell diagram and Agent/Skill documentation. Only Action calls enter source main queues or business FIFOs. Treat a channel on a Tool Skill binding as absent, including during cross-Skill deduplication. Preserve the Speech and Caption lanes used by existing Action catalog clients. A Tool-only catalog contributes no business Channels. Document direct concurrent admission and distinguish Gateway transport and caller-owned ordering from Actions scheduling.

### Scoped Action execution

Declare single and paired forms on the owning Action. A Skill binding without a business channel uses its source main. Agents validates the grant and streams lexical boundaries. Actions owns admission, release ordering, instance lifetime, cancellation and terminal delivery. Keep one logical terminal per pair and one per child. Direct Tools continue to execute independently.

In ChannelScheduler, retain the dependencies of each admitted boundary. A main opening joins earlier work from this source, a business opening queues behind prior releases to that lane, and both gate their own children until start succeeds. A close enters its lane only after its descendants finish. Outside siblings on the same lane follow end. Independent business lanes can proceed. Keep nested state by instance, release the worker after start, and unwind children before parents on interruption. A failed start skips its descendants. Retain bounded admission and retry fences. Wait owns its duration and expression owns its overlay and restoration. Verify the normal production Skill and Gateway flow, same-lane nesting, cross-source FIFO, timer origins and missing-close cleanup against the Shell, generation, Skill and expression technical documentation.

### Shell Scheduler capability location

Place the Wait Action in the Actions target under `Shell/Scheduler/` and publish it as `Shell.Scheduler.wait` with the title `Wait`. Follow the other capability domains with a ShellActions namespace, a ShellModule catalog and a SchedulerActions handler. CapabilityModules registers the catalog, and BasicInteraction grants it with the XML alias `wait` on the source main. Move its translation to `Localization/Shell/Scheduler.zh-Hans.json`. Normalize the previous Wait address when reading older Skill grants. Agent call resolution must address the registered function. Verify the catalog, Chinese signature, legacy Skill decoding and paired/timed execution through Gateway. Document capability ownership in the Actions README and binding behavior in the Agent capability README.

### Model guidance for paired Actions

Teach the self-closing default once in both shared OutputProtocol resources. CapabilityContextBuilder groups only visible aliases that accept or require pairs, with localized headings from ActionCatalog. Omit empty groups and per-Action form markers. Explain opening and closing dependencies, lane release, nesting and source isolation in the shared protocol. Keep Wait durations and expression examples in BasicInteraction. Verify the effective catalog for single-only, paired-only and mixed grants, both languages, the existing static prompt budgets and the packaged resources. The Capability README owns catalog presentation.

Teach the model to choose a pair when an effect must last through a bounded body. In both BasicInteraction locales, distinguish a single performance, a scoped overlay, and a persistent base change. Show one expression around several utterances and adjacent expression pairs for a sequence. Keep wait examples for explicit cross-channel ordering or delays. Verify the examples through the production streaming parser and speech/caption mapper in PromptTemplateTests and document the distinction in SkillAuthoring.

### Wait as a regular finite Action

The Scheduler capability validates its own optional opening duration and required single-call duration. Its handler sleeps for 0.001–60 seconds from execution and returns immediately on end. ChannelScheduler supplies phase and ownership, orders dependencies, and joins cancellation. All logical calls count toward the ordinary 120-call scope limit. The 256-slot buffer covers source-main jobs and group boundaries, including reserved closes. Duration does not consume extra slots or a cumulative time budget. Remove timer metadata, clock injection and scheduling directives from the shared contracts, admission and Agent transport. Keep legacy configuration decoding at the import boundary. Verify the two timer origins, direct execution, invalid arguments, reserved closes and cancellation through ordinary calls. Align the Shell, capability, macro and Skill documentation.

### Shell settlement, cleanup and execution identity

Keep per-round settlement evidence in the Actions result ledger independently of its diagnostic history. Reserve bounded space before admission. Retain uncollected outcomes and a bounded replay window for collected rounds. An expired lookup fails explicitly. Closing a paired Action must propagate unconfirmed cleanup through scope and round settlement regardless of feedback mode. Continue joining admitted work and preserve the primary error alongside cleanup failure.

Scoped resource closure in ResourceCoordinator joins all selected work, returns native cleanup failures through the execution management port, and retains failure evidence for lifecycle diagnostics. Agents consumes the outcome during session and endpoint retirement. Across source scopes, the Shell rejects conflicting execution IDs while they remain live or retained for result delivery, observation or control. Exact retries with their original admission ticket remain idempotent. Cover eviction before and after first settlement, silent-feedback end failure, endpoint/session stop failure and duplicate IDs. Update the Shell, contracts, Agents support and execution-test READMEs.

### Shell result delivery and resource ownership

Move the scheduled start/terminal delivery worker, retry wakeups, round delivery wait, snapshot and worker lifecycle into the existing Shell Results directory alongside ActionResultLedger. Keep these operations isolated to ChannelScheduler so an admission can reserve its result slot and enqueue its phase in one actor turn. The Scheduling directory owns source and business queue ordering, group matching, cancellation and phase completion. Preserve the delivery API and the existing capacity, timing, error and shutdown contracts. Move the resource-acquisition overload connecting lease revocation to scheduled cancellation to the coordinator file, preserving its public signature. ResourceCoordinator owns leases, occupancy and native cleanup through its revoke callback. Update the Shell ownership map and Xcode source navigation. Verify result ordering, cancellation, replay, native cleanup and resource preemption using the existing tests.

### Scheduler naming and bounded history cleanup

Use scope terminology for ChannelScheduler's tracked state, scope key, cancellation selection, initializer limit and per-scope action-limit error. Preserve the existing input, task and round scheduling protocol, the published scheduler snapshot field names and admission behavior. Keep Channel as the name of an execution track and colocate its private queue and running slot with Job and Running. Remove the unread result-history eviction counter while preserving the count and byte limits and the separate round settlement records. Document how resource handoff joins actual revocation, stops and prior uses. Update the Shell and contract READMEs, project source references and Swift call sites. Validate against the existing scheduler, lifecycle, lease and result-eviction tests.

### Caller-owned execution scopes

Agents projects generation, task and input lifetimes onto opaque execution groups. An explicitly opened batch seals only scheduled Actions and joins result delivery under its authenticated execution owner. Agents joins direct Tools by generation outside Shell. Implicit groups support ordinary finish and cancellation. Keep the source main independent of both group identity and business lanes. Bind lifecycle operations to the original endpoint incarnation and session, including task termination and delayed delivery. Index Agents’ open rounds, Action settlement handles and failure evidence by that same owner and the private round ID. Separate the Writer edit grant, reply presentation identity and host-only operations from generic scheduling. Keep business history filters in History. Update the contract, Shell and Agents support READMEs and verify replay, cancellation, owner isolation, feedback, direct Tool concurrency and presentation.

### Scheduled call envelope fields

Use the execution context as the single source of the producer, session, input and sequence in the scheduled call contract. Expose producer, session and input as projections for scheduling and feedback. Read the scheduled owner from the function invocation. Update the Agents adapter, scheduler admission, contract README and direct test callers together. Preserve endpoint authentication, lease checks, result correlation and archived invocation evidence. Verify owner isolation, batch settlement, Gateway delivery and sequence-sensitive consumers.

### Source main channel aliases

Accept a missing channel, null, an empty string and the exact string "*" as equivalent source-main selections on Action input. Canonicalize before composing Skill bindings, authorizing calls or admitting work. Keep the empty internal channel, existing business names including "main", direct Tool execution and Signal routing. Document the input syntax in the Actions interface and Skill authoring guide. Test all aliases, named lanes, invalid names, permission matching and direct admission.
