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

The final focused run passed 31 tests. Gated handlers verified FIFO across callers, sessions and rounds, including pending work in a dormant wait phase and handoff after cancellation cleanup. A host cancellation test held one caller’s Channel, ran another session on a different Channel, then verified that the queued peer started after the first caller was cancelled. Gateway integration tests returned independent Tool results while an earlier Tool was still in flight.

The first broad run exposed a cancellation fixture that waited for three simultaneous starts on one Channel. The updated fixture and both timing-sensitive cases that failed in that run (spoken stop decisions and capture recovery) passed in the final broad run. Of 2,009 ordinary Swift tests, 2,008 passed. The existing capability-coverage assertion still reported the additional ungranted `UI.Island.setPresentation`. The separate live-runtime and native-presentation phase passed all 233 tests.

All five generic iOS Simulator builds passed, including packaged resource, Live Activity and localization checks. The repository check still stops at the production model catalog assertion. The eight Python engineering-check tests, property list validation, changed Swift file formatting and diff checks passed independently. Research-tool regressions, real-model experiments and physical-device acceptance were not run for this scheduling change.

## Shell admission during timed waits

The Assistant generator, ordered sender, Gateway Signal endpoint and Actions Shell processed `<wait time="60"/><perform/>` with a fixture handler. The caller received admission for the second token while its execution record was still queued. A separate native Tool returned its real fixture completion to that caller during the wait. Owner interruption cancelled the queued Action, joined the round settlement and left the handler execution count at one for the Tool alone.

Controlled timer tests exercised consecutive and trailing waits in a dormant nested phase. A later caller’s job on the same Channel stayed behind the previously admitted job, while an independent Channel made progress. Capacity tests filled all 256 directive positions, verified explicit overflow and consumed the reserved close. The interruption tests covered a wait-only owner, duplicate requests and cancellation while preparation held a credential. The resource takeover fixture now submits distinct invocation identities for distinct effects and checks that a retry cannot revive a cancelled request.

The broad engineering run passed 2,012 of 2,013 Swift tests. The single failure was the previously recorded catalog assertion for `UI.Island.setPresentation`. A separate isolated Tool concurrency run exposed a missing Action catalog fixture in that test. With the fixture installed, its original fast/slow completion assertions passed. The repository check still stops at the production model list (13 catalog entries, 10 expected). All eight Python engineering checks, property lists, changed Swift file formatting and diff checks passed. Repository-wide Swift formatting also reports an existing overlong line in `Package.swift` at line 620.

All 14 focused Swift tests passed, including production Assistant transport, interruption with confirmed and unconfirmed cleanup, and a deliberately delayed timer wake during scope replacement. The separate live-runtime and native-presentation run passed all 233 tests. All five generic iOS Simulator schemes built successfully. Packaged Agent/Skill resources, Live Activity and localizations passed verification. The final incremental App build also passed after the round-boundary cleanup change. No physical device, real-model experiment or research-tool regression was run.
