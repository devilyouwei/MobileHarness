# Closing listening during a reply interruption

## Behavior

Closing listening ends the Assistant's post-interruption speech observation immediately. A deliberate stop produces no microphone recovery notice. A stop gesture still cancels the reply and joins execution cleanup. The `Speech.setListening` Action with `enabled=false` joins native capture cleanup while the original model turn, reply presentation and speech playback continue. Queued text remains eligible once any reply cleanup has settled.

A UI stop also interrupts an active model reply containing an ASR final admitted before stop delivery, even when generation began after the gesture. A later typed-only reply retains its time fence. A UI stop discards unfinished recognition and undispatched speech finals for the revoked capture. Queued typed inputs retain their order across closure and reopening.

## Implementation

- `SpeechPerceptionAgent.swift` reports each committed listening consent change by publishing speech.listening.policy.v1 through Gateway independently of subscriber availability. The snapshot includes the session, whether the host stop also cancels a reply, and the monotonic time of the policy commit. The time orders updates across suspension and perception recreation. Existing policy revisions still fence native updates.
- `AgentRuntime.swift` binds the resident roles to Gateway for the interaction session. The Assistant starts with listening consent disabled. Speech facts continue over their existing channels.
- `AssistantChatWorker.swift` gates post-interruption observation on current consent. Revocation cancels the watchdog, dismisses its recovery notice, clears the speech batch boundary and lets the queue drain through its existing barriers. For a host stop it records the eligible active reply ID before draining queued text. Subsequent cancellation uses that ID. A host stop skips observation even if new consent arrives before the cancellation runs. While consent remains valid, capture loss keeps a diagnostic. The watchdog can show one recovery notice per observation if VAD progress still stalls.
- `VoiceSessionCoordinator.swift` reports consent revocation before requesting host reply cancellation. An Action stop releases the microphone through capture-only teardown. The host cancellation path also suspends reply presentation and stops playback.
- `ApplicationControlDecisions.swift` keeps Assistant interruption-capture diagnostics in Runtime Issues. The Assistant's watchdog owns the corresponding notice.
- Update the speech listening and Assistant workflow READMEs, the SpeechPerception listening section, ApplicationControl runtime issue rules and the application architecture's interruption flow.

## Validation

Extend `InputDecisionTests.swift` for a stop before and during the speech observation, late consent updates after re-enable, queue release and recovery notice behavior. Verify both consent entry points in SpeechPerception tests. Run the engineering check and simulator builds. On a physical device, close listening during an active reply and during the observation window, wait more than 10 seconds and check for zero recovery notices. Repeat through the voice Action and after a quick restart. With consent still enabled, stall capture and verify a single recovery notice.

See the [validation record](../../validation/Listening-Stop-Interruption.md).

## Native output after listening stops

Closing listening through the Action must release microphone hardware before reporting completion. An active reply and later replies to already admitted inputs can play through an output-only session. Starting listening explicitly selects duplex capture again.

`PlatformKit/Audio/AppleAudioIO.swift` owns the change. Playback with no capture uses the `.playback` audio session and an engine with no input graph. A capture stop retires the input tap and voice-processing engine, then hands pending output buffers to the output-only engine. Keep at most the existing three scheduled buffers. Resume from the estimated audible player cursor and fence completions from the retired engine. Preserve the current pause and volume controls. An idle capture stop deactivates the session. A failed handoff stops the retired engine and reports the native failure through playback and the capture cleanup result.

`VoiceSessionCoordinator.swift` joins that cleanup and checks the native cleanup result before confirming an Action stop. Keep the existing Assistant admission and queue semantics. Add focused tests for the buffer handoff cursor beside the PlatformKit audio tests. Synchronize the Audio, PlatformKit, Speech and application architecture READMEs. Validate on iPhone with both pending TTS and already playing TTS and confirm the microphone indicator stays off until listening is explicitly restarted.
