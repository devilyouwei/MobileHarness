# Personal wake-name validation

## Model and recordings

On December 1, 2026, the Python runner used the CPU Core ML Zipformer encoder on an arm64 Mac. The model revision was `46d5bc5be5acf590afdb8349d89bb2533f01ce48`. The fixture contains 132 synthesized clips. Each of the English and Mandarin names has three enrollment recordings from one voice at different speaking rates. Seventy clips from other voices were used for development. Fifty-six clips from four further voices were held out. Cases cover the name alone, a name immediately followed by a command, confusable names, a partial name and unrelated speech. The input manifest, release hashes and per-case WAV hashes identify the run. [Fixture generator](../../experiments/decision/generate_wake_name_fixture.py) · [Runner](../../experiments/decision/evaluate_wake_name.py) · [Pinned release](../../experiments/decision/zipformer-coreml-model.json)

Each live encoder frame is compared with all three complete templates. The global threshold of 0.59 minimizes the development miss rate plus twice the development false-positive rate on a 0.01 grid. Enrollment separately requires similarity above 0.60 between takes. The stronger consistency check still needs evaluation on human retakes. [Development and held-out scores](../../experiments/decision/results/wake-name-encoder-heldout-cpu.json)

| Held-out name | Calls detected | Calls missed | Negative clips activated | Confusions |
| --- | ---: | ---: | ---: | --- |
| Jarvis | 6 of 8 | 2 | 4 of 20 | Jervis and Harvey |
| 贾维斯 | 6 of 8 | 2 | 4 of 20 | 贾维森 and 贾维 |

The four voices produced 8 false hits in 36.52 seconds of deliberately selected negative utterances. This corpus has too little ambient exposure to estimate false wakes per hour in use. For the five detected isolated calls, the first available matching packet arrived 25–144 ms after the estimated end of the name (median 62 ms). The endpoint estimate uses the last voiced sample above the enrollment energy floor. These are offline audio-timeline measurements. Microphone, scheduling, interruption and speaker playback latency require a separate device measurement. [Per-clip timing](../../experiments/decision/results/wake-name-encoder-timing-cpu.json)

The initial sandboxed run could not create the Core ML compilation directory. A pilot also included an acoustically equivalent Mandarin spelling as a negative example. The corrected corpus removed that labeling error and used separate development and held-out voices for the reported operating point. [Compilation failure](../../experiments/decision/results/wake-name-encoder-pilot.json) · [Pilot](../../experiments/decision/results/wake-name-encoder-pilot-cpu.json) · [Corrected pilot](../../experiments/decision/results/wake-name-encoder-corrected-cpu.json)

## Engineering and device evidence

- Twenty-one targeted Swift tests passed across the wake-name, Zipformer and audio-detection filters. A microphone fixture observed a wake before the endpoint and the same identity in the final. An active-reply fixture observed one interruption after duplicate deliveries. Other Swift fixtures cover three takes, failed retakes, cancellation, confirmed spelling, a new enrollment owner reading the stored profile, disabling and deletion. Assistant fixtures check stale generations and profile revisions, unauthorized origins, duplicate arrivals, final-before-keyword and keyword-before-final, the localized acknowledgment, command submission and the written name in the system prompt.
- The general check stopped at the production package allowlist in `scripts/checks/check-modelkit-boundaries.py`. The base revision contains the same allowlist and catalog. Running the non-real-time Swift phase separately also found an action-grants assertion and a spoken-stop Decision assertion. The four spoken-stop cases passed in the separate rerun. The action-grants assertion reproduced because its expected set omits the existing `UI.Island.setPresentation` action. The LiveRuntime suite passed.
- All five iOS Simulator schemes built and the app resource verifiers passed.
- Six offline release-runner and wake-alignment regressions passed with the experiment environment. The real-model measurements above use synthetic voices. Native interaction smoke testing could not start because CoreSimulator reported that its iOS 27.0 runtime path was missing.
- Physical-device acceptance is open. It requires human enrollment and independent speakers, conversation while the Assistant is playing, self-playback, unrelated speech and ambient audio long enough to measure a false-wake rate. Repeat with capture stopped and after reopening the app.

## Speech settings and editable interruption keywords

Seventeen targeted Swift tests passed. Coverage includes sustained capture after the start receipt, explicit stop and cleanup, saved bilingual edits, deleting all phrases, rejection of a removed keyword during an active reply, and switching or repeating a phrase without restarting the test. Four Zipformer release-tool regressions passed.

