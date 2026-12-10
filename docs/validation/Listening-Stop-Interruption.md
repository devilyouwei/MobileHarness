# Listening stop during interruption

Validation used Xcode 27.2 and Swift 6.4.2 on December 1, 2026. See the [behavior and implementation plan](../requirements/technical/Listening-Stop-Interruption.md).

## Engineering checks

The focused Swift run passed 17 cases across four tests. The fixtures covered gesture stop with an active reply, stopping during the continuation window, the listening Action's consent update, reopening before an earlier cancellation, rejection of stale consent, and release of queued text. The test waited for the production 10-second watchdog using synthetic capture events. One recovery notice appeared and closing listening dismissed it. Existing window, ASR settlement and capture replacement cases passed. ApplicationControl recorded the capture diagnostic without adding a generic Toast. A second run passed two existing consent revocation tests, and the built AppWorkflowTests bundle passed five additional capture recovery tests.

`./scripts/check.sh` passed the source and module-boundary stage, then exited at `Invalid production model catalog` before running Swift tests. The validation script expects an allowlist that omits `kokoro-82m`, `smart-turn` and `zipformer-kws`, all already present in the committed catalog. The focused Swift run, changed-file Swift format lint, diff whitespace check, plist lint and eight offline engineering Python checks passed independently.

## Simulator builds

`./scripts/build-ios.sh` passed all five schemes. The MobileHarnessSimulator build also verified bundled Agent and Skill resources, Actions translations, the embedded Live Activity extension and the app's English and Simplified Chinese localizations.

## Action stop during an active reply

Three focused tests passed. The Assistant test covered seven interruption scenarios. In the Action-stop case a fixture model held the original request open while Assistant received the listening policy change and capture closure. After release, the same work record reached completion and queued text ran. All five iOS Simulator schemes built. The full engineering check reported 13 issues across five parallel tests. All five passed on a separate serial run. Native playback continuity on a physical device has not been verified.

## Recognition revocation and late finals

A blocked ASR fixture completed after a listening stop and immediate re-enable without publishing its final. The seven Assistant listening scenarios passed, including cancellation of queued speech during the onset wait, rejection of a late final after reopening, and continued admission of queued keyboard input. Five simulator schemes built. The parallel engineering suite reported 29 issues in ten tests. All ten passed on a serial rerun. These checks used fixtures.

## Delayed UI stop after ASR dispatch

The delayed-stop fixture captures the gesture time, submits a final transcript and waits for the model request to start before delivering the stop publication. The blocked request retires and queued keyboard input proceeds. All eight listening scenarios and the blocked-ASR reopening case passed serially. The concurrent engineering run reported failures, including the full-duplex interruption test, which passed on an isolated rerun. Physical-device acceptance remains pending.

## Physical-device acceptance

Native UI and physical-device microphone acceptance remain pending. Start listening, close it while a reply is active or during the post-interruption window, and observe the home screen for at least 11 seconds. The expected result is zero microphone recovery notices and successful dispatch of subsequent text. Repeat with the voice stop Action and a quick re-enable. With consent retained, stall capture during a post-interruption wait and verify that the recovery notice appears once. Research-tool regressions and real-model experiments were not run.

## Output-only playback after Action stop (2026-12-10)

| Check | Result |
| --- | --- |
| Playback cursor and listening consent | Passed. Five cursor cases covered a pending buffer, output latency, partial playback and a drained buffer. Eight listening consent scenarios passed with fixtures. |
| Full engineering checks | The parallel phase of `./scripts/check.sh` failed in `gatewaySendTimeoutCancelsReceiverAndReleasesCapacity`, `speechRecognitionFailureReportsAndNextUtteranceStillPublishes`, `cancellationPersistsReceivedTextBeforeStoppingProducer` and `twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs`. Each passed when rerun individually. The serial runtime phase passed all 223 tests. |
| iOS builds | The signed device build, all five simulator schemes and packaged resource verification passed. |
| Native UI and microphone acceptance | Not run. On iPhone, issue the stop Action before TTS starts and again during active TTS. Verify that the privacy indicator goes out, subsequent replies to already admitted input play without relighting it, and explicitly starting listening restores capture. |
| Research runner and real-model experiments | Not run. |
