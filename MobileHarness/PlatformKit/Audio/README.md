# Native capture, playback and feedback

AudioContainer supplies scoped audio I/O, cue and haptic ports. AppleAudioIO owns the capture and playback sessions. Conversation capture uses the shared mono voice-processing graph. An explicit spatial request can use the four-channel capture path. Failed spatial startup joins cleanup before attempting its permitted mono fallback.

```mermaid
flowchart LR
    Mic["Native audio input"] --> Queue["Generation-bound PCM source"]
    Queue --> Ready["First valid frame releases startup"]
    Queue --> Reader["One ordered consumer"]
    Output["Playback PCM"] --> Graph["Native player and mixer"]
    Graph --> Drain["Played-back callback releases buffer"]
    Graph --> Meter["Measured output spectrum"]
```

A silent first frame counts as capture readiness. One consumer can claim the 64-packet source. Overflow terminates the stream and retains previously admitted packets. A generation fence rejects callbacks from a retired graph. The caller can stop capture independently of playback.

<a id="原生事件错误与约束"></a>

## Playback completion and failure

Playback validates finite mono samples and format, schedules at most three buffers and waits for native completion to release capacity. Pause and resume preserve the cursor and fade player gain. Stopping invalidates the playback token, wakes waiters and joins native cleanup. A route or media-services failure reaches the affected consumer. NativeCuePlayback and NativeHapticFeedback own the finite feedback paths.

Playback without capture uses the `.playback` session and an output-only engine. When capture stops during playback, AppleAudioIO joins input retirement and replaces the voice-processing engine. The replacement keeps the stream's format, pause and volume and reschedules the pending buffers from the estimated audible cursor, accounting for output latency. Old engine callbacks cannot settle replacement buffers. An idle capture stop deactivates the session. A failed transition stops the engine and surfaces the failure to the playback and capture owners.

## Direct container contract

Native data/observation capabilities remain independent of business and transport modules. Capture control stays with execution owners; read-only observation never requests permission or opens a device. Current cross-module ownership is defined by the [overall design](../../README.md).

`AudioCaptureObserving.playbackSnapshot()` returns the latest 32 native playback periods. AppleAudioIO opens a period when a buffer enters the native player and closes it when scheduled buffers drain or playback is stopped. Cancellation and native failure close the active period. Consumers query the monotonic capture instant and can supply an echo tail. The snapshot is read-only and shares the lifetime of the audio graph.

## Passive application audio facts

NativeAudioState is owned by AudioContainer and observed only during the Platform root's active lifetime. The root collection samples AVAudioSession input/output port types and AVAudioApplication input mute at start and native change events without activating a session or changing category/mode. Native port names and UIDs are excluded. Microphone authorization is seeded without requesting permission, then refreshed after native permission completion and foreground reconciliation. AudioContainer State reads that same resident permission sample, returning unknown before start or after invalidation.

Three NotificationCenter observers synchronously update one generation-fenced interruption value: begin=true, end=false, and media-service loss/reset=unknown. Before an observed event and after suspension/replacement, interruption is unknown rather than an assumed normal state. No per-notification Task or event queue is added. Invalidation clears the generation before removing observers; old callbacks cannot affect the next lifetime. These facts do not claim listening intent, capture readiness, audible playback or reply ownership, which remain with their existing owners.

## Passive state observation

Native capability observations return typed values from the existing owner. No model State schema, path registry or context serialization belongs to this module. Actions Apps own public projection and interpretation.

State classifies microphone authorization as Business; scope owner/counts and admission as Runtime.

Permission State projections read cached observations only. Unavailable owner scope remains unknown; an admitted cached-source/schema failure propagates through the standard throwing snapshot method instead of being converted to unknown.

The Runtime scope owner is encoded using Scope.rawValue with a finite descriptor vocabulary (voice, diagnostic, detection, camera), independently of debug descriptions.

## Camera audio reservation

PlatformContainer injects AudioContainer's native owner fence into VisionContainer/AppleCamera. acquireCameraRecording requires no current owner and reserves camera scope; voice, diagnostic and detection I/O then reject busy. Native movie finalization removes its microphone and releases that reservation. The shared synchronous AVAudioSession setup is reused within PlatformKit; it permits native system sounds while recording. This module does not decide whether listening should resume; Actions owns that intent and generation fence.

## Native usage accounting

AudioContainer.usage returns the existing native reservation owner and created audio-instance count. It creates no session, takes no reservation and exposes no model State metadata. Actions Diagnostics.Application owns public reflection of these operational facts.
