# Assistant wake name and spoken interruption

## Enrollment and identity

Speech settings owns a wake-name entry beside the Zipformer keyword settings. One tap starts continuous capture. The configured VAD separates three utterances on pauses. Show microphone startup inside the circular button, then switch to the recording-colored stop icon when the microphone is ready. Keep the button, status and take count in the same positions through startup, recording and completion. The checkmark and completed count communicate success. Use a speech-reactive halo during capture. An endpoint provisionally fills its arc. Failed quality or cross-take consistency checks roll back that arc and keep listening. Three accepted takes stop capture and show a checkmark. Tapping during recording cancels the entire run. Tapping the checkmark clears the draft and returns to idle, and a separate tap starts another run. Enrollment holds the diagnostic microphone lease and keeps its audio out of the conversation. After each accepted take show its own ASR result in a large editable name field. Preserve typed text when recognition returns no suggestion. The user may correct the suggestion or type the name if recognition fails.

Save the confirmed text, three acoustic templates, feature/model version and separate wake and interrupt preferences together. Preserve the previous profile on failure or cancellation. Release enrollment audio when done. Editing the spelling updates the displayed name and the Assistant's identity in subsequent requests. Re-enroll to change the sound. Disabling detection preserves the name. Deletion clears the profile. Restore the saved profile on startup and request re-enrollment for incompatible features.

## Matching and response

Reuse the 16 kHz microphone preprocessing and streaming Zipformer encoder. Compare normalized frames against the three templates with subsequence dynamic time warping. Calibrate the maximum over the three templates with independent recordings. Evaluate near names, partial names, unrelated speech and different speakers saying the same name. Inference needs no ASR final or keyword decoder to recognize the name, including when a command follows it immediately.

Publish a match with capture generation, utterance, profile version and audio interval. The Assistant validates these against the active session. At admission, independently check permission to open the listening gate and permission to interrupt the reply active at the match. Both default on. A legacy profile inherits its previous enablement for both. With both off, inject the written name into the prompt and skip acoustic matching. Keep the existing semantic quiet exit. Deduplicate acoustic matches, quiet judgments and interruption decisions. Keep listening for the rest of the utterance while old reply work drains. An isolated name gets a brief localized acknowledgment once its endpoint and any prior interruption cleanup settle. A name followed by a request submits that request once. Actual capture availability determines whether detection can run during playback.

The UI change belongs to Settings/WakeNameSettings and the Diagnostics request values. SpeechPerception/WakeNameProfile returns each take’s transcript and migrates stored flags. AgentRuntime supplies the identity and both permissions to Assistant/Input and Workflow. Verify legacy decoding, independent controls, per-take text and cancelled replacement. AudioDetectionAgentSession binds the selected VoiceActivitySegmenter and its short endpoint to one enrollment run. WakeNameProfile buffers at most four seconds per utterance and up to three outstanding candidates for ordered validation while capture continues. UI Diagnostics returns bounded progress snapshots with accepted and pending counts, VAD speech activity and per-take feedback. Run IDs isolate cancellation, late audio and validation. ApplicationControl and SpeechExecutionEndpoint acknowledge the first microphone frame and retain the native scope through completion, cancellation, or device failure. Pauses between takes have no session countdown. Update the Settings, Diagnostics and SpeechPerception guides. Exercise continuous repeats, failed samples, rollback, cancellation and save-only persistence.

## Implementation and evidence

- First measure the proposed matcher against the pinned encoder in the existing Decision experiments. Measure misses, false wakes per hour and end-of-name latency separately. Compare enrollment consistency against runtime thresholds.
- ModelKit Speech/KWS owns the encoder interface and acoustic representation. SpeechPerception owns enrollment features, live matching and publication. Assistant Input owns admission, interruption and acknowledgment. Assistant Workflow consumes the written identity.
- UI Settings owns the enrollment draft and presentation. Actions coordinates capture and settings commands. Storage persists the confirmed version atomically. Update the owning READMEs and the overall speech flow as the implementation lands.
- Exercise restarts, cancelled retakes, model changes, duplicate and late events, both ASR arrival orders, self-playback and microphone shutdown. Run engineering checks and iOS builds. Report real-model, native UI and physical-device evidence separately.

