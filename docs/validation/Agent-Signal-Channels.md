# Agent Signal channel verification

Test environment on 2026-11-28 used Apple Swift 6.4.2 on arm64 macOS with full Xcode. The [implementation plan](../requirements/technical/Agent-Signal-Channels.md) lists the module owners and acceptance cases.

The transport tests use the in-process Gateway, real endpoint registration and the Actions execution coordinator with deterministic function handlers. Writer's custom channel names exercise registration and resolution independently of built-in names. The test holds the first Tool until the second value has returned to its caller. It checks both values and their execution owners. The Action regression makes the receiver reject its first delivery and verifies one execution and one accepted result. A separate test rejects an Action payload on the Tool result channel.

The final focused run passed all 77 Swift tests, including both Tool owner scenarios, all 17 Writer workflow scenarios, role startup and rollback, explicit cancellation, direct terminal delivery and Action scheduling. Duplicate execution identities were rejected within the same role, input and round. The same call ID was accepted concurrently for two different owners.

The ordinary Swift test run reported three failures across 2,009 tests. The capability coverage test found the additional ungranted `UI.Island.setPresentation` declaration. Writer background mode 12 and the twenty-task dropped-progress test each reported `WriterFailure.incomplete`. Mode 12 passed in the focused rerun. A separate rerun passed the twenty-task case and reproduced the capability coverage failure. The independently executed live-runtime/native-presentation phase passed all 233 tests.

All five targets in `scripts/build-ios.sh` built for the generic iOS Simulator. The built App passed the 105-asset Agent/Skill resource check, embedded Live Activity verification and English/Simplified Chinese localization check.

The project check stops at the production model catalog assertion. Its expected set has ten package identifiers. The committed catalog contains thirteen, including `kokoro-82m`, `smart-turn` and `zipformer-kws`. The full-repository formatting check also reports the existing long line in `Package.swift` at line 620.

Standalone checks passed for the eight Python engineering-check tests, all five property lists, the six packaged role JSON declarations and diff formatting. Research-tool regressions, model inference and physical-device acceptance were outside this transport change.

The production App composition acceptance runner could not create its isolated device. CoreSimulator listed the iOS 27.0 disk image as ready, but both creation attempts returned error 401, “runtime path not found.” No App launch or native iOS acceptance result was obtained.

## Shell-wide Action Channel FIFO

For the earlier admission-ordered design, the final focused run passed 31 tests. Gated handlers verified FIFO across callers, sessions and rounds, including pending work in a dormant wait phase and handoff after cancellation cleanup. A host cancellation test held one caller’s Channel, ran another session on a different Channel, then verified that the queued peer started after the first caller was cancelled. Gateway integration tests returned independent Tool results while an earlier Tool was still in flight.

The first broad run exposed a cancellation fixture that waited for three simultaneous starts on one Channel. The updated fixture and both timing-sensitive cases that failed in that run (spoken stop decisions and capture recovery) passed in the final broad run. Of 2,009 ordinary Swift tests, 2,008 passed. The existing capability-coverage assertion still reported the additional ungranted `UI.Island.setPresentation`. The separate live-runtime and native-presentation phase passed all 233 tests.

All five generic iOS Simulator builds passed, including packaged resource, Live Activity and localization checks. The repository check still stops at the production model catalog assertion. The eight Python engineering-check tests, property list validation, changed Swift file formatting and diff checks passed independently. Research-tool regressions, real-model experiments and physical-device acceptance were not run for this scheduling change.

## Shell admission during timed waits

At commit `0a0161ae`, the Assistant generator, ordered sender, Gateway Signal endpoint and Actions Shell processed `<wait time="60"/><perform/>` with a fixture handler. The caller received admission for the second token while its execution record was still queued. A separate native Tool returned its real fixture completion to that caller during the wait. Owner interruption cancelled the queued Action, joined the round settlement and left the handler execution count at one for the Tool alone.

Controlled timer tests exercised consecutive and trailing waits in a dormant nested phase. A later caller’s job on the same Channel stayed behind the previously admitted job, while an independent Channel made progress. Capacity tests filled all 256 directive positions, verified explicit overflow and consumed the reserved close. The interruption tests covered a wait-only owner, duplicate requests and cancellation while preparation held a credential. The resource takeover fixture now submits distinct invocation identities for distinct effects and checks that a retry cannot revive a cancelled request.

