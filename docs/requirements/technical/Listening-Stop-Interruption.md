# Closing listening during a reply interruption

## Behavior

Closing listening ends the Assistant's post-interruption speech observation immediately. A deliberate stop produces no microphone recovery notice. A stop gesture still cancels the reply and joins execution cleanup. The `Speech.setListening` Action with `enabled=false` joins native capture cleanup while the original model turn, reply presentation and speech playback continue. Queued text remains eligible once any reply cleanup has settled.

A UI stop also interrupts an active model reply containing an ASR final admitted before stop delivery, even when generation began after the gesture. A later typed-only reply retains its time fence. A UI stop discards unfinished recognition and undispatched speech finals for the revoked capture. Queued typed inputs retain their order across closure and reopening.

## Implementation

### Speech execution and storage ownership

Move reply synthesis, validation, the bounded preparation queue, PCM handles and playback under Actions/Tree/Speech/Playback. Speech owns a session shared by text preparation and ordered playback. The Assistant adapter submits text with its session and input identity and projects presentation. Keep the scheduled handle and saved-file contract for existing calls and allow the next sentence to synthesize while the previous one drains. Stop, partial startup and interruption must cancel and join the matching producer and reader. ModelKit owns model loading and release.

Move recognition turns, segmentation, endpoint checks, PCM preparation and keyword inference under Speech/Detection. SpeechPerception consumes typed results, owns consent and publishes authenticated observations. Keep Gateway, AgentInput and private conversation state outside Actions. SpeechAssembly binds synthesis to VoiceSessionCoordinator. App forwards the reply-session factory through the voice lifecycle port. AgentContainer supplies the Actions failure sink, and VoiceInteractionSession passes the returned session to the adapter and player. Remove StorageCache, unused image and byte stores and their diagnostics from the package, project and composition. Retain the database operation gate in Storage Support. Update the architecture, Speech, Agents, App, Storage and test guides and boundary checks.

Use Speech-specific actors for PCM handles and streams. Remove unused generic expiry timers and namespaces. Keep a bounded history of terminal errors for late readers and match cancellation by source, session and input. Route failures through the injected reporting port. Wake-name enrollment and keyword diagnostics call the same Speech execution helpers.

Clean up the migration by removing unused StorageCore imports, cache-only StorageError cases and their classifier branches. Keep the common foundation failure codes and the in-memory repository and file implementations used by callers. In SpeechSynthesisQueue and AssistantSpeechOutput keep one playback registration interface with explicit execution, handle, session and input. Exercise it through VoiceTests and SpeechPlaybackTests. Keep keyword settings in SpeechKeywordLexicon.swift and update the Xcode reference. Check the retired targets and speech dependencies in the repository boundary script. Align the Storage contracts, Speech, role and fixture guides.

Exercise ordering, overlap, stale ownership, cancellation, capacity, capture replacement and model failures with fixtures. Run engineering checks and simulator builds. Measure audible latency, memory pressure and duplex behavior separately on a device.

### Listening updates

- For Agents review 08, `SpeechPerceptionAgent.swift` derives a local `ProcessingContext` for each current `Speech.update` after policy publication. Give the Tool a fresh request ID, the interaction session, the originating generation and root, and the originating request as its parent. Keep the policy revision in the Tool arguments. `Output/SpeechSignalPublication.swift` accepts that context directly and preserves task scope for input-backed outputs. `Input/SpeechInputAdmission.swift` passes the UI press context directly to `Speech.prepare`. Document both paths in the SpeechPerception README and cover correlation and stale capture ends in VoiceTests and its test guide.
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
