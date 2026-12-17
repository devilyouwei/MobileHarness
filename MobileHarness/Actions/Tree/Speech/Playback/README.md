# Speech.Playback

Typed setVolume and speak factories produce scheduled requests without touching playback. Native status reads return PlaybackStatus. The typed execution handle settles at the same terminal phase as dynamic calls.

The [Playback node](SpeechPlayerCommands.swift) exposes `speak` and `setVolume` when the host binds a player. A call to `speak` accepts exactly one UUID, either a cached audio ID or a stored file ID. After it claims the playback resource, direct and queued work check the shared Speech gate before accessing audio. Muted playback fails with `speakingDisabled`. Closing the gate cancels and joins an active or paused player. Reopening allows new work without replaying rejected calls. Successful calls complete after playback drains. Pause, resume and cancel target the active execution. The volume Action decodes its required gain through the generated typed adapter. SpeechPlayer validates the finite range from 0 to 1 before applying it.

[SpeechPlayback](SpeechPlayback.swift) owns the playback port, audio checkout and native drain. The [localization catalog](Resources/Speech.Playback.xcstrings) describes these actions. The [Speech App](../README.md#playback) owns the shared voice session and binds the player.

The node exposes status (phase, elapsed seconds and buffered duration) and volume. started follows first scheduling. paused and resumed follow control acknowledgements. completed, failed and cancelled describe the playback execution. The coordinator reports activity directly to the bound Speech queue. No Agent callback handles PCM or playback reservation.

## Preparation and cancellation

[SpeechSynthesisQueue](SpeechSynthesisQueue.swift) accepts text up to 2,000 UTF-8 bytes and reserves a single-use handle scoped to source, session and input. One serial producer works independently of playback. It emits [Synthesis events](../Synthesis/README.md) on production start, validated frame append and terminal outcome. At most 256 live or pending text jobs share one SpeechReplySession. The producer starts jobs in FIFO order until four started or completed handles remain outstanding. With that window full it serves only checked-out requests in queue order, so unused handles cannot strand playback of a later input. Retirement resumes pending work.

[AudioCache](AudioCache.swift) allocates a [stream](AudioStream.swift) only on production or checkout, whichever comes first. The session allows 64 materialized streams and 64 native playback registrations. Each stream admits up to 2,048 frames and 8 MiB. A shared 64 MiB byte counter charges buffered PCM on append and releases it on read, failure or retirement. A frame passed directly to a waiting reader consumes no buffer space. Overflow rejects the append. Registration checks the execution ID and verifies that a supplied handle belongs to the current session and input before native playback. A second waiting reader fails. Slow producers and queued playback have no expiry timer. The latest 256 terminal results preserve errors for late consumers.

[SpeechFrameProducer](SpeechFrameProducer.swift) checks request identity, monotonic sequence, stable mono Float32 format, bounded nonempty output and explicit completion. It joins provider cleanup before completing the stream. The settings path saves validated PCM as a persistent WAV. ModelKit owns provider loading and unloading.

Input cancellation joins outstanding admissions and the matching producer. An internal failure callback cannot wait on its own task. Session shutdown closes admission, retires streams and joins production before a replacement can bind. Native drain and listening restoration remain separate playback barriers. The phase callback gives playing precedence over producing.