The broad engineering run passed 2,012 of 2,013 Swift tests. The single failure was the previously recorded catalog assertion for `UI.Island.setPresentation`. A separate isolated Tool concurrency run exposed a missing Action catalog fixture in that test. With the fixture installed, its original fast/slow completion assertions passed. The repository check still stops at the production model list (13 catalog entries, 10 expected). All eight Python engineering checks, property lists, changed Swift file formatting and diff checks passed. Repository-wide Swift formatting also reports an existing overlong line in `Package.swift` at line 620.

All 14 focused Swift tests passed, including production Assistant transport, interruption with confirmed and unconfirmed cleanup, and a deliberately delayed timer wake during scope replacement. The separate live-runtime and native-presentation run passed all 233 tests. All five generic iOS Simulator schemes built successfully. Packaged Agent/Skill resources, Live Activity and localizations passed verification. The final incremental App build also passed after the round-boundary cleanup change. No physical device, real-model experiment or research-tool regression was run.

## Source main FIFOs and release-ordered business Channels

With a five-second A, a controllable clock observed B at second eight after a closing group and three-second timer, second three after a bare timer on an independent Channel, and second eight when an opening group held the timer behind A. On the same business Channel the bare-timer case started B at second five. The tests also observed consecutive timers arming one at a time and round settlement waiting for a trailing timer.

The scheduler tests used distinct inputs on one source main and separate registered incarnations of the same endpoint. Other sources could enter a shared business FIFO ahead of a held Action. Scope cancellation released surviving work, kept a running handler on its lane through cleanup and recorded an unstarted queued call as cancelled. The initial broad run caught delayed capacity reclamation for a removed queued Action. The correction releases its admission slot on removal and joins credential disposal before scope completion.

The Gateway integration test passed a generated wait and Action through the Assistant ordered sender. Both direct Tools completed on the caller's result route while the Action remained held. The second Tool returned while the first handler was still active. Interruption joined the Action settlement. Generation-round regressions covered failed actions, queued input and confirmed or unconfirmed cleanup.

The final ordinary Swift run passed 2,015 of 2,016 tests. The existing capability coverage assertion still reports the ungranted `UI.Island.setPresentation`. An earlier broad run also reported a speech recognition timing failure, and a subsequent run reported a Gateway timeout timing failure. Both passed in the final broad run and the separate 20-test focused run. The live-runtime and native-presentation run passed all 233 tests.

The repository check stops at the model catalog check with 13 packaged models and 10 expected by the checker. The eight Python engineering checks, five property lists, formatting of the changed Swift files, relative documentation links and diff formatting passed separately. Research-tool regressions, real-model inference and physical-device acceptance were not run.

The final generic iOS Simulator builds passed for MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM. The packaged App verification passed for all 105 Agent/Skill assets, Live Activity and English and Simplified Chinese localizations.

## Timed opening wait

On 2026-11-29 the controlled clock placed B at second eight in `A<wait time="3">B</wait>` when A took five seconds. The equivalent nested timer produced the same trace. Retrying the opening armed one timer. Capacity and duration rejection left no partial group. Byte-split parsing preserved the nested boundaries, and invalid opening durations stopped generation before the body. The Gateway integration test admitted the body while the timer was active and cancelled it before its handler ran.

All 10 focused Swift tests and all 233 live-runtime and native-presentation tests passed. The ordinary run reported two failures among 2,018 tests. Capability coverage still reports the ungranted `UI.Island.setPresentation`. The spoken stop decision test failed under the full suite and passed all four inputs in the focused run. The repository check stopped at the production model catalog mismatch. The eight Python engineering checks, five property lists and changed Swift file formatting passed separately.

All five generic iOS Simulator schemes built. The packaged App passed verification for 105 Agent/Skill assets, Live Activity and English and Simplified Chinese localizations. Research-tool regressions, real-model inference and physical-device acceptance were not run.

## Model-facing wait examples