[Listening contract](../../../MobileHarness/Agents/Assistant/Input/README.md#listening-and-quiet) · [Speech settings](../../../MobileHarness/UI/Settings/README.md)

## Speech settings and interruption keyword management

Speech settings presents sound source localization as a start/stop diagnostic and explains onset confirmation separately from the VAD probability threshold. A saved wake word opens with editable spelling and two switches. Re-recording starts a separate three-take draft. Saving commits it atomically and cancellation discards it. An interruption-keywords sheet displays one editable multilingual list, persists each mutation and tests the selected Zipformer model until stopped. Each acoustic hit briefly emphasizes the matching row, including repeated hits.

UI Settings and Diagnostics own the sheet, controls and localized text. SpeechPerception's keyword lexicon owns default pronunciations, Mandarin and English text conversion and a settings document in Storage. ApplicationControl routes list operations. The diagnostic and conversational detectors read the same vocabulary, and Assistant rechecks the authorized phrase before interrupting. An empty saved list disables interruption keywords. Actions' audio detection presentation owns the active capture after a bounded startup request returns. Page exit, explicit stop, role shutdown and native failure terminate capture and release the microphone. Update the speech, diagnostics and settings guides and verify repeat hits, saved edits and cancellation.

## Isolated interruption keywords

SpeechPerception carries the matched keyword on the final recognition for the same VAD utterance. Assistant Input consumes a final consisting only of an admitted interruption keyword as a control. A longer final retains its complete transcript, and a subsequent utterance is independent.

## Automatic quiet mode

Assistant exposes speaking as its Boolean conversation gate. Restore old listening values and their wake agreements. The ASR input instructions distinguish speech addressed to someone else from recordings that are both unrelated and unintelligible in context. The speaking control counts only the latter toward quiet mode after five consecutive utterances. Any other user input resets the count. Separately, continuously captured PCM without recognizable speech enters quiet after 60 seconds by default. Count active capture windows, reset on recognized speech and reawakening, and leave microphone capture available. The wake-word editor configures this preference independently of enrollment. Assistant owns the state transition and SpeechPerception supplies capture progress.

The semantic interruption Decision uses neutral input attribution and requires clear intent to stop the current reply immediately. Both language templates default to false for ambiguous speech and ordinary follow-ups.

### Wake for a Writer report

A report or question from a tracked Writer delegation in the current conversation reopens speaking through the host wake transition, including after capture inactivity. Full-duplex Assistant admits the original peer text once and answers with the result, blocker or question. Half-duplex presentation wakes when an eligible notice reaches playback. An internal input receipt, duplicate, superseded notice or report from another conversation does not wake the current conversation. Report wake uses no acoustic match, isolated-name acknowledgment or interruption. The normal inactivity timeout resumes after wake.

A reply to a Writer report owns visible captions as well as speech. For an untagged report, use the validated event ID and sequence as the reply turn. Preserve the identity of an already tagged full-duplex input. A direct notice begins its own event turn and sends the spoken notice through the same speech and caption mapping. Exercise both modes against the presentation acceptance rules.

Assistant Workflow owns report validation and dispatch in `AssistantChatPeerEvents.swift`; Assistant Input owns the shared speaking transition. The localized Assistant instructions cover how to relay outcomes. Exercise an inactivity timeout followed by a report, a stale origin, and duplicate delivery with the listening-mode fixtures.

## Confirmed interruption feedback

The next user message contains only the actual inputs in its batch. The interrupted assistant reply carries its existing system marker in conversation history.

Assistant Workflow publishes one foreground interruption notice after reply generation joins and Action cleanup succeeds. The execution session presents the same three-second notice for every accepted interruption source. An idle wake, stale match or failed cleanup produces no success notice. The Assistant workflow guide owns this completion contract.

## Isolated call playback

The wake-word editor saves a localized or customized reply text and a persistent fileID. Generate a mono Float32 WAV at save time through the configured synthesizer, publish it under Resources/Audio in application support, then revision-check the profile commit. Keep the prior profile on failure. Storage owns the file namespace, SpeechPerception enrollment coordinates the profile write, and Assistant selects the saved response for an isolated call. Speech.Playback.speak accepts exactly one of fileID or audioID. Both sources share native playback controls and execution-scoped feedback. Legacy profiles retain their acoustic settings and acquire a reply on the next save. The settings, speech playback and Assistant output guides own these interfaces.

### Wake acknowledgment after interrupting a reply

A wake name can interrupt an active reply immediately. A speech endpoint that confirms the name was spoken on its own triggers the saved acknowledgment once. Speech after that endpoint remains eligible for ordinary admission even when it starts inside the existing post-interruption window. A name and command in the same utterance go through ordinary admission without the clip. If interruption cleanup is still running, the clip waits for that cleanup alone. Listening revocation, session close and capture retirement discard a pending clip.

`AssistantChatInput.swift` classifies speech finals. `AssistantChatWorker.swift` keeps at most one clip during interruption cleanup and issues a round-independent internal `Speech.Playback.speak(fileID)` Tool Call. The same function serves scheduled reply audio. PlaybackActions declares exclusive speech output and ActionsBusinessAssembly registers it. Direct calls fail immediately on contention. Only a busy wake receipt is ignored by AssistantExecutionSession. Scheduled playback retains its channel position until the holder releases the output. ResourceCoordinator owns cancellable occupancy waits for opted-in scheduled resources. Verify both contention directions, cancellation, gain changes and wake endpoint handling. Update the Shell, Assistant and speech playback guides.

## Delivery and remaining acceptance

Speech settings, enrollment, the persisted text and acoustic templates, Assistant identity and in-conversation interruption are implemented. The [validation report](../../validation/Assistant-Wake-Name.md) records automated coverage, model calibration and held-out errors. Acoustic quality in ordinary speech, self-playback, room noise and human speakers on iPhone remains an open acceptance item.

## Acoustic design references

Three recordings are the initial enrollment budget. The candidate matcher compares the full name with a rolling input sequence using cosine frame cost and duration-constrained alignment. Select the operating point using disjoint development and evaluation speakers and background recordings. [Sensory enrollment](https://doc.sensory.com/tnl/7.9/getting-started/#wake-word-enrollment) · [DONUT](https://openreview.net/pdf?id=SkMRja6ssQ) · [Jarvis](https://github.com/LokalOptima/jarvis) · [False-trigger evaluation](https://machinelearning.apple.com/research/hey-siri)
