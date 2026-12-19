# Speech functions and execution

[Development guide](../../AGENTS.md)

This directory owns [SpeechTypes](SpeechTypes.swift), [VoiceOutputHandling](VoiceOutputHandling.swift), [VoicePerceptionHandling](VoicePerceptionHandling.swift), [VoicePresentationHandling](VoicePresentationHandling.swift). These public contracts compile in FunctionContracts. SpeechAssembly defines the host inputs and outputs for one voice session.

## Public interface and ownership

VoiceSessionCoordinator supplies the live checks used by VoiceNativeEffects before and after each frame read. Uncorrelated feedback requires a live voice generation. Other feedback checks endpoint readiness, reply admission and cancelled turns. The native player consumes the stream without retaining a separate execution context.

SpeechEventNodes binds one set of Detection, Recognition and Synthesis functions for the endpoint. Its scoped command clients use those same instance functions. Speech status readers preserve their typed facts for native callers and project them into model snapshots separately.

[SpeechAssembly](SpeechAssembly.swift) constructs the voice session and diagnostic execution from the injected audio, model, storage and presentation ports. Container shutdown cancels and joins their work.

SpeechActionApp owns the root speaking and listening controls and their State readers. Loading `Speech` exposes those direct members. Its Playback child owns audio playback and gain, and its Detection child owns microphone processing and retained measurements. Child nodes are expanded on demand. The execution endpoint shares a single voice session across the root and children.

