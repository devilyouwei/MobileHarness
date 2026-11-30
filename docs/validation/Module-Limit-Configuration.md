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
