# Execution tests

ChannelSchedulerTests exercises 60 paired waits behind stalled speech, round admission timeout, wakeup and cancellation, and global close reservations. AgentExecutionBoundaryTests checks that a rejected schedule fences later calls and completes cleanup without a second seal.

## Actions execution chain coverage

BehaviorAssemblyTests verifies shared microphone consent across sessions, native calls, replacement channels and an independent speaking gate. It checks that rebinding does not start capture and that temporary holds publish changes without renewing consent. Camera and Speech endpoint fixtures reject expired invocations before effects. Camera also checks an open child whose parent has expired. It disables Workspace when no editor and renderer pair is available, includes the self-contained Delegation Node and installs explicit App fixtures through the production catalog validator and checks direct Tool receipt policy for whole Apps, child Nodes, individual member exceptions and the default for root and unregistered domains. Each installed path must have exactly one scheduled Action route and one direct Tool route, with the same App receipt policy.

Shared-only Shell fixtures use an execution owner without a credential. ActionsContainerTests verifies that a retained Shell, Channel and settled round release the installed directory on stop. It checks that round and input IDs remain distinct, results replay after shutdown, and direct dispatch rejects a conflicting execution handle or source before effects.

ActionsContainerTests exercises inert preparation, method-owned argument validation before effects, credentials, both call protocols, resource permits, budgets, output validation, bounded retention and joined cleanup. ActionsContainerTests also covers the execution Shell lifecycle (pause/resume joining resource and action cleanup, repeated-stop failure retention, preparation capacity); GatewayContainerTests binds the actual ActionsContainer Shell to Gateway with neutral endpoint/scope and root lifecycle fixtures. ContainerExecutionFixtures supplies legacy scenario constructors in tests only; production has no registry-based Gateway API. Synthetic business/native substitutes do not establish real-device or real-model acceptance.

ActionsContainerTests checks that stopping releases worker and native callback captures even when cleanup fails. Cancelling rounds preserves State observations. Closing the Channel ends its observations. Shared Speech Node events remain live until the installation stops.

Suspension regressions cover Shell-only and native-only failures, their ordering in a combined failure, and closed admission after failed suspension.

ContainerContextTests also verifies that an explicitly encoded owner snapshot remains a JSON object through collection and that read failures propagate, rather than encoding Data as a base64 string.

ActionLifecycleTests checks cleanup failures with both local settlement and reliable terminal feedback. It covers failed delivery after diagnostic eviction, replay and expiry, empty execution batches, independent cancellation and collection for identical batch IDs on separate operations of the same incarnation and a replacement producer, failed paired ends under all three feedback policies, multiple native stop errors in one scoped close, and sequential and concurrent execution-ID conflicts across scopes.

AgentExecutionBoundaryTests verifies that a direct producer can finish its stop cleanup before its grant is revoked. The suite also checks observation-only rejection, input termination, overlapping owner retirement and lease release failures, and delivery and retry of the same scheduled completion. A gated direct call can outlive a correlated Shell round without contributing a ledger entry. The production router test interrupts a submitted wait and finishes a new round on the same session. The timer and paired wait cases interrupt a sealed batch through the endpoint, observe cancellation, join cleanup twice and check that the original waiter still sees cancellation. ActionLifecycleTests checks that Action terminals retain the originating request identity.

ActionLifecycleTests exercises standalone lease acquisition at the eight-resource limit and verifies that a nine-resource request fails with a capacity error.

## Files

[AgentExecutionBoundaryTests.swift](AgentExecutionBoundaryTests.swift) covers direct returns, owner Channel registration, round barriers, bounded retries, timers, owner retirement and protected Tool calls.

- [ActionCompositionTests.swift](ActionCompositionTests.swift)
- [ChannelSchedulerTests.swift](ChannelSchedulerTests.swift) covers source main FIFOs, business FIFO order at release, timed and paired waits with a clock injected into the Wait handler, direct Wait execution without a scheduler, ordinary call capacity, consecutive and trailing timers, scoped cancellation cleanup and independent Agent progress. A held expression allows reply-turn setup and printing to finish on Caption in source order.
- [ActionLifecycleTests.swift](ActionLifecycleTests.swift)
- [ActionObservationTests.swift](ActionObservationTests.swift)
- [ActionsContainerTests.swift](ActionsContainerTests.swift)
- [BehaviorAssemblyTests.swift](BehaviorAssemblyTests.swift) assembles ExpressionActionApp and GazeControl over a typed endpoint and verifies both expression routes and their direct Tool policies.

The same-name nesting fixture uses an instance Node with separate start/end methods and a private bounded value map. It checks generated callback binding, matching closing identities, restoration of the outer value and empty storage after all scopes close.

Resource lifecycle tests call the throwing closeLifecycle operation through the testable runtime module. Endpoint, operation and full-lifecycle closes preserve native stop failures. The routing fixtures exercise bounded reuse, late feedback rejection and sibling isolation after retirement.