The production Assistant generator parsed the packaged English and Simplified Chinese BasicInteraction examples one character at a time. The expected calls include the nested close, the three-second standalone timer, the timed opening with speech after its close, and two expressions on the same Display Channel. All 12 focused prompt, grammar and scheduler tests passed. The controlled-clock cases distinguish release at second three, execution on a busy Channel at second five and execution after a timed opening at second eight. The English static prompt measured 23,972 UTF-8 bytes with base Skills and 37,894 with Photography, within their existing budgets.

The repository check stopped at the existing production model catalog mismatch. All five generic iOS Simulator schemes built. The final incremental App build verified all 105 packaged Agent and Skill assets against the source bytes. Research-tool regressions, real-model prompt evaluation and physical-device acceptance were not run.

## Expression, Caption and direct Tools

A scheduler regression held a production-bound `express` call open while both `beginReplyTurn` and `print` completed in order on Caption. A Skill-binding regression decoded a Tool with a supplied channel, compared it with the unlabelled binding used in Skill composition and resolved it in a Tool-only catalog with no business Channels. Concurrent Tool completions through Gateway, Action waits and caller-ordered volume updates passed independently.

All 12 focused tests passed. The final ordinary Swift run passed 2,020 of 2,021 tests. The capability coverage assertion continues to flag `UI.Island.setPresentation`. All 233 live-runtime and native-presentation tests passed. The repository check stopped at its existing production model catalog mismatch. The eight Python engineering checks, five property lists, changed Swift formatting, scheduler diagram XML and diff formatting passed. All five generic iOS Simulator schemes built, and the final incremental App build verified all 105 packaged Agent/Skill assets. Research-tool regressions, real-model inference and physical-device acceptance were not run.

## Scoped Actions on source mains and business channels

On 2026-11-29, an Assistant fixture streamed a paired expression containing a timed Wait and natural text through the production parser, Gateway and Actions Shell. Speech, Caption, Wait and Expression each settled once. Closing tags produced no extra result or model turn. A controlled clock verified the three-, five- and eight-second outcomes for independent lanes, an occupied lane and a timed opening. The shared-lane test released an unrelated caller while a paired Action's body was running and placed the original caller's next same-lane sibling after its end. The missing-close test observed inner cleanup before outer cleanup. Direct Tool calls and composition leaves received their own single-call context.

The focused run passed 133 integration tests and one UI expression test. Two additional execution-context tests passed. In the final ordinary Swift run, 2,026 of 2,028 tests passed. One failure was the existing capability-grant assertion for UI.Island.setPresentation. The other concerned speech recognition recovery during the broad run. An earlier run of 2,027 ordinary tests passed that recovery case and failed only the capability-grant assertion.

All five generic iOS Simulator builds passed. The packaged App passed its 105-asset Agent/Skill check, Live Activity and English/Simplified Chinese checks. The packaged Scheduling/Wait.zh-Hans.json also matched the source bytes. The repository check stopped at the pre-existing production catalog mismatch of thirteen entries against ten expected. The eight Python engineering tests, property lists, changed Swift formatting, relative links, scheduling diagram and diff formatting passed independently. The global format check also reported the pre-existing long line in Package.swift. Research-tool regressions, real-model inference and physical-device acceptance were not run.

The separate live-runtime and native-presentation phase passed all 233 tests. After that phase, the isolated speech recovery test passed both failure modes. The final isolated run also passed the paired-expression Gateway round and the composed leaf context test.

## Wait capability relocation

On 2026-11-29, eight focused Swift tests passed for the Shell.Scheduler.wait catalog binding, older Skill grants, model-facing signatures, paired execution through Gateway, and controlled three-, five- and eight-second timing. Three localization tests passed independently. All five generic iOS Simulator schemes built successfully. The built simulator App contains BasicInteraction revision 8 and the matching Localization/Shell/Scheduler.zh-Hans.json. Its Wait translation matches the source bytes and the previous translation is absent. The eight Python engineering checks passed. The repository boundary check accepted the new domain, source targets and directory documentation, then stopped at the existing model catalog mismatch. Research-tool regressions, real-model inference and physical-device acceptance were not run for this relocation.

## Paired Action prompt guidance

