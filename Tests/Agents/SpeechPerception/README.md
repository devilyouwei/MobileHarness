# SpeechPerception tests

Tests exercise role lifecycle, observable behavior, failure, cancellation and cleanup through production interfaces and explicit fixtures. Real-model and device cases require separate opt-in.

## Files

- [SoundSourceTests.swift](SoundSourceTests.swift)
- [SpeechEnhancementWorkflowTests.swift](SpeechEnhancementWorkflowTests.swift)
- [VoiceTests.swift](VoiceTests.swift)

SoundSourceTests verify that the runtime receives listening consent before the native listening policy is available. The snapshot requests reply cancellation for a gesture stop and preserves the caller for the listening Action.
