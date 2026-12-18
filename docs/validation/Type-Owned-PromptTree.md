# Type-owned prompt selection verification

On 2026-12-18 the working tree based on 770f50c6 exercised the [registered type ownership contract](../requirements/technical/Actions-Prompt-Selection-Ownership.md#type-ownership-and-migration-plan) with Swift 6.4.2 on macOS.

## Engineering checks

- All 11 focused Swift tests passed in the initial run and in the rebuilt IntegrationTests bundle. The latter included the weak credential reference to the prompt store. The interruption test exercised six control and mode combinations.
- [ContainerContextTests](../../Tests/Agents/Core/ContainerContextTests.swift) recreated Assistant with a fresh registry, grant and session in the same Actions installation. The previous handle rejected unload and the new worker saw Camera expanded. These cases use scripted chat and synthetic handlers.
- [PromptTreeTests](../../Tests/Agents/Core/PromptTreeTests.swift) exercised ordered System commands across sessions, distinct owner types, verified frequency under capacity pressure, expiry after eight publications, closed and superseded handles, stale model access, replacement after deallocation, failed configuration rollback, reset and shutdown.
- [ActionDeclarationTests](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) exercised grant matching at Channel registration, foreign installations, shared Speech, private AgentTask samples and anonymous omission.
- ./scripts/check.sh exited 0. Boundary checks, 29 script tests, strict formatting, 2,164 ordinary Swift tests, 224 LiveRuntimeTests and project configuration checks passed.
- All five unsigned simulator schemes and the application resource checks passed under ./scripts/build-ios.sh.

## Native presentation

On macOS the test helper exited 0 immediately after reporting the start of cameraNativeMetalDrawStopAndLayerHandoff. A standalone suite run and individual retries also gave no terminal result for that case. A separate run excluding only that case passed all 13 remaining NativePresentationTests. The Metal case remains unverified.

## Acceptance limits

The Assistant offline runner passed 54 regression tests. No real-model experiment, physical-device installation, live conversation or Dynamic Island acceptance was performed for this change. The tests cover retention within one live Actions installation. They do not demonstrate persistence across process launches.
