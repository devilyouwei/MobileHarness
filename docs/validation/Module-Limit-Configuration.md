# Module limit configuration validation

Validation date: 2026-11-30. Host: arm64 macOS, Xcode 27.2 and Swift 6.4.2. Scope: [first migration](../requirements/technical/Module-Limit-Configuration.md).

## Engineering checks

- `scripts/check.sh` exited at the production model catalog gate. Before the exit, the source import, target ownership, test placement and directory documentation checks passed. The catalog and verifier from `HEAD` also disagree on three IDs: `kokoro-82m`, `smart-turn` and `zipformer-kws`.
- The independent offline engineering Python suite passed all eight tests. Plist validation, strict Swift formatting for changed files and `git diff --check` passed. Whole-repository Swift formatting reported an existing line-length issue at `Package.swift:621`.
- The ordinary Swift run compiled and passed both new boundary tests. Existing coverage passed for ordinary traffic exhausting its allowance while cleanup remains admissible, capacity reservation before preparation, the scoped scheduled-call cap, the reserved close and expiry of result redelivery.
- The ordinary Swift run reported 18 issues in three IntegrationTests cases. The Action catalog coverage assertion also found `UI.Island.setPresentation`. The four `spokenStopUsesTheDecisionResult` cases and two `speechRecognitionFailureReportsAndNextUtteranceStillPublishes` cases reported failed expectations. These failures were observed on the migrated tree. Their baseline status has not been established.
- The separate timing-sensitive Swift command exited successfully. LiveRuntimeTests reported 233 tests in one suite, with opt-in physical-device cases skipped. The log shows NativePresentationTests starting, with individual passes through deep navigation, but does not contain a suite summary or a result for the final WebKit test.

## iOS Simulator builds

`scripts/build-ios.sh` exited successfully. Xcode built MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM. The app bundle passed the Action localization, Agent and Skill assets, Live Activity and English/Simplified Chinese localization checks.

## Research and device acceptance

Research-tool regressions, real-model experiments and physical-device acceptance were not run. The iOS result covers compilation and bundled resources. No simulator interaction was exercised by the build script.

## Actions root lifecycle limits

The root configuration follow-up ran on 2026-11-30 with Xcode 27.2 and Swift 6.4.2.

- All eight selected Actions tests passed. Coverage included the preparation cap and slot reuse after discard, catalog revision binding, Shell reservation before preparation, joined stop and pause, and preservation of cleanup failures.
- `scripts/check.sh` passed its initial source and target checks and exited at the same production model catalog gate. All eight independent Python engineering tests passed. Strict Swift formatting for the changed sources, Xcode project plist validation and `git diff --check` passed.
- `scripts/build-ios.sh` passed all five schemes and the bundled resource checks for MobileHarnessSimulator.
- Broad Swift tests, research-tool regressions, real-model experiments and physical-device acceptance were not run for this follow-up.

## Camera capture argument ranges

The Camera follow-up ran on 2026-11-30 with Xcode 27.2 and Swift 6.4.2.

- All 19 selected Swift tests passed. Coverage includes accepted endpoints in declarations and complete settings, over-limit rejection, a localization overlay retaining numeric constraints, immediate and cancelled countdowns, and recording preparation, rollback, completion and background behavior with explicit fixtures.
- `scripts/check.sh` passed its initial source and target checks and exited at the existing production model catalog gate. All eight independent Python engineering tests passed. Strict Swift formatting for the changed Camera sources and tests and `git diff --check` passed.
- `scripts/build-ios.sh` passed all five Simulator schemes and the MobileHarnessSimulator bundle checks.
- Broad Swift tests, research-tool regressions, real-model experiments and physical-device acceptance were not run for this follow-up.

## Shared framework defaults and capacities

The shared-defaults migration ran on 2026-11-30 with Xcode 27.2 and Swift 6.4.2.

- All 24 selected Swift tests passed across two test targets. Coverage included result retry and expiry, native broadcast overflow and resident source snapshots, UI outstanding request admission and the control lane, AgentContext restoration and retention, and document capacity and persistence.
- `scripts/check.sh` passed its initial source and target checks and exited at the existing production model catalog gate. All eight independent Python engineering tests passed. Strict Swift formatting for the changed sources and `git diff --check` passed.
- `scripts/build-ios.sh` passed all five Simulator schemes and the MobileHarnessSimulator bundle checks.
- Broad Swift tests, research-tool regressions, real-model experiments and physical-device acceptance were not run for this migration.

## Independent limits with matching values

The ownership correction ran on 2026-11-30 with Xcode 27.2 and Swift 6.4.2.

- All 14 selected Swift tests passed. Coverage includes the 8 MiB envelope boundary and independent addressed cleanup reserve, the Camera default and endpoint range checks, and standalone lease admission at eight resources and rejection at nine.
- `scripts/check.sh` passed its initial source and target checks and exited at the existing production model catalog gate. All eight independent Python engineering tests passed. Strict Swift formatting for the changed sources and tests and `git diff --check` passed.
- `scripts/build-ios.sh` passed all five Simulator schemes and the MobileHarnessSimulator bundle checks.
- Broad Swift tests, research-tool regressions, real-model experiments and physical-device acceptance were not run for this correction.

## Scheduler admission capacity

The scheduler follow-up ran on 2026-11-30 with Xcode 27.2 and Swift 6.4.2.

- All eight selected Swift tests passed. They cover Channel reservation during preparation, in-progress preparation cancellation and shutdown, retained scopes, queued boundaries and the scheduled call limit.
- `scripts/check.sh` passed its initial source and target checks and exited at the existing production model catalog gate. All eight independent Python engineering tests passed. Strict Swift formatting for the changed sources and `git diff --check` passed.
- `scripts/build-ios.sh` passed all five Simulator schemes and the MobileHarnessSimulator bundle checks.
- Broad Swift tests, research-tool regressions, real-model experiments and physical-device acceptance were not run for this follow-up.
