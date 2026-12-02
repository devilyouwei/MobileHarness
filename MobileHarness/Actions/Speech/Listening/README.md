# Speech listening

VoiceSessionCoordinator manages the native listening session across page changes. Actions starts and retires capture, and the perception role consumes the admitted PCM stream.

## Responsibilities and relationships

The listening endpoint owns permission checks, capture startup and retirement, playback admission and startup feedback. The injected perception role subscribes to raw PCM and owns its model graph. The Speech domain binds standard FunctionInput calls. Agents authorizes calls and Actions owns scheduling and resource arbitration. ActionsContainer retains the coordinator across page changes and joins native capture and playback cleanup before releasing shared audio.

| File | Responsibility |
| --- | --- |
| [ListeningActions.swift](ListeningActions.swift) | Validate inputs, invoke listening capabilities and return execution results. |
| [ListeningActivationFeedback.swift](ListeningActivationFeedback.swift) | Combine the actual results of activation feedback. |
| [VoiceNativeEffects.swift](VoiceNativeEffects.swift) | Play the startup cue, haptics and speech. |
| [VoiceOutputHandling.swift](../../Support/Contracts/VoiceOutputHandling.swift) | Declare the native speech endpoint and its independent presentation port. |
| [VoiceSessionConnections.swift](VoiceSessionConnections.swift) | Connect the upstream perception lifecycle and execution dependencies. |
| [VoiceSessionCoordinator.swift](VoiceSessionCoordinator.swift) | Manage permission, capture, playback admission and root cleanup. |

[Speech domain](../README.md) · [Actions module](../../README.md)

## Execution ownership and lifecycle

Before publishing isReady, VoiceSessionCoordinator.start prepares the wake cue PCM at gain 0.85 and prepares haptics. Failure propagates and triggers shutdown. Preparation runs at the root and uses neither recording permission nor active capture. prepareListening reuses the cache. A successful long press then starts feedback, lighting and capture.

FunctionContracts owns the voice output, presentation and perception interfaces. The coordinator checks the current session, generation and native resources. The injected host supplies Agent cancellation policy.

## Starting and stopping listening

SpeechModule binds startListening and stopListening as Actions. Validation also supports preflight. VoiceSessionCoordinator.setListening verifies root session, startup and settings, then applies the authoritative enabled, paused and revision values from VoicePerceptionHandling.setListening. Revisions reject late snapshots.

stopListening revokes perception permission, stops playback, invalidates the capture generation and gates the microphone. Completion joins cleanupTask, including prior cleanup and closeCapture. This Action leaves its caller's business task running. Host stops report revocation before requesting cancellation of the reply current at revocation. System audio interruptions retire capture while preserving the reply. Capture can resume only with valid permission and an explicit user start. Explicit stop restores the stopped status even if already stopped. Internal shutdown retains failure diagnostics.

## Recording hold

beginVideoAudio retains the existing voice generation, blocks listening start/resume and new speech/cue playback, joins microphone.setEnabled(false), then joins full AudioInputOutput.stop and checks cleanupFailure before allowing native recording. Stopping input samples alone does not release the shared native voice owner. The handoff does not cancel the current reply, so a voice-originated recording Action cannot wait for itself. A cancelled pause still joins native cleanup; cleanup failure prevents recording admission. It does not erase user listening intent. endVideoAudio releases the hold and resumes only if the caller remains foreground, the same non-nil generation is current, readiness remains valid, settings are unchanged and reply/playback barriers allow it. User-off, shutdown or background cannot be undone by a late recording completion. A voice owner bound during an existing recording inherits a hold without inventing earlier listening intent. Full stop closes the old native event subscription; actual listening resume binds a new subscription after microphone admission. Cancelled event observers cannot stop the resumed generation. Native microphone ownership is independently enforced by PlatformKit.

Full-duplex operation requires confirmed echo cancellation. A limited route pauses recognition on playback admission and resumes it after the final playback drains or cancellation cleanup finishes. Resume checks user intent, capture generation and recording and playback holds. Perception admits the next utterance after recognition.

Playback completion and listening resumption preserve both captions. A new utterance and all its partial and final transcripts affect only the user caption. Assistant transfers reply caption ownership when it dispatches a request for the next user turn. The model request owns its eye animation independently of every audio callback. See [conversation presentation](../../UI/Conversation/README.md).

SpeechListening logs policy revisions, enabled and paused states, playback counts, capture presence, resume entry, return, commit and cancellation boundaries. Public logs contain state and counts. Content stays private. Resume success requires the applied state.

## Playback presentation

VoiceNativeEffects reports activeChanged at the first valid PCM and at drain or failure cleanup. VoiceSessionCoordinator forwards audioID and logical activity through VoiceSessionConnections to Assistant's speech capability. The player owns, cancels and joins the spectrum worker. It updates and clears the UI display through its dedicated port. Listening activation joins actual cue, haptic and capture admission results. The six cue values and their durations are defined by [UI feedback](../../UI/Feedback/README.md).

<a id="采集故障隔离与受限恢复"></a>

## Capture fault isolation and recovery

Ordinary Action failures return to the caller. Native PCM termination, audio events and media resets retire damaged audio through captureFault while retaining the reply and the user's listening intent. They do not publish an explicit listening stop or captureEnded. An unavailable microphone clears active capture presentation and displays the fault.

VoiceCaptureRecovery has one worker and one coalesced latest fault. A restart prohibition persists for that generation. Each explicit start permits at most one rebuild. Recovery cancels and joins event consumption, microphone, playback and native shutdown, checks cleanupFailure, then opens capture through existing reply and recording barriers. The native recovery deadline is ten seconds and cancellation joins cleanup. The first admitted frame confirms recovery. A further fault or failed rebuild retires capture and reports it. System interruption, route changes and interrupted PCM prohibit an automatic restart even after a later reset.

Recovery waits for actual playback or recording resource release. Explicit startListening or a fresh listening session renews the budget. User stop, settings changes and shutdown revoke and join the root-owned worker.

Conversation requests set preferSpatial to false. startInput uses supportsFullDuplex from the actual capture generation. The page distinguishes system echo cancellation, voice-processing cancellation and limited routes. PlatformKit confirms voice processing for both handset and Bluetooth. Full-duplex playback permits VAD, ASR and interruption. Limited backends retain half-duplex admission and drain barriers. Native and endpoint latency are independent of Decision.

## Playback timing

VoiceNativeEffects publishes playbackChanged(executionID, active, time) from the first scheduled PCM block in AudioInputOutput.playStream. VoiceSessionCoordinator registers a controller for each speak and registers the execution, optional cache ID, session and input before scheduling. Gateway routes ActionControl by executionID. Speech.Playback.setVolume accepts volume and applies the latest gain to current and subsequent speech. Pause retains logical playback identity and the audio lease. PlatformKit tracks actual audible intervals. Cleanup joins the start notification and reports the terminal outcome.