A CPU-only Mac replay at threshold 0.25 used two synthetic samples and two new pronunciations. The pinned model detected “暂停” spoken by Tingting and “hold on” spoken by Samantha once each. Each sample used a separate decoder. Repeated hits within one capture were covered by the engineering fixture. [Per-sample results](../../experiments/decision/results/interruption-keyword-edits-mac-smoke.json)

The iOS app build passed its packaged English and Simplified Chinese resource checks. The repository check stopped at the existing production model catalog allowlist. CoreSimulator rejected creation of a fresh iOS 27.0 device with `runtime path not found` before the native UI smoke test could launch. Live row animation, human speech and the microphone stop control still require interactive device acceptance.

## Wake-word editor and independent name actions

Fifteen targeted Swift tests passed after the editor changes. A fixture with 3,000 leading silent samples, 6,000 voiced samples and 1,500 trailing silent samples produced 11 template frames per take. Two identical ASR suggestions followed by a different third suggestion returned the third spelling on release. An over-limit hold and an incomplete replacement left the saved revision intact. Legacy profiles restored both switches from their former enabled flag. Assistant tests checked independent quiet wake and active-reply interruption, along with prompt identity when both switches were off. Two offline scoring regressions passed. These fixtures do not measure room noise or human pronunciation. No new real-model or physical-device acceptance run was performed for this change.

## Continuous VAD enrollment

The Swift enrollment fixture supplied continuous 16 kHz input to the segmentation policy, including three matching utterances and separate clipped, inconsistent and noisy candidates. Each failure removed its provisional arc and preserved the accepted take. An independent fixture cancelled a run, sent retired PCM and cleanup, completed three new takes, then reset before Save. The settings store remained empty. Other engineering coverage checks microphone cleanup, independent wake and interrupt switches, saved spelling and legacy restoration. The initial broad run exposed an asynchronous teardown race in the identity test. Its fixture now waits for the reply to settle before stopping the Agent.

The pinned Core ML encoder on a Mac compared all pairs of six synthetic English and Mandarin enrollment recordings. All six same-name pairs passed the two-direction 0.60 gate and all nine cross-name pairs were rejected. This isolated-clip replay checks pronunciation consistency. The animated controls, room noise and human repetitions still require interactive iPhone acceptance. [Pair scores and sample hashes](../../experiments/decision/results/wake-name-enrollment-consistency-cpu.json)

Fourteen targeted Swift tests and two offline scoring regressions passed. All five simulator build schemes passed. Packaged English and Simplified Chinese strings were verified. The repository-wide check stopped at its existing production model catalog assertion. The native UI smoke test could not create an iOS 27.0 simulator because CoreSimulator reported a missing runtime path.

## Recording control layout

A macOS SwiftUI rendering probe exercised the recording control extracted from the settings view with idle, microphone startup, recording and completed inputs. It measured the vertical centers of the button, status area and take count, plus total control height. Each measurement was identical across the four states for English and Simplified Chinese, at widths of 180 and 335 points and body font sizes of 17 and 27 points (32 renders). The iOS app compiled and its localization checks passed. The repository check stopped at the production model catalog assertion. This layout change had no physical-device, research-tool or model run.

## Isolated wake acknowledgment after interrupting playback

The Assistant fixture controls old reply cleanup and supplies separate or combined speech finals. It checks whether the saved clip is submitted to the Speech channel outside any model round, whether the post-interruption observation remains open at submission, and whether the ordinary reply is generated from the command. The fixture also exercises revoked consent and microphone replacement before cleanup.

Twenty-five Assistant Swift cases passed, including seven new wake-acknowledgment cases. Two Action scheduler tests also passed, covering same-channel serialization and independent channel progress. The repository check passed the initial boundary and documentation stage and stopped at the existing production model catalog assertion. Physical-device speech acceptance, research-tool regressions and new real-model runs were outside this verification.

`./scripts/build-ios.sh` passed all five simulator schemes and verified the packaged Agent resources, Live Activity and English and Simplified Chinese localizations.

## Internal wake playback Tool and shared output

Thirteen targeted Swift tests passed, including parameterized wake, cancellation and resource-contention scenarios. The Assistant fixture observed an independent fileID Tool Call after a separate name endpoint and ordinary model admission for a following command. In the execution transport fixture a paused speak Action rejected a direct wake request as busy and still accepted a volume change. The Gateway fixture returned the busy error to the internal caller, retained an empty global failure list, and accepted a fresh call after release. Scheduled playback resumed after a temporary holder released the resource and supported cancellation while waiting. These tests use controlled playback fixtures. They do not measure physical audio or real-model behavior.
