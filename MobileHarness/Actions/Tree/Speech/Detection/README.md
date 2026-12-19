# Speech.Detection

Resident capture starts through a scoped Detection request. The source and attached input actor must match the binding. The start request also carries the current capture ID. Diagnostics keep a separate subscription. Native status reads return SpeechDetectionFacts.

The [Detection node](SpeechDetectionReadings.swift) publishes the read-only `status` State when the host binds a detection source. Sampling reads retained observations, including input level, direction, keyword and capture status. Sample age and freshness are derived at read time. Reading the State does not start microphone capture.

This directory owns [AudioDetectionError](AudioDetectionError.swift), [AudioDetectionReadiness](AudioDetectionReadiness.swift), [DetectionConnections](DetectionConnections.swift). These public contracts compile in FunctionContracts.

The [localization catalog](Resources/Speech.Detection.xcstrings) describes the State and its fields. The [session](AudioDetectionSession.swift) and [execution owner](AudioDetectionExecution.swift) coordinate diagnostic capture on the shared Speech endpoint.

## Live detection

[SpeechInputSession](SpeechInputSession.swift) binds one source and input owner. It reads consent from the installation and owns the capture ID and route capabilities. [SpeechCapture](SpeechCapture.swift) is the sole ordered microphone consumer. PlatformKit retains hardware ownership. [Processing](SpeechInputProcessing.swift) validates sequence and format, samples level and direction, and submits enhanced mono audio to VAD, keyword and recognition services. [SpeechObservations](SpeechObservations.swift) compiles in FunctionContracts. The role receives acknowledged semantic events without PCM.

Native `start` attaches to authorized capture and returns a detection ID. `configure` and `stop` require the current ID. Optional feature switches are voiceActivity, keyword, soundDirection, spectrum and enhancement. Configuration rejects unavailable services and changes during active processing. Stopping observation joins the reader. State exposes activity, level, direction and features alongside diagnostic status. The node emits started, stopped, failed, voiceStarted, voiceUpdated, voiceEnded, keywordDetected, directionChanged and levelChanged. A level update requires at least 100 ms between samples.

SoundSourceEstimator retains scalar statistics for one 100 ms native-rate window (fractional rate rounding permits at most 101 ms). Correlate W with Y/Z/X: captured-field X front, Y left, Z up; azimuth/elevation are radians. RMS threshold is −50 dBFS and correlation quality threshold 0.6, a heuristic rather than probability. Quiet windows clear direction immediately and become inactive after 200 ms. No distance, identity, robot-frame or camera-mirror mapping is inferred.

[WakeNameProfile](WakeNameProfile.swift) owns enrollment, alignment and matching. [SpeechKeywordDetection](SpeechKeywordDetection.swift) coordinates acoustic detection. [SpeechEnergyBands](SpeechEnergyBands.swift) tracks utterance energy.

## Personal wake name

The [wake-name catalog](Resources/Speech.WakeName.xcstrings) describes the native members in English and Simplified Chinese. [SpeechWakeNameNode](WakeNameProfile.swift) binds native commands and two observable States in a private Speech.WakeName directory. The client uses that directory’s State index to attach its observers. ApplicationControl holds editorClient(). Assistant receives client() for reads. Only editor and enrollment IDs govern drafts and recordings. A read-only client rejects commands even when the caller knows a valid editor ID. Profile reads project the display name, switches, compatible match revision, recording requirements and saved reply metadata. The timeout reader samples the in-memory setting. Each State publishes after the corresponding storage commit. Readers never start hardware.

Opening an editor clears the previous recording run. Beginning a run returns a native progress stream bounded to the newest 32 snapshots. Only its run ID is encoded. Capture admission stays with the diagnostic workflow. Cancellation invalidates the run and joins validation. Saving requires three compatible takes or an existing template set. The file producer reuses readable unchanged audio or prepares a persistent WAV before saving the profile. A rejected save removes newly prepared audio. Replacement and deletion retire the previous file. Startup removes orphaned files and restores the timeout.

Recognition samples the same enrollment at capture start and candidate onset. The detector retains the acoustic features. Assistant sees the compatible revision and the saved file ID through State.

## Capture and recognition

[SpeechRecognitionPipeline](SpeechRecognitionPipeline.swift) retains the capture preprocessor, VAD segmenter and current [ASR turn](SpeechRecognitionTurn.swift). Observation and commit are separate so the caller can fence a stale capture before submitting audio. A duration split continues the same transcript. A silence or no-text endpoint seals the turn. A failed capture cancels the captured actors before replacement. ASR rejects more than 2,048 queued items or thirty seconds of queued audio.

[SpeechKeywordProbe](SpeechKeywordProbe.swift) owns the eight-packet candidate worker, the acoustic stream and the diagnostic decoder. A saturated candidate retires independently of ASR. The caller provides the lexicon, match policy and publication callback. Diagnostic hits seal the decoder until a new voiced packet.

`VoiceActivitySegmenter` validates contiguous scores over 16 kHz mono Float32: at most 16000 samples per frame, 32000 pending samples and 64 scores per process call. Default probability threshold is 0.65, valid 0.05…0.95. Overlap rejects inputBusy; failure closes/cancels the VAD session and clears damaged state.

`SpeechBoundaryPolicy` uses sample counts: configurable onset 1…16 windows of 512 samples (default 8 / 256 ms), pre-roll budget max(4096, onset windows × 512), endpoint padding 3072 (192 ms), and model-sized segment 192000 (12 s). Consecutive windows below the combined VAD and continuation-level gate determine the endpoint. Native playback at the PCM capture time uses 16 windows (512 ms); the ordinary endpoint uses 25 windows (800 ms). Silence is held back, then preserved in full if speech resumes; only endpoint padding is forwarded at utterance end. Prefix/suffix operations preserve whole frames, so padding is quantized to VAD windows. Maximum-duration boundaries keep speaking/hysteresis and stable utterance identity; there is no sixty-second complete-turn cutoff. Finish includes pending speaking tail and an explicit inputFinished event. An utterance reset clears segmentation and retains the current capture calibration.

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
