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