The live endpoint contributes [Recognition](Recognition/README.md) and [Synthesis](Synthesis/README.md) event bindings to the directory. Subscribe with the generated keys through [Node.listen](../../Support/Contracts/README.md#node-events). SpeechReplySession connects the same owners to the perception actor and the synthesis queue. A voice restart preserves subscriptions. Stopping the Actions container ends them.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[SpeechActionApp]
    Host[Composition] -->|Injected existing owners| App
    App --> Native[Foundation capability ports]
```

## Internal flow

```mermaid
flowchart TD
    Entry[App instance] --> Metadata[Annotated Actions and States]
    Metadata --> Commands[Ordinary command services]
    Metadata --> Observations[Ordinary observation services]
    Commands --> Owners[App-owned business services]
    Observations --> Owners
    Metadata --> Context[Shared tree and context reflection]
```

## Published members

Root Actions: `Speech.setSpeaking` and `Speech.setListening`. Playback Actions: `Speech.Playback.speak` and `Speech.Playback.setVolume`.

The native root members are prepare(pressed:), runDetection() with a detection attachment and update with a user intent, gesture ticket and optional feedback.

The root exposes `speaking`, `listening` and aggregate `status`. Listening changes emit `listeningChanged` on the shared Node. A changed `setSpeaking` commit emits `speakingChanged` on that same Node. Changes to capture, detection, recognition, synthesis, playback or duplex mode emit `statusChanged`. State reads have no side effects.

| Child | Native operations | Observations |
| --- | --- | --- |
| [WakeName](Detection/README.md#personal-wake-name) | open, close, beginEnrollment, cancelEnrollment, save, delete, setQuietTimeout | private profile and quietTimeoutSeconds |
| [Detection](Detection/README.md) | start, configure, stop | status, activity, direction, level, features and acoustic events |
| [Recognition](Recognition/README.md) | start, stop, transcribe | status, native transcript, session and utterance events |
| [Synthesis](Synthesis/README.md) | synthesize, cancel, cancelAll, getJob | status and job events |
| [Playback](Playback/README.md) | speak by audioID or fileID, setVolume | status, volume and execution events |

Live native operations require a matching input or synthesis grant. File transcription uses a selected-file grant. They are excluded from model Action declarations. A role can use the same services directly through its scoped input and output ports.

Typed readers preserve SpeakingPolicySnapshot and ListeningPolicy for callers. Use `speech.read(Speech.States.speaking)` and `speech.listen(Speech.Events.speakingChanged)` on the Speech Node. Channel State observations also cover native changes to the committed policy.

The root and each child own their localization catalog in their respective Resources directory. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

[Detection](Detection/) — Detection owns live capture observation, preprocessing, spatial and keyword detection and diagnostics.

[Playback](Playback/) — Playback owns the player commands, gain control and audio drain.

[Recognition](Recognition/) owns recognition operations, session events and transcript snapshots.

[Synthesis](Synthesis/) owns job commands, events and the scoped output port.

SpeechActionApp.swift owns the root declaration and binds all four children. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Each child owns its declarations and localization catalog.

## Business contracts

SpeechActionApp binds playback, listening and detection operations to their respective owners. Its execution endpoint routes each call to the current voice session.

### Responsibilities and module relationships

Speech owns playback, listening, audio detection and the speaking policy interface. `Speech.speaking` reads the committed enabled flag and optional wake condition. `Speech.setSpeaking` validates and projects policy changes with [SpeakingPolicyTransition.swift](SpeakingPolicyTransition.swift). The host coordinates listening, speech cleanup and conversation persistence when applying them. A wake condition is only accepted when disabling speech. Quiet mode leaves listening active. SpeechExecutionEndpoint binds a weak voice service after installation. Matching unbind prevents an old service from detaching its replacement. SpeechActionApp receives playback, listening, gesture and detection capabilities at installation. Speaking and listening are shared across every role and session in the installation. Speaking starts enabled. Assistant can restore a saved quiet episode through the Action before the first explicit change. The installed StateField owns one SpeechGate. Closing the gate blocks playback admission and joins active playback cancellation. The host callback updates quiet-mode effects and persistence. The Action commits through ActionStateContext and publishes changed values to all observers. Retiring a Channel leaves the gate intact. Agent generation and raw PCM consumption remain outside this App. Peer messaging does not use Speech or its execution endpoint.

### Implementation

| Location | Responsibility |
| --- | --- |
| [SpeechTypes.swift](SpeechTypes.swift) | Shared SpeechActions namespace. Callable implementations live in the App command service files. |
| [SpeechExecutionEndpoint.swift](SpeechExecutionEndpoint.swift) | Live invocation checks and a replaceable voice port. |
| [SpeechActionApp.swift](SpeechActionApp.swift) | Binds playback, listening, gesture and detection. Missing optional capabilities fail explicitly. |
| [Detection](#detection-implementation) | Runs capture-scoped PCM preparation, segmentation, keyword inference and recognition. The perception role publishes observations. |
| [Listening](#listening-implementation) | Permission, capture lifecycle, half-duplex admission, activation feedback and native playback barriers. The perception role forwards user gestures and committed policy changes. |
| [Support](SpeechCapabilities.swift) | Shared playback and listening capability ports. |
| [Playback](#playback) | Consumes generated audio handles and joins native drain, cancellation and lease release. |

### Functions and completion

| Function | Inputs and completion | Timeout |
| --- | --- | --- |
| speak | One UUID, either audioID for a cached stream or fileID for a persistent WAV. Returns after drain and lease release. | 300 seconds |
| setVolume | One finite volume from 0 to 1. Changes current and future playback gain. | 3 seconds |
| setListening | Read the enabled Boolean and commit explicit listening intent in Speech. | 90 seconds |
| update | Intent (true, false or toggle), a ticket for the current input binding and optional startup feedback. | 90 seconds |

The root preloads listening cues before readiness. The internal Speech.prepare function remains available for gesture preparation. Home starts listening directly. Speech.runDetection associates readiness and execution with the individual request.

### Listening control

Speech.setListening is a finite Action with a 90-second timeout. It accepts a required enabled Boolean and rejects unknown keys. SpeechExecutionEndpoint validates the live invocation and readiness before a start. Its SpeechRuntime owns the shared snapshot across input and voice bindings. The initial value is disabled at revision zero. A committed intent advances the revision and publishes listeningChanged. SpeechInputSession forwards that decision and its monotonic commit time to the bound semantic subscriber. A subscriber cannot authorize capture.

The enabled flag describes consent. A video handoff or restricted-route playback can change paused while preserving consent and its revision. Speech.status.capturing describes the actual detection stream. Host revocation invalidates outstanding gestures even before startup. Rebinding an input retires its previous ticket and leaves the snapshot and hardware unchanged. Only an explicit start can admit a new capture after revocation.

SpeechPerception uses the internal update function. Speech resolves toggles from the committed value. A retired ticket fails before the next commit. The function rejects unknown keys and passes ListeningFeedback and the invocation to the host. Cue accepts wake, confirm, cancel, error, soft or save and defaults to wake. Volume defaults to 0.85. Haptic style accepts light, medium, heavy, rigid or soft and defaults to heavy. Haptic intensity defaults to 1. Volume and intensity must be finite and between 0 and 1. The endpoint composes feedback with capture on startup and records child outcomes through the parent invocation.

<a id="playback"></a>

### Playback

SpeechAssembly injects the selected synthesis capability into VoiceSessionCoordinator. Its makeReplies factory creates a fresh SpeechReplySession for each voice run. Preparation and playback share that session, and the host supplies the failure sink.

The native speech check uses [SpeechDiagnosticWorkflow](SpeechDiagnosticWorkflow.swift) for synthesis, optional playback and joined cleanup.

[SpeechPlayerCommands.swift](Playback/SpeechPlayerCommands.swift) validates arguments, maps parsing errors to missingAudio and checks cancellation before and after playback. Both routes to speak claim the exclusive speech.playback resource. A direct Tool fails busy when another call owns it. A scheduled reply retains its Speech channel position until the current use releases it. setVolume can run while speak holds the resource. The endpoint retains the target gain and synchronizes it when the voice service binds.

[SpeechPlayback.swift](Playback/SpeechPlayback.swift) borrows the reserved handle while [the synthesis queue](Playback/SpeechSynthesisQueue.swift) continues to produce PCM. Cancellation joins producer cleanup and native playback. Each scheduled execution registers its own SpeechPlaybackControl. Pause and resume wait for the native transition. PlatformKit applies the gain and fades in place. Assistant uses gain 1 for normal volume and 0.35 for attenuation.

Playback registers the audio ID before submitting the first PCM block and reports native start and completion under that identity. VoiceNativeEffects observes first scheduling and drain and joins notification cleanup. The installed Speech node owns listening policy. Agents/SpeechPerception owns speech-onset decisions during full-duplex playback.

<a id="speech-shared-contracts"></a>

### Shared contracts

[SpeechCapabilities.swift](SpeechCapabilities.swift) defines playback and listening ports. Public setListening accepts listening intent. Internal update accepts a gesture ticket and intent. Callers cannot assign revisions or pauses. [SpeechTypes.swift](SpeechTypes.swift) defines speech errors and feedback values.

[Actions design](../../README.md) · [Function contracts](../../Support/Contracts/README.md)

### Public State observations

Speech.Detection.status projects retained input, signal, keyword and direction observations. Actions computes monotonic receipt age/freshness; reading does not start capture. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

### Detection implementation

AudioDetectionSession coordinates a diagnostic capture. The execution and presentation ports carry the request, measurements and final outcome back to the diagnostic view.

### Responsibilities and interfaces

Actions owns the native microphone scope and presentation task. Detection consumes PCM and sends typed measurements to the diagnostic observer. Each request has its own capacity-one readiness signal. For localization, keyword tests and wake-word enrollment, the tool returns when the first microphone frame arrives. Actions retains the capture task. ApplicationControl keeps its readiness handle and can cancel and join the capture after the tool returns. Capture and cleanup failures preserve their original errors. Permission, format, capacity, contention and interruption use the corresponding diagnostic errors. A media services reset ends the session with its native failure.

### Files

| File | Responsibility |
| --- | --- |
| [AudioDetectionCapabilities.swift](Detection/AudioDetectionCapabilities.swift) | Execution ports and measurements produced by the role |
| [AudioDetectionPresentation.swift](Detection/AudioDetectionPresentation.swift) | Readiness, UI generation and completion |
| [AudioDetectionExecution.swift](Detection/AudioDetectionExecution.swift) | Preparation, capture facts and cleanup |
| [SpeechActionApp.swift](SpeechActionApp.swift) | Native prepare, update and runDetection requests alongside public policy operations |

The owning Speech app binds the standard function input. The Shell schedules Actions. [Shared execution](../../Support/Execution/README.md) arbitrates playback for scheduled Actions and direct calls. Native microphone permission remains a platform concern. Peer-to-peer Agent messaging remains a Gateway concern and does not pass through Speech. [Speech app](SpeechActionApp.swift) · [Actions module](../../README.md)

### Execution ownership and lifecycle

ApplicationControl requests `Speech.runDetection` with a private readiness attachment that selects the diagnostic mode. AudioDetectionSession acquires the native scope and releases it on completion. DetectionConnections supplies the observation and perception ports. ActionsContainer retains pending cleanup.

Sound source localization publishes acoustic observations until stopped. The keyword test uses ordinary capture and publishes each match with a new sequence number, including successive matches of the same phrase. Wake-name enrollment uses ordinary capture and the injected recording consumer. Its readied scope spans three VAD-delimited takes and any retries. Completion, cancellation, backgrounding and capture failures release the scope.

### Listening implementation

VoiceSessionCoordinator manages the native listening session across page changes. Actions starts and retires capture, and Detection consumes the admitted PCM stream.

### Responsibilities and relationships

The listening endpoint owns native microphone permission checks, capture startup and retirement, playback admission and startup feedback. The injected perception role binds to semantic results from [Detection](Detection/README.md). Speech publishes its Actions through ActionsContainer, which owns scheduling and resource arbitration. ActionsContainer retains the coordinator across page changes and joins native capture and playback cleanup before releasing shared audio.

| File | Responsibility |
| --- | --- |
| [SpeechListenerCommands.swift](SpeechListenerCommands.swift) | Validate inputs, invoke listening capabilities and return execution results. |
| [ListeningActivationFeedback.swift](ListeningActivationFeedback.swift) | Run preparation and capture in order, then combine parallel generated Avatar vibrate and playCue requests with native numeric arguments. |
| [VoiceNativeEffects.swift](VoiceNativeEffects.swift) | Play the startup cue, haptics and speech. |
| [VoiceOutputHandling.swift](VoiceOutputHandling.swift) | Declare the native speech endpoint and its independent presentation port. |
| [VoiceSessionConnections.swift](VoiceSessionConnections.swift) | Connect the upstream perception lifecycle and execution dependencies. |
| [VoiceSessionCoordinator.swift](VoiceSessionCoordinator.swift) | Manage permission, capture, playback admission and root cleanup. |

[Speech domain](SpeechActionApp.swift) · [Actions module](../../README.md)

### Execution ownership and lifecycle

Before publishing isReady, VoiceSessionCoordinator.start prepares the wake cue PCM at gain 0.85 and prepares haptics. Failure propagates and triggers shutdown. Preparation runs at the root and uses neither recording permission nor active capture. prepareListening reuses the cache. A successful long press then starts feedback, lighting and capture.

FunctionContracts owns the voice output, presentation and perception interfaces. The coordinator checks the live voice binding, capture generation and native resources. The injected host supplies Agent cancellation policy. Voice output observations are for presentation only. Assistant resolves terminal cancellation through its input grant. Explicit host stop retires the entire voice cache.

### Starting and stopping listening

SpeechActionApp binds setListening as an Action. Validation also supports preflight. VoiceSessionCoordinator checks startup and settings, then applies the snapshot committed by Speech. The revision, voice generation and capture epoch reject late work.

Setting enabled to false revokes perception permission, invalidates the capture generation and releases the microphone. PlatformKit moves active playback to its output-only graph and plays subsequent replies without capture. Completion joins cleanupTask, including prior cleanup and closeCapture, and reports native cleanup failure. The current reply retains its presentation and playback admission. This Action leaves its caller's business task running. Host stops report revocation before requesting cancellation of the reply current at revocation. System audio interruptions retire capture while preserving the reply. Capture can resume only with valid permission and an explicit user start. Explicit stop restores the stopped status even if already stopped. Internal shutdown retains failure diagnostics.

### Recording hold

beginVideoAudio retains the existing voice generation, blocks listening start/resume and new speech/cue playback, joins microphone.setEnabled(false), then joins full AudioInputOutput.stop and checks cleanupFailure before allowing native recording. Stopping input samples alone does not release the shared native voice owner. The handoff does not cancel the current reply, so a voice-originated recording Action cannot wait for itself. A cancelled pause still joins native cleanup; cleanup failure prevents recording admission. It does not erase user listening intent. endVideoAudio releases the hold and resumes only if the caller remains foreground, the same non-nil generation is current, readiness remains valid, settings are unchanged and reply/playback barriers allow it. User-off, shutdown or background cannot be undone by a late recording completion. A voice owner bound during an existing recording inherits a hold without inventing earlier listening intent. Full stop closes the old native event subscription; actual listening resume binds a new subscription after microphone admission. Cancelled event observers cannot stop the resumed generation. Native microphone ownership is independently enforced by PlatformKit.

Full-duplex operation requires confirmed echo cancellation. A limited route pauses recognition on playback admission and resumes it after the final playback drains or cancellation cleanup finishes. Resume checks user intent, capture generation and recording and playback holds. Perception admits the next utterance after recognition.

Playback completion and listening resumption preserve both captions. A new utterance and all its partial and final transcripts affect only the user caption. Assistant transfers reply caption ownership when it dispatches a request for the next user turn. The model request owns its eye animation independently of every audio callback. See [conversation presentation](../Avatar/README.md).

SpeechListening logs policy revisions, enabled and paused states, playback counts, capture presence, resume entry, return, commit and cancellation boundaries. Public logs contain state and counts. Content stays private. Resume success requires the applied state.

### Playback presentation

VoiceNativeEffects reports activeChanged at the first valid PCM and at drain or failure cleanup. VoiceSessionCoordinator reports activity directly to the bound Speech output. The Assistant observes changes to presentation phase. The player owns, cancels and joins the spectrum worker. It updates and clears the UI display through its dedicated port. Listening activation joins actual cue, haptic and capture admission results. The six cue values and their durations are defined by [UI feedback](../Avatar/README.md).

<a id="采集故障隔离与受限恢复"></a>

### Capture fault isolation and recovery

Ordinary Action failures return to the caller. Native PCM termination, audio events and media resets retire damaged audio through captureFault while retaining the reply and the user's listening intent. They do not publish an explicit listening stop or captureEnded. An unavailable microphone clears active capture presentation and displays the fault.

VoiceCaptureRecovery has one worker and one coalesced latest fault. A restart prohibition persists for that generation. Each explicit start permits at most one rebuild. Recovery cancels and joins event consumption, microphone, playback and native shutdown, checks cleanupFailure, then opens capture through existing reply and recording barriers. The native recovery deadline is ten seconds and cancellation joins cleanup. The first admitted frame confirms recovery. A further fault or failed rebuild retires capture and reports it. System interruption, route changes and interrupted PCM prohibit an automatic restart even after a later reset.

Recovery waits for actual playback or recording resource release. An explicit start through Speech.setListening or a fresh listening session renews the budget. User stop, settings changes and shutdown revoke and join the root-owned worker.

Conversation requests set preferSpatial to false. startInput uses supportsFullDuplex from the actual capture generation. The page distinguishes system echo cancellation, voice-processing cancellation and limited routes. PlatformKit confirms voice processing for both handset and Bluetooth. Full-duplex playback permits VAD, ASR and interruption. Limited backends retain half-duplex admission and drain barriers. Native and endpoint latency are independent of Decision.

### Playback timing

VoiceNativeEffects publishes activeChanged(active, time) from the first scheduled PCM block in AudioInputOutput.playStream. VoiceSessionCoordinator registers a controller for each speak and registers the execution, optional cache ID, session and input before scheduling. Gateway routes ActionControl by executionID. Speech.Playback.setVolume accepts volume and applies the latest gain to current and subsequent speech. Pause retains logical playback identity and the audio lease. PlatformKit tracks actual audible intervals. Cleanup joins the start notification and reports the terminal outcome.
