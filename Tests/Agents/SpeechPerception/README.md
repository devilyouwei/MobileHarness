# SpeechPerception tests

Tests exercise role lifecycle, observable behavior, failure, cancellation and cleanup through production interfaces and explicit fixtures. Real-model and device cases require separate opt-in.

## Files

VoiceTests uses a native Speech.WakeName Node with in-memory stores and synthetic speech providers. It checks exclusion from model discovery, editor and reader authority, State updates, enrollment cancellation, reply replacement, timeout recovery and the revision carried by recognition. Assistant tests use the same fixture for profile reads.

- [SoundSourceTests.swift](SoundSourceTests.swift)
- [SpeechEnhancementWorkflowTests.swift](SpeechEnhancementWorkflowTests.swift)
- [VoiceTests.swift](VoiceTests.swift) checks installed Recognition event identity and revision order against the final peer observation, the local execution identity of listening updates, correlation with gesture and capture-end requests, and rejection of stale capture revisions after reopening. Speech output tests submit invalid text through the adapter and register playback using the production execution, session and input identities.

SoundSourceTests verify best-effort publication of a committed listening policy with its session and timestamp. The snapshot requests reply cancellation for a gesture stop and preserves the caller for the listening Action.

The direct-input fixtures inject PCM into Actions-owned sessions. VoiceTests checks the typed result against peer publication and verifies pause, restart, playback and cancellation.

The native operations fixture binds the real node instances to synthetic audio and model ports. It covers consent, generation retirement, scoped job access, grouped production events and model projection boundaries.