On 2026-11-29 all 38 focused prompt and catalog tests passed. Both languages used a plain Action entry for a single-only grant, omitted empty exception lists and listed only the visible aliases that accepted or required pairs. The production BasicInteraction catalog listed express and wait as accepting both forms. Existing bilingual timing examples still parsed. The assembled English prompt measured 25,173 UTF-8 bytes with base Skills and 39,095 bytes with Photography, within the respective 26,000- and 40,000-byte limits. All five iOS Simulator schemes built successfully. The simulator App's English and Simplified Chinese output protocol, Action catalog and control catalog matched the final source bytes. Eight Python engineering tests and changed Swift formatting passed. The repository check stopped at the existing production model catalog mismatch. Research-tool regressions, real-model instruction following and physical-device acceptance were not run.

## Wait through ordinary Action execution

On 2026-11-29 the production Wait handler passed direct execution without a ChannelScheduler. Scheduler and Gateway tests covered nested groups, cancellation before the next effect, retry identity, reserved close capacity and five simulated timing cases. For a five-second A and a free B lane, a single three-second Wait released B at second three, and a timed opening released B at second eight. Three sixty-second waits could be admitted in one scope, and the 121st logical Action was rejected.

All five iOS Simulator schemes built. The built Simulator App contained the expected Wait localization and BasicInteraction revision 9, with both instruction files matching source. Eight Python engineering tests passed. The repository check stopped at the existing production model catalog mismatch (13 packages, 10 expected). The final ordinary Swift run passed 2,029 of 2,031 tests. The UI.Island.setPresentation grant assertion also failed in isolation. Speech recognition recovery failed in the broad run and passed both cases on rerun. Research-tool regressions, real-model inference and device acceptance were not run.

The separately run native presentation, live runtime, Gateway Wait and speech recovery checks passed all 235 tests.

## Shell settlement, cleanup and execution identity

Eight focused Swift tests passed. Diagnostic history eviction preserved the uncollected delivery failure. Empty registered rounds settled successfully, while an expired lookup failed even after another finish or cancel. Failed paired ends blocked successful settlement under all three feedback policies and allowed independent siblings to complete. Repeating the production round end returned both the closing failure and the closed delivery error. Concurrent admissions with the same execution ID produced one execution. Replaying the original ticket acknowledged its original ID. Session and endpoint closure preserved stop failures, and a multi-resource close returned both errors after both stops joined.

The broad ordinary run executed 2,038 tests and reported three failures. The capability-grant assertion found the previously recorded extra UI.Island.setPresentation declaration. Gateway send timeout and spoken stop decision failed under load and passed separately. Speech recognition recovery failed in the earlier broad run and also passed separately. All 233 live-runtime and native-presentation tests passed. The repository check stopped at the existing production model catalog mismatch (13 packages, 10 expected). All eight Python engineering checks, five property lists and changed Swift formatting passed independently. Global Swift formatting reported the existing long line in Package.swift. Research-tool regressions, real-model inference and physical-device acceptance were not run.

All five generic iOS Simulator schemes built from the final sources. The packaged App passed its 105-asset Agent/Skill check, Live Activity verification and English/Simplified Chinese localization checks.

## Shell result delivery and resource ownership

All 74 tests in ChannelSchedulerTests and ActionLifecycleTests passed against the final source layout. They cover feedback delivery and retry, round settlement and replay, failed paired ends, cancellation, lease revocation, resource preemption and source-main ordering. The five parameterized duration and ordering cases in threeSecondWaitWithFiveSecondAction passed in a separate run. The resource implementation has no ChannelScheduler reference. SwiftPM compiles the Results extension in ExecutionRuntime, and the Xcode Results group references the same source file.

The eight Python engineering checks, changed Swift formatting, Xcode project lint and diff formatting passed. The repository check passed source and dependency checks and stopped at the existing production model catalog assertion. The full Swift suite, research-tool regressions, real-model inference and physical-device acceptance were not run for this file reorganization.

All five iOS Simulator schemes built successfully. The packaged App passed verification of 105 Agent/Skill assets, Live Activity resources and English/Simplified Chinese localization.

## Scheduler scope naming and cleanup

