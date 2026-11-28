# Agent Signal channel verification

Test environment on 2026-11-28 used Apple Swift 6.4.2 on arm64 macOS with full Xcode. The [implementation plan](../requirements/technical/Agent-Signal-Channels.md) lists the module owners and acceptance cases.

The transport tests use the in-process Gateway, real endpoint registration and the Actions execution coordinator with deterministic function handlers. Writer's custom channel names exercise registration and resolution independently of built-in names. The test holds the first Tool until the second value has returned to its caller. It checks both values and their execution owners. The Action regression makes the receiver reject its first delivery and verifies one execution and one accepted result. A separate test rejects an Action payload on the Tool result channel.

The final focused run passed all 77 Swift tests, including both Tool owner scenarios, all 17 Writer workflow scenarios, role startup and rollback, explicit cancellation, direct terminal delivery and Action scheduling. Duplicate execution identities were rejected within the same role, input and round. The same call ID was accepted concurrently for two different owners.

The ordinary Swift test run reported three failures across 2,009 tests. The capability coverage test found the additional ungranted `UI.Island.setPresentation` declaration. Writer background mode 12 and the twenty-task dropped-progress test each reported `WriterFailure.incomplete`. Mode 12 passed in the focused rerun. A separate rerun passed the twenty-task case and reproduced the capability coverage failure. The independently executed live-runtime/native-presentation phase passed all 233 tests.

All five targets in `scripts/build-ios.sh` built for the generic iOS Simulator. The built App passed the 105-asset Agent/Skill resource check, embedded Live Activity verification and English/Simplified Chinese localization check.

The project check stops at the production model catalog assertion. Its expected set has ten package identifiers. The committed catalog contains thirteen, including `kokoro-82m`, `smart-turn` and `zipformer-kws`. The full-repository formatting check also reports the existing long line in `Package.swift` at line 620.

Standalone checks passed for the eight Python engineering-check tests, all five property lists, the six packaged role JSON declarations and diff formatting. Research-tool regressions, model inference and physical-device acceptance were outside this transport change.

The production App composition acceptance runner could not create its isolated device. CoreSimulator listed the iOS 27.0 disk image as ready, but both creation attempts returned error 401, “runtime path not found.” No App launch or native iOS acceptance result was obtained.
