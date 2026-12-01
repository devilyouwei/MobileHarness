# Listening stop during interruption

Validation used Xcode 27.2 and Swift 6.4.2 on December 1, 2026. See the [behavior and implementation plan](../requirements/technical/Listening-Stop-Interruption.md).

## Engineering checks

The focused Swift run passed 17 cases across four tests. The fixtures covered gesture stop with an active reply, stopping during the continuation window, the listening Action's consent update, reopening before an earlier cancellation, rejection of stale consent, and release of queued text. The test waited for the production 10-second watchdog using synthetic capture events. One recovery notice appeared and closing listening dismissed it. Existing window, ASR settlement and capture replacement cases passed. ApplicationControl recorded the capture diagnostic without adding a generic Toast. A second run passed two existing consent revocation tests, and the built AppWorkflowTests bundle passed five additional capture recovery tests.

`./scripts/check.sh` passed the source and module-boundary stage, then exited at `Invalid production model catalog` before running Swift tests. The validation script expects an allowlist that omits `kokoro-82m`, `smart-turn` and `zipformer-kws`, all already present in the committed catalog. The focused Swift run, changed-file Swift format lint, diff whitespace check, plist lint and eight offline engineering Python checks passed independently.

## Simulator builds

`./scripts/build-ios.sh` passed all five schemes. The MobileHarnessSimulator build also verified bundled Agent and Skill resources, Actions translations, the embedded Live Activity extension and the app's English and Simplified Chinese localizations.

## Physical-device acceptance

Native UI and physical-device microphone acceptance remain pending. Start listening, close it while a reply is active or during the post-interruption window, and observe the home screen for at least 11 seconds. The expected result is zero microphone recovery notices and successful dispatch of subsequent text. Repeat with the voice stop Action and a quick re-enable. With consent retained, stall capture during a post-interruption wait and verify that the recovery notice appears once. Research-tool regressions and real-model experiments were not run.