All 74 ChannelSchedulerTests and ActionLifecycleTests passed after the source renames and Channel relocation. The capacity tests exercise per-scope action limits and separate round and input scopes with the same ID. The result-history eviction test still settles the original failed round. The scheduler snapshot tests still read the existing inputs field. The eight Python engineering checks, changed Swift formatting, Xcode project lint and diff checks passed. The repository check passed source and dependency boundaries and stopped at the existing production model catalog mismatch. The full Swift suite, research-tool regressions, real-model inference and physical-device acceptance were not run for this cleanup.

All five iOS Simulator schemes built successfully. The packaged App passed its 105-asset Agent/Skill, Live Activity and localization checks.

## Expression scope selection in Assistant replies

On 2026-11-29, the four latest relevant Assistant turns on the test iPhone used qwen3.8-flash. Each captured system request contained the installed Chinese output protocol, the paired-alias catalog entry and the BasicInteraction teaching. Two turns generated a one-shot expression beside each spoken item inside a wait. Two turned a bounded expression into a base change, one followed by a clear. None emitted a paired expression. All four turns completed, and all 153 recorded Action results succeeded. Success here records execution of the generated calls. It cannot establish that the expression lasted for the requested interval. The original system prompt included one paired expression example, while the spoken sequence example repeated the one-shot pattern eleven times. The temporary database copy was removed after inspection.

BasicInteraction revision 10 demonstrates a one-shot performance, one overlay around a whole count, one overlay per spoken item and an explicit persistent base change. Seven focused Swift tests passed, including both localized streaming examples, nested restoration and the Gateway round that joins speech and captions before closing. English static instructions measured 24,609 UTF-8 bytes with the base Skills and 38,531 with Photography. All five iOS Simulator schemes built. The signed device build passed the 105-asset bundle check and was installed on the test iPhone. A new model-generated turn and its visible timing still require device acceptance. The external Qwen comparison did not run. The repository check stopped at the existing production model catalog assertion.

## Caller-owned execution scopes

Regression tests exercised stable, separate tokens for inputs, tasks, model rounds, reply groups and workspace editors. Two Agents opened the same round ID in one session and received separate terminal feedback. At the Actions boundary, cancelling one batch preserved the independently opened batches of a replacement incarnation and a different session. The targeted checks also covered failed delivery replay, direct Tool cleanup, source-main ordering, Writer delegation and host presentation permissions. The NexArm deadline and Bluetooth queue fixtures joined their original execution owners before checking terminal evidence.

The ordinary Swift run covered 2,041 tests. Two test functions reported issues: the previously recorded extra `UI.Island.setPresentation` capability and spoken-stop decisions under load. All parameters of the spoken-stop test passed in isolation. The final LiveRuntimeTests run reported 233 tests and passed. An initial native Metal presentation test timed out waiting for its window to become active. The isolated native presentation command exited successfully without a terminal result for that test, so native Metal presentation remains unverified.

All five generic iOS Simulator schemes built. Packaged Agent/Skill assets, Live Activity embedding and app localizations passed verification. The repository check passed module boundaries and stopped at the existing production model catalog mismatch. Eight Python engineering-check tests, the five property lists, changed Swift formatting and diff formatting passed independently. Research-tool regressions, real-model experiments and physical-device acceptance were not run.

## Direct execution receipts and Assistant observations

The December 6 offline ReAct run passed eight test functions. The mixed XML round returned a void acknowledgement, an explicit empty list and a failure. It produced one additional request with two ordered observations in the Actions system section. The Responses request encoder preserved the system role and the native function call/output identity. An all-void round used one request in total. The replay fixture recovered earlier Action facts from the execution journal without converting user text that resembled an observation into system evidence.

A separate serial run passed 20 functions covering receipt contracts, direct Tool rejection, owner replacement, control, redelivery, partial failure, cancellation and Writer recovery. Two Writer request-recovery tests verified the updated evidence role. These checks use fixtures. They do not measure provider cache hits or establish model or device acceptance.

The default concurrent engineering run reported failures in 18 test functions. Sixteen passed in isolated retries. Two Writer recovery assertions were updated to check the new message role and passed on retry. Running the complete repository check with Swift tests serialized then passed both phases (2,222 test functions reported, including environment-gated skips), the 22 Python regressions, boundary checks, formatting and plist validation. All five iOS Simulator schemes built with a separate DerivedData directory. Packaged Agent assets, Live Activity embedding and localizations passed verification.
