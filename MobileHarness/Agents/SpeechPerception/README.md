# Speech capture and recognition

A committed listening change publishes speech.listening.policy.v1 on Gateway with its originating monotonic time. Capture applies the policy independently of subscribers and reports local publication failures.

UI listening revocation fences the active recognition generation before policy publication and microphone cleanup. Late previews, completed ASR text and failure finals for that generation are discarded.

SpeechPerception consumes the native PCM stream for the active listening session. The role owns consent, capture generation, segmentation and recognition. Actions operates the capture device and presents effects. ModelKit provides VAD, optional endpoint confirmation, optional enhancement, keyword detection and ASR.

[Resources/SpeechPerception.bundle](Resources/SpeechPerception.bundle/) contains the role configuration, descriptions and bundled keyword vocabulary. [Input](Input/) admits microphone frames and listening signals. [Workflow](Workflow/) owns segmentation, keyword detection and recognition. [Output](Output/) publishes speech and sound-source signals.

```mermaid
flowchart LR
    PCM["Capture generation and PCM"] --> Select["Select channel and resample"]
    Select --> VAD["Detect onset and track speech"]
    Select --> KWS["Streaming keyword detector"]
    VAD --> End["Confirm utterance boundary"]
    End --> ASR["Recognize admitted utterance"]
    ASR --> Event["Publish final transcript"]
    KWS --> Hit["Publish matched keyword and timing"]
```

<a id="播放状态与连续接纳"></a>

<a id="聆听模式-listening"></a>

## Recognition notices

A failure of one utterance's recognition is classified by [SpeechRecognitionNotice](Workflow/SpeechRecognitionNotice.swift), following wrapped underlying errors. `SFSpeechErrorDomain` 1 (internal service error, reported as `RecogRejected` for an unusable utterance) and the legacy `kAFAssistantErrorDomain` 1110 (no speech) and 203 (retry) mean "did not catch that"; `SFSpeechErrorDomain` 2 means the audio could not be read, which the notice presents as unclear audio or background noise; `SFSpeechErrorDomain` 12 is a timeout. For a notice the role publishes the empty final without `failure`, so Assistant ends the turn without an error, then shows the localized text from `Notices.json` with `UI.Toast.show` and a transient `confused` face with `Expression.express`. It emits no `agent.error`, and listening continues. Every other failure keeps the error path: the final carries `failure` and the role reports `agent.error`.

## Capture admission and playback

One capture consumer owns ordered samples. A replacement capture invalidates the previous generation. Speech onset uses measured voice activity and the configured onset window. During playback the role uses native playback intervals and capture timestamps to select the applicable onset policy. The short endpoint uses actual playback state. A final utterance passes the level gate before recognition. Clearing captions and publishing final text are separate presentation and communication operations.

<a id="流式关键词探测"></a>

## Streaming keyword detection

The live keyword detector uses the saved interruption lexicon and threshold. A hit carries the recognized keyword and timing evidence to Assistant, which decides whether to interrupt. Source localization and detection diagnostics consume their own measurements. Role stop withdraws subscriptions and joins session work.

`VoiceActivitySegmenter` validates contiguous scores over 16 kHz mono Float32: at most 16000 samples per frame, 32000 pending samples and 64 scores per process call. Default probability threshold is 0.65, valid 0.05…0.95. Overlap rejects inputBusy; failure closes/cancels the VAD session and clears damaged state.

`SpeechBoundaryPolicy` uses sample counts: configurable onset 1…16 windows of 512 samples (default 8 / 256 ms), pre-roll budget max(4096, onset windows × 512), endpoint padding 3072 (192 ms), and model-sized segment 192000 (12 s). Consecutive windows below the combined VAD and continuation-level gate determine the endpoint. Native playback at the PCM capture time uses 16 windows (512 ms); the ordinary endpoint uses 25 windows (800 ms). Silence is held back, then preserved in full if speech resumes; only endpoint padding is forwarded at utterance end. Prefix/suffix operations preserve whole frames, so padding is quantized to VAD windows. Maximum-duration boundaries keep speaking/hysteresis and stable utterance identity; there is no sixty-second complete-turn cutoff. Finish includes pending speaking tail and an explicit inputFinished event. An utterance reset clears segmentation and retains the current capture calibration.

