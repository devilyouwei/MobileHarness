# Actions capability service ownership

2026-12-13. [Requirements and acceptance criteria](../requirements/technical/Actions-Prompt-Selection-Ownership.md#acceptance-criteria).

## Boundary checks

The SwiftPM manifest resolves four targets rooted under MobileHarness/Actions. Actions, FunctionContracts, CallRuntime and ExecutionRuntime have no direct or transitive dependency on Agents, AgentCore or Gateway. The repository boundary check scans imports throughout the Actions directory and rejects caller-role authorization based on source names. At verification, all 329 Swift files passed the import check.

AgentActionSessions owns role/session selections, retention, usage and GlobalState. Actions renders an explicit caller selection. AgentManager validates the producer before acquiring a root lease. ExecutionProjections supplies workspace access and editor identity. AgentRuntime supplies the manual motor controller identities. Actions owns business state and scheduling records needed to execute, cancel and settle work. History uses role IDs as display filters over stored records.

## Regression coverage

- The [root registration test](../../Tests/Actions/Execution/ChannelSchedulerTests.swift) exercises a registered and an unregistered fixed source, idempotent registration, pool exhaustion and per-root overflow. While a timer blocks one session, a peer session with the same endpoint and incarnation finishes. Closing the first session joins its work, frees its slot and rejects its stale token on both old and replacement owners.
- The same suite fences admission during asynchronous preparation and exercises shared business FIFO ordering with 64 randomized schedules. Scope action-count and boundary-phase tests use root capacities large enough to reach the limit under test.
- The [Vim service suite](../../Tests/Actions/Vim/VimServiceTests.swift) exercises workspace commands through a host-granted identity independent of the production role names. The [Writer tests](../../Tests/Agents/Writer/WriterAgentTests.swift) cover delegated edits and native saves.

## Verification environment

The full engineering check passed, including architecture checks, 27 Python tests, strict Swift formatting, the Swift test phases and plist validation. Swift Testing reported 2,325 tests across its run summaries, including 51 conditional skips. The integration target reported 1,313 tests in the main phase.

The iOS simulator build script passed for MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM. Device acceptance for the earlier App migration, including Vim, is tracked separately. This change had no new physical-device run, research-tool regression run or real-model experiment.
