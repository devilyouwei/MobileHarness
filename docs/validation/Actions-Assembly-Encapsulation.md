# Actions assembly encapsulation validation

2026-10-31: `./scripts/check.sh` completed with exit 0, including architecture checks, formatting, package tests, the final 225-test native runtime phase and plist checks. New `appRegistryRetainsExplicitActionsRoot` passed, verifying identity reuse and stopped-state preservation. Architecture checks reject App references to the private business assembly, Bluetooth workflow and camera storage factory.

`./scripts/build-ios.sh` passed, including the iOS-only root factory and host adapters. `git diff --check` passed. No new directories or dependencies were introduced.

This revision was not installed on the phone. Automated fixture results and simulator compilation do not establish real-model quality, native-device startup or physical-device acceptance. The earlier device installation predates this encapsulation change.

## Installation without an Agent runtime

The [installation cutover](../requirements/technical/Actions-Owner-State-and-Visibility.md#installation-cutover) was checked against the changes following commit `64afbe04`.

- `./scripts/simulator/test-composition.sh` passed. The isolated factory scope had cold Agent objects with the Agent host detached. The production Actions group started, accepted a native Speech.setSpeaking call, returned the updated State and stopped with Gateway still cold. The full App scope then passed startup, inventory, Provider, foreground and shutdown checks. The simulator result is in `build/CompositionAcceptanceDerivedData/composition-acceptance.json`.
- `./scripts/check.sh` exited 0. Its 29 Python checks passed. Ordinary Swift summaries reported 2,173 tests including 39 skips. LiveRuntimeTests reported 224 including 12 skips. The final nested call lifetime guard and standalone shutdown adjustment were added during the run. Ten focused Swift tests, the composition acceptance, source boundary checks and formatting checks passed on the final changes.
- The native presentation run stopped reporting at cameraNativeMetalDrawStopAndLayerHandoff. The other 13 cases passed separately with complete xUnit output. Isolated Metal runs returned exit 0 with incomplete XML and no terminal test event. The Metal case remains unverified.
- All five simulator builds in `./scripts/build-ios.sh` passed. The offline Assistant experiment runner passed 54 regression tests. No real-model experiment or physical-device acceptance was performed.

## Execution handles and prompt validation

The [execution and prompt cutover](../requirements/technical/Actions-Owner-State-and-Visibility.md#execution-and-prompt-cutover) was checked against changes following commit `dc2e2940`.

- An initial engineering run found three fixtures that reconstructed handles instead of retaining them. This broke the expected order of mixed scheduled and direct calls, reuse of a scheduling root and Channel reuse after Island calls. Those fixtures now keep the registered handle. All 15 targeted routing, feedback, lifecycle and prompt tests passed.
- The next run found an Editor continuity assertion comparing JSON text. The test now compares the decoded file list, including the initial file and its size, and checks the exact set of workspace IDs. Ten separate test processes passed. The superseded runs stopped before their duplicate live test phases.
- The final `./scripts/check.sh` exited 0. All four previously failing cases passed. The 29 Python checks passed. Ordinary Swift summaries reported 2,174 tests including 39 skips. LiveRuntimeTests reported 224 including 12 skips. Architecture, formatting and property list checks passed.
- NativePresentationTests again stopped reporting during cameraNativeMetalDrawStopAndLayerHandoff. Three isolated attempts returned exit 0 with incomplete xUnit reports. The case remains unverified. The other 13 native presentation tests passed separately with complete xUnit evidence.
- `./scripts/build-ios.sh` passed all five simulator builds. The production assembly test in `./scripts/simulator/test-composition.sh` passed on an isolated simulator, including independent Actions startup, normal App startup, settings and shutdown. All 54 offline Assistant runner regressions passed. Real-model experiments and physical-device acceptance were outside this run.

## Speech and voice control validation

The [Speech and voice control cutover](../requirements/technical/Actions-Owner-State-and-Visibility.md#speech-and-voice-control-cutover) was exercised with synthetic PCM, native grant tests and role fixtures.

- The first build exposed a remaining synthesis check against the removed input session. The first test compile also found a missing actor hop in DirectInputSupport. Both were corrected. One native speech fixture then failed with unauthorized because it supplied only the caller session. It now checks rejection of that invocation and exercises the bound input and synthesis grants. All seven focused cases passed. The final expanded selection passed 33 cases.
- The first repository check failed two comparisons in allOwnedPromptResourcesArePackagedAndCompile. Its test bundle predated both SpeechPerception description changes. The rebuilt files matched the sources byte for byte. Both the isolated resource test and the new full run passed.
- The final `./scripts/check.sh` exited 0. It passed the architecture and formatting checks, 29 Python tests and plist validation. Ordinary Swift summaries reported 2,175 cases including 39 skips. LiveRuntimeTests reported 224 cases including 12 skips.
- NativePresentationTests did not report a terminal suite result in the batch. The first batch stopped reporting during the local web fixture. That fixture passed separately. The next batch and an isolated run stopped reporting during cameraNativeMetalDrawStopAndLayerHandoff. All 13 other native cases passed together and the isolated Metal retry passed with a terminal test result. These counts are separate from LiveRuntimeTests.
- `./scripts/build-ios.sh` passed all five simulator schemes and packaged resource checks. The Assistant experiment runner passed 54 offline regressions. Real-model experiments and physical-device acceptance were not run.
- The first production composition attempt reached the simulator but timed out at the 180-second install limit. An isolated retry of `./scripts/simulator/test-composition.sh` with a 360-second install allowance passed on a fresh simulator. The repository script was unchanged. The acceptance report is in `build/CompositionAcceptanceDerivedData/composition-acceptance.json`. This checks composition and lifecycle, not live speech on a phone.