| Contract / function | Payload and semantics |
| --- | --- |
| user.input.speech.v1（partial） | Latest transcript preview ≤16 KiB encoded, two-second validity |
| user.input.speech.v1（final） | Nonempty final text ≤4096 UTF-8 bytes; published once per nonempty turn, with lifecycle-owned completion |
| sound.source | Native direction/quality/RMS and active/inactive/uncertain/unavailable; ≤10 Hz and 500 ms freshness |
| UI.Caption.setTranscript / finishTranscript | Internal completion-only calls; final text precedes sealing, including explicit empty result |
| UI.VoiceState.setVoiceState | Internal hearing/processing/listening display, no device control |
| UI.Toast.show / Expression.express | Internal calls for a recognition notice: the localized "say it again" text and the transient `confused` emotion |
| Speech.update | Independent internal Tool that applies the resident producer's listening policy to the root recording session |

Consent applies to the current interaction session. Revocation or pause advances the admission epoch. The role revalidates the UI generation after asynchronous admission. The native host revokes consent through `stopListening(sessionID:)`. The public listening Actions update the same policy through `setListening(enabled:sessionID:)` and receive its monotonic revision. SpeechPerception submits the committed snapshot for best-effort publication before emitting or returning the native policy. The snapshot includes its commit time and whether the host stop intends to cancel the current reply. The execution owner applies the policy and joins native completion.

SoundSourceEstimator retains scalar statistics for one 100 ms native-rate window (fractional rate rounding permits at most 101 ms). Correlate W with Y/Z/X: captured-field X front, Y left, Z up; azimuth/elevation are radians. RMS threshold is −50 dBFS and correlation quality threshold 0.6, a heuristic rather than probability. Quiet windows clear direction immediately and become inactive after 200 ms. No distance, identity, robot-frame or camera-mirror mapping is inferred.

Mono publishes unavailable once per format/listening epoch and still supports ASR. Format/resume resets DSP; reply pause clears FOA direction. One publisher and one latest pending sound observation retain 500 ms window-end freshness. The publisher saves observation evidence before submitting it and reports persistence failure. No subscribers is allowed loss. Stop joins publisher and processing without self-joining a failure path.

## App-owned diagnostic transport

AudioDetectionAgentSession borrows one isolated observation session through GatewayObservationAccess supplied by AgentRuntime. It creates only its diagnostic SpeechPerception actor and output pump; GatewayContainer creates and retains the communication facilities. Diagnostic capture remains owned by Actions. Root admission and stop include the borrowed session; release does not stop normal voice registration or the application Gateway. The session has observation-only catalogs, reports acquisition/cleanup failures explicitly and never invokes business functions.

## Execution ownership and lifecycle

AudioDetectionAgentSession also declares the neutral connection and observation types. Actions owns native detection and voice sessions. [VoiceInteractionSession](VoiceInteractionSession.swift) owns preparation, startup and joined cleanup. [VoiceInteractionBindings](VoiceInteractionBindings.swift) connects that session to perception, synthesis and its scoped audio cache. SpectrumPresenting is a neutral UUID-based port.

## Passive container state

stateSnapshot projects local installation/closure and existing work or Agent lifecycle/queue counters directly from memory. Reading starts no role, persistence restoration or inference. Initialization remains in the existing owner lifecycle. The root catalog binds independent readers without sampling roles or maintaining another mutable role-state registry.

SpeechPerceptionContainer.presentation returns one complete SpeechSessionPresentation for an installed interaction. It includes typed conversation/activity/detection state, request interfaces and diagnostics; App does not combine optional child fields. Identity remains stable for that interaction. Stop invalidates the debug validation entry and releases the projection after joining shutdown; stale validation requests fail explicitly.

Speech detection preferences are injected through a throwing read-only closure and snapshotted before VAD session creation. The capture keeps the same base settings; `SpeechOnsetPolicy` derives each window's gates: playback adds 0.15 to the onset probability and two onset windows, capped at 0.95/16, while confirmed speech uses the base probability and continuation level for continuation/endpoint detection. No per-packet persistence reads occur. When a new utterance begins, the `SpeechOnset` log category records playback state, onset probability/threshold/window count, the window level, applicable level gates and noise floor in dBFS, and the duplex route — numbers only, no audio or text — as the evidence needed to analyze false triggers on device. The Voice Processing graph and optional denoiser filter PCM before the admission checks. An enabled denoiser failure uses the perception recovery path.

## Optional speech enhancement

