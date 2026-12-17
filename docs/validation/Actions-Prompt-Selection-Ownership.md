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

## Shared System variables, 2026-12-17

The [shared System variables requirement](../requirements/technical/Actions-Prompt-Selection-Ownership.md#shared-system-variables) supersedes the December 13 ownership finding for GlobalState. Each ActionsContainer now owns one observable System dictionary. The [contract tests](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) exercise writes from a scheduled Channel without a prompt dependency, direct calls, cross-session reads, change delivery, rejected and unchanged writes, frozen samples, suspension and two installations of the same assembly. The [Agent tests](../../Tests/Agents/Core/PromptTreeTests.swift) cover diagnostics and prompt replacement.

Verification used Apple silicon, Xcode 27.2 (27B52), Swift 6.4.2 and Python 3.9.6.

- The initial engineering run found a missing selectedMedia example in both English and Simplified Chinese. Both resources now retain the example alongside the shared-state guidance.
- The full rerun of `./scripts/check.sh` passed both localized cases, boundary checks, strict formatting, 28 Python checks, both Swift phases and plist validation. Swift Testing reported 2,372 tests including 51 conditional skips and no failures.
- All five simulator schemes passed `./scripts/build-ios.sh`, including Agent resource, Live Activity and localization checks.
- The production assembly passed `./scripts/simulator/test-composition.sh`. Its generated inventory in `build/CompositionAcceptanceDerivedData/composition-acceptance.json` contained one GlobalState reader and one Action each for set, unset, load and unload.
- Running Python discovery from inside the task directory failed to import the experiments package. From the repository root, `python3 -m unittest discover -s experiments/assistant -p 'test_*.py'` passed all 54 offline tests. Scripted replies exercised both languages through set, resampling and unset. Dated datasets and prior results were unchanged.
- No real-model experiment, manual UI walkthrough or physical-device acceptance was run.
