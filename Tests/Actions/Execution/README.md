# Execution tests

## Actions execution chain coverage

ActionsContainerTests exercises pure preparation, credentials, both call protocols, resource permits, budgets, output validation, bounded retention and joined cleanup. ActionsContainerTests also covers the execution Shell lifecycle (pause/resume joining resource and action cleanup, repeated-stop failure retention, preparation capacity); GatewayContainerTests binds the actual ActionsContainer Shell to Gateway with neutral endpoint/scope and root lifecycle fixtures. ContainerExecutionFixtures supplies legacy scenario constructors in tests only; production has no registry-based Gateway API. Synthetic business/native substitutes do not establish real-device or real-model acceptance.

ContainerContextTests also verifies that an explicitly encoded owner snapshot remains a JSON object through collection and that read failures propagate, rather than encoding Data as a base64 string.

ActionLifecycleTests covers failed delivery after diagnostic eviction, replay and expiry, empty execution batches, independent cancellation and collection for identical batch IDs in different sessions and endpoint incarnations, failed paired ends under all three feedback policies, multiple native stop errors in one scoped close, and sequential and concurrent execution-ID conflicts across scopes.

ActionLifecycleTests exercises standalone lease acquisition at the eight-resource limit and verifies that a nine-resource request fails with a capacity error.

## Files

- [ActionCompositionTests.swift](ActionCompositionTests.swift)
- [ChannelSchedulerTests.swift](ChannelSchedulerTests.swift) covers source main FIFOs, business FIFO order at release, timed and paired waits with a clock injected into the Wait handler, direct Wait execution without a scheduler, ordinary call capacity, consecutive and trailing timers, scoped cancellation cleanup and independent Agent progress. A held expression allows reply-turn setup and printing to finish on Caption in source order.
- [ActionLifecycleTests.swift](ActionLifecycleTests.swift)
- [ActionObservationTests.swift](ActionObservationTests.swift)
- [ActionsContainerTests.swift](ActionsContainerTests.swift)
- [BehaviorAssemblyTests.swift](BehaviorAssemblyTests.swift)
