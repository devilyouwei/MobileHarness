# SpeechPerception tests

Tests exercise role lifecycle, observable behavior, failure, cancellation and cleanup through production interfaces and explicit fixtures. Real-model and device cases require separate opt-in.

## Files

- [SoundSourceTests.swift](SoundSourceTests.swift)
- [SpeechEnhancementWorkflowTests.swift](SpeechEnhancementWorkflowTests.swift)
- [VoiceTests.swift](VoiceTests.swift)

SoundSourceTests verify best-effort publication of a committed listening policy with its session and timestamp. The snapshot requests reply cancellation for a gesture stop and preserves the caller for the listening Action.
