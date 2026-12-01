# Closing listening during a reply interruption

## Behavior

Closing listening ends the Assistant's post-interruption speech observation immediately. A deliberate stop produces no microphone recovery notice. A stop gesture still cancels the reply and joins execution cleanup. The `Speech.Listening.stopListening` Action preserves its caller's work and joins native capture cleanup. Queued text remains eligible once any reply cleanup has settled.

## Implementation

- `SpeechPerceptionAgent.swift` reports each committed listening consent change through an awaited, typed runtime callback before authorizing native listening changes. The snapshot includes the session, whether the host stop also cancels a reply, and the monotonic time of the policy commit. The time orders updates across suspension and perception recreation. Existing policy revisions still fence native updates.
- `AgentRuntime.swift` binds the resident perception callback to the Assistant for the interaction session. The Assistant starts with listening consent disabled. Speech facts continue over their existing channels.
- `AssistantChatWorker.swift` gates post-interruption observation on current consent. Revocation cancels the watchdog, dismisses its recovery notice, clears the speech batch boundary and lets the queue drain through its existing barriers. For a host stop it records the reply that was current at revocation as the only cancellation target, protecting queued text that becomes runnable when the wait ends. A host stop skips observation even if new consent arrives before the cancellation runs. While consent remains valid, capture loss keeps a diagnostic. The watchdog can show one recovery notice per observation if VAD progress still stalls.
- `VoiceSessionCoordinator.swift` reports consent revocation before requesting host reply cancellation. Capture teardown and reply cleanup remain independently owned.
- `ApplicationControlDecisions.swift` keeps Assistant interruption-capture diagnostics in Runtime Issues. The Assistant's watchdog owns the corresponding notice.
- Update the speech listening and Assistant workflow READMEs, the SpeechPerception listening section, ApplicationControl runtime issue rules and the application architecture's interruption flow.

## Validation

Extend `InputDecisionTests.swift` for a stop before and during the speech observation, late consent updates after re-enable, queue release and recovery notice behavior. Verify both consent entry points in SpeechPerception tests. Run the engineering check and simulator builds. On a physical device, close listening during an active reply and during the observation window, wait more than 10 seconds and check for zero recovery notices. Repeat through the voice Action and after a quick restart. With consent still enabled, stall capture and verify a single recovery notice.

See the [validation record](../../validation/Listening-Stop-Interruption.md).