`SpeechPCMPreparation` owns capture-scoped resamplers and an optional `WindowedSpeechEnhancement` supplied through the ModelKit speech port. StartInput snapshots the durable denoising preference. Native VPIO echo processing remains in PlatformKit; mono/W audio then goes through 48 kHz conversion, optional denoising, 16 kHz conversion and the existing shared VAD/ASR path. Native spatial measurements remain unchanged. The same route applies to AirPods and phone capture. Prepared PCM uses original capture time to select playback-dependent onset thresholds.

```mermaid
flowchart LR
 Capture[PlatformKit VPIO PCM] --> Mono[Mono/W selection]
 Mono --> Enabled{Denoising enabled}
 Enabled -->|yes| Up[48 kHz conversion]
 Up --> Window[ModelKit windowed enhancement]
 Window --> Down[16 kHz conversion]
 Enabled -->|no| Down
 Down --> VAD[Segmentation]
 VAD --> ASR[Current recognition turn]
```

Each native input is processed inline; there is no second native FIFO. The window adapter adds 400 ms initial buffering and has no recurrent-state/real-time equivalence claim. On full utterance completion with confirmed onset, utterance completion clears preprocessing context/lookahead along with segmentation; maximum-duration model chunks preserve the same utterance. Subsequent prepared packets resolve the current turn. Explicit discard, failed recognition recovery, new capture generation or changed native format resets all preprocessing buffers and timestamps. Enhanced PCM errors use the existing visible perception failure/recovery path; an enabled failing model never silently forwards original audio. Settings changes take effect on the next capture subscription; model removal joins listening cleanup before releasing model resources.

The six default phrases and acoustic labels come from [ZipformerKeywords.json](Resources/SpeechPerception.bundle/ZipformerKeywords.json). User edits, including an empty list, persist in `settings/interruption-keywords.json`. Localization of the interface does not filter the list. Custom Mandarin text uses tone-marked initials and finals. English words use the first pronunciation from [CMUdict revision 7479086](https://github.com/cmusphinx/cmudict/tree/74790861f652b15e4ac49015a90074ad62a27690), distributed under the [bundled license](Resources/SpeechPerception.bundle/CMUdict-LICENSE.txt). Both use the [260 non-reserved symbols](Resources/SpeechPerception.bundle/ZipformerSymbols.txt) from the pinned Zipformer model vocabulary. Unsupported pronunciations and duplicate pronunciations fail before saving.

The test snapshots the saved lexicon and confidence threshold and feeds preprocessed 16 kHz PCM to a dedicated decoder. Each hit reports the phrase and its silent-tail measurement. The next voiced packet starts a fresh decoder so the same or a different word can match within the same capture. A 600 ms quiet gap also resets the decoder with up to 100 ms of preroll. Diagnostic capture never publishes Assistant interruption signals. Conversational spotting uses the saved phrases and retains its own confirmed-onset and silent-tail gates.

## Personal wake name

[WakeNameEnrollment](Workflow/WakeNameProfile.swift) receives 16 kHz mono utterances from a capture-scoped VoiceActivitySegmenter using the selected VAD and configured onset and probability thresholds. Sixteen consecutive quiet 32 ms windows end a repetition. The capture owner reports VAD activity separately while one ordered worker validates candidates. Accepted and pending samples occupy up to three slots. Once all slots are occupied, extra utterances are ignored until a rejection opens a slot. Each candidate holds up to 64,000 samples. Checks cover duration, clipping, dynamic range, peak power against endpoint background power (minimum ratio 8) and bidirectional feature alignment against every earlier accepted take. A rejection releases the provisional slot. Valid samples retain the existing amplitude-trimmed 40 ms encoder frames. ASR suggests the spelling of the latest accepted take. A stream buffers the newest 32 cumulative progress snapshots. Cancellation invalidates the run, discards buffered audio and joins its validation worker. Save atomically persists the text, three validated templates and the separate action settings. Legacy profiles apply their enabled flag to both switches.

During conversational capture, the first onset candidate starts an acoustic stream with up to 100 ms of preroll. The same encoder can feed the existing stop-word decoder. Each new 320-element vector advances the duration-constrained subsequence alignment for each template. A complete match is attached to the current confirmed utterance and published immediately, including while ASR is still collecting a command. The final ASR repeats the matched identity and whether voiced audio continued after the hit. Capture replacement and endpoint processing retire the stream. Native duplex and playback-aware VAD still govern available input.

Enrollment persists reply text and a fileID after synthesizing and writing the reply. Failed edits preserve the previous reference. Startup recovers unreferenced reply files.
