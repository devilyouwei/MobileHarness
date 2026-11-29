# Agent Signal channel registration

Each bundled role declares its directed execution requests and result ingress alongside peer communication in Agent.json. Agents validates required declarations before activation and registers each endpoint incarnation. Gateway owns bounded, in-memory channel definitions and membership. Identical declarations share a definition while each participant has its own directions and handlers. App can use the same registration facility for system endpoints. The Agents runtime registers its own sender for task termination and activity notifications. Every addressed send carries an authenticated source endpoint.

Agents binds the Actions service using the execution host supplied by composition. The Tool terminal uses `tool.call.result.v1`. The Action terminal uses `action.call.result.v1`. A request travels from the caller to the service once. An execution terminal travels from the service directly to the original caller incarnation once per delivery attempt. Each handler consumes its own direction locally. Transport acknowledgments carry no duplicate business result. The result ingress can settle a pending Tool while its request is still awaiting acknowledgment. The caller can submit independent Tools concurrently or await a dependency before submission. Actions owns Action scheduling and physical resource arbitration.

Migrate the bundled role schema, Agents configuration projection, role binding and execution transport, Gateway membership checks and App startup. Remove the shared results endpoint and the bundled feedback field. Role code owns the projection of execution facts into local model input. Retain typed requests, task-scoped events, finite capacities, stale endpoint rejection, cancellation and cleanup.

Verify missing declarations at load, multiple users of one channel, forbidden senders, same-owner concurrent Tool results, ordered Tool workflows, Action settlement, shutdown and endpoint replacement. Update the Agents, Gateway and App technical descriptions, run the repository checks and iOS build, and report each validation category separately.

Validate bundled peer and publication dependencies at resource load. A round branch seal racing with explicit cancellation should propagate cancellation to its workflow, consistent with the whole-round seal.

## Implementation and acceptance

| Owner | Change | Observable acceptance |
| --- | --- | --- |
| Agents resources and AgentConfigurations | Project the six version-15 role resources into version-11 communication declarations. Validate required protocol, direction and unique execution lane names. | Removing a required Assistant protocol reports its role and protocol during load. A Writer request and terminal mapped to one name fail validation. |
| Gateway SignalTransport and SignalRequest | Retain bounded channel definitions in memory. Bind sender, handler and contract to the endpoint token and declared channel. | Writer and Assistant share a definition. Memory cannot send. A retired token fails and the surviving participant continues. A compatible re-registration preserves the handler. |
| Agents AgentContainer, AgentGatewayAssembly and InputGateway | Bind the injected Actions execution host when Agents starts, bind each role's actual endpoint and register the runtime sender. | No execution endpoint exists after App configuration alone. Agents startup creates it. Failed startup unwinds in reverse lifecycle order. |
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

Preserve 64 tracked scopes, 16 business Channel names, 32 unfinished calls per Channel and 128 concurrent preparations at their default settings. A scope admits 120 jobs, 32 paired groups and eight nesting levels. The Shell caps pending directives at 256 and reserves the closing slot when accepting an open. Each timed wait accepts 1–60,000 ms with a cumulative 120,000 ms per scope. Overflow rejects the new request. Matching retries use the same admission ticket and scope lifetime.

| Boundary | Acceptance |
| --- | --- |
| Ordered producer | The next token can receive a real admission receipt while the previous timer holds dispatch. A subsequent model round starts only after the current round has terminated. |
| Cancellation | Remove selected buffered and business-queued jobs. Record cancelled/notStarted and join credential disposal. Running jobs retain their lane until cleanup. Keep matching incarnation, session and scope fences through cancellation and preparation. |
| Resource safety | Resolve the prepared ticket's resource requirements once, validate its owner's lease and acquire the execution permit at dispatch. A held main does not claim a device. |
| One-way results | Direct Tools progress during a held main. The second Tool may return while the first remains active. Both use the calling incarnation's Tool result channel. Action execution terminals use their separate channel. |
| Lifecycle | Normal finish joins the queue tail, timers, effects and required result deliveries. Unbalanced input fails and triggers cleanup. Interruptions use the out-of-band management port. Joined cancellation and cleanup failure remain visible to the role. |

Use [scheduler tests](../../../Tests/Actions/Execution/ChannelSchedulerTests.swift) for queue and timer ordering, [Gateway tests](../../../Tests/Gateway/Output/GatewayContainerTests.swift) for admission and result routing, and [generation-round tests](../../../Tests/Agents/Core/GenerationRoundTests.swift) for round transitions and interruption.

### Timed opening wait

Extend the [original wait syntax](Action-Multi-Channel-Wait.md) with an optional opening delay. Accept `<wait time="3">B</wait>` as one scoped Action call. On its source main FIFO the opening joins earlier released work, then delays for three seconds before releasing B. The matching close joins B. This is equivalent to placing a bare timer immediately inside an ordinary opening. FunctionTokenParser and AgentGenerator preserve the attribute on the opening. ChannelScheduler admits the opening and its pause atomically, including the reserved closing slot, duration budget and retry identity. Invalid opening syntax or a rejected structural boundary must not release the body without its barrier. Keep the existing self-closing timer semantics and result routes. Cover byte-split parsing, nested matching, timer origin, cancellation, capacity and duration rejection. Update the generation and Shell READMEs and the bundled English and Chinese protocol and Skill instructions.

Keep the bundled wait teaching in BasicInteraction in English and Simplified Chinese. Show the same three-second delay measured from two different events, the closing barrier before a following action, nested pairing and the effect of a busy business Channel on actual start time. Shared OutputProtocol owns the tag grammar. Parse the localized examples from the packaged Skill against the Assistant catalog and compare their Action ordering with the controlled-clock scheduler cases.

### Independent expression and caption Actions

Bind both expression Actions to the shared Expression FIFO. Bind Assistant caption turn setup and printing to the shared Caption FIFO and retain the Speech FIFO for playback. Verify the derived catalog, text mapping, per-track ordering and independent execution. Update the model instructions, architecture, Shell diagram and Agent/Skill documentation. Only Action calls enter source main queues or business FIFOs. Treat a channel on a Tool Skill binding as absent, including during cross-Skill deduplication. Preserve the Speech and Caption lanes used by existing Action catalog clients. A Tool-only catalog contributes no business Channels. Document direct concurrent admission and distinguish Gateway transport and caller-owned ordering from Actions scheduling.
