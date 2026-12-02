# Speech functions and execution

SpeechModule binds playback, listening and detection operations to their respective owners. Its execution endpoint routes each call to the current voice session.

## Responsibilities and module relationships

Speech owns playback, listening and audio detection functions. SpeechExecutionEndpoint weakly binds the root voice session and validates its identity. SpeechModule receives explicit playback, listening, gesture and detection capabilities. Agents own generation, listening policy and raw PCM consumption. Gateway delivers authorized calls to the Actions execution endpoint. App supplies the foundation services and root lifetime.

## Implementation

| Location | Responsibility |
| --- | --- |
| [ActionNamespaces.swift](../Support/Contracts/ActionNamespaces.swift) | Shared SpeechActions namespace. Callable implementations live in their capability directories. |
| [SpeechExecutionEndpoint.swift](SpeechExecutionEndpoint.swift) | Stable session port and invocation identity validation. |
| [SpeechModule.swift](SpeechModule.swift) | Binds playback, listening, gesture and detection. Missing optional capabilities fail explicitly. |
| [Detection](Detection/README.md) | Consumes observations computed by the role that subscribes to raw PCM. |
| [Listening](Listening/README.md) | Permission, capture lifecycle, half-duplex admission, activation feedback and native playback barriers. The injected perception role owns registration and the model graph. |
| [Playback](Playback/) | Consumes generated audio handles and joins native drain, cancellation and lease release. |

## Functions and completion

| Function | Inputs and completion | Timeout |
| --- | --- | --- |
| speak | One UUID, either audioID for a cached stream or fileID for a persistent WAV. Returns after drain and lease release. | 300 seconds |
| setVolume | One finite volume from 0 to 1. Changes current and future playback gain. | 3 seconds |
| startListening / stopListening | Validate the invocation and forward explicit listening intent to the session owner. | 90 seconds |
| update | Strict Boolean enabled and paused, positive UInt64 revision and optional startup feedback. | 90 seconds |

The root preloads listening cues before readiness. The internal Speech.Listening.prepare function remains available for gesture preparation. Home starts listening directly. Speech.Detection.run associates readiness and execution with the individual request.

## Listening control

Speech.Listening.startListening and stopListening are parameterless finite Actions with a 90-second timeout. They reject unknown keys. SpeechExecutionEndpoint validates the root session and submits the intent to its weakly bound VoiceOutputHandling. The session obtains and applies the perception policy directly. Missing public control capabilities produce listeningUnavailable.

SpeechPerception uses the internal update function. The endpoint verifies source, session and revision. The function rejects unknown keys and passes ListeningFeedback and the invocation to the host. Cue accepts wake, confirm, cancel, error, soft or save and defaults to wake. Volume defaults to 0.85. Haptic style accepts light, medium, heavy, rigid or soft and defaults to heavy. Haptic intensity defaults to 1. Volume and intensity must be finite and between 0 and 1. The endpoint composes feedback with capture on startup and records child outcomes through the parent invocation.

<a id="playback"></a>

## Playback

[PlaybackActions.swift](Playback/PlaybackActions.swift) validates arguments, maps parsing errors to missingAudio and checks cancellation before and after playback. Both routes to speak claim the exclusive speech.playback resource. A direct Tool fails busy when another call owns it. A scheduled reply retains its Speech channel position until the current use releases it. setVolume can run while speak holds the resource. The endpoint retains the target gain and synchronizes it when the voice service binds.

[SpeechPlayback.swift](Playback/SpeechPlayback.swift) borrows the reserved handle while Assistant continues to produce PCM. Cancellation joins producer cleanup and native playback. Each scheduled execution registers its own SpeechPlaybackControl. Pause and resume wait for the native transition. PlatformKit applies the gain and fades in place. Assistant uses gain 1 for normal volume and 0.35 for attenuation.

Playback registers the audio ID before submitting the first PCM block and reports native start and completion under that identity. Listening/VoiceNativeEffects observes first scheduling and drain and joins notification cleanup. The root session owns listening policy. Agents/SpeechPerception owns speech-onset decisions during full-duplex playback.

<a id="speech-shared-contracts"></a>

## Shared contracts

[SpeechCapabilities.swift](Support/SpeechCapabilities.swift) defines playback and listening ports. Public setListening accepts listening intent. Internal update carries revision and pause state. [SpeechTypes.swift](../Support/Contracts/SpeechTypes.swift) defines speech errors and feedback values.

[Actions design](../README.md) · [Function contracts](../Support/Contracts/README.md)
