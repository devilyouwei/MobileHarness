# Speech.Synthesis

The native caller binds its input before requesting synthesis or cancelling a handle. The queue checks its grant, input identity and voice-run generation at admission and cancellation. Native status reads return SynthesisStatus.

[Speech](../README.md) installs one SpeechSynthesisNode per voice endpoint. The native `synthesize(text, locale?, voice?, rate?)` operation reserves a handle before production. The provider accepts a language. Specifying voice or rate fails explicitly. `cancel(audioID)` and `getJob(audioID)` require matching ownership. `cancelAll()` applies only to the current input. `status` exposes installation, worker activity, pending count and buffered bytes.

Subscribe before admitting a reply. queued reports admission and audioReady marks the first buffered frame. Each identity contains audioID and inputID. started denotes serial production. A full prefetch window defers queued text until a handle retires or playback requests it. progress reports the latest accepted PCM frame sequence without copying audio. completed denotes finished synthesis and can precede playback drain. failed includes a bounded provider or stream error. cancelled also covers a queued job removed before production.

The [queue](../Playback/SpeechSynthesisQueue.swift) owns ordering, capacity and cancellation. Event listeners never consume audio handles or gate playback.
