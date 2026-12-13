# Silero and Voice Boundary Tests

Purpose: verify the VAD adapter and current streaming boundary policy without keeping obsolete production batch APIs for tests.

- Consecutive VAD and level-qualified onset, endpoint padding, internal pauses, maximum-duration chunking and exact sample order.
- Streaming resampler continuity/reset, final subframe preservation, cancellation and continuous speech beyond sixty seconds without ending the utterance.
- Test-only BoundaryRecorder assembles emitted events for assertions; production retains no full utterance copy.

Maintain expected sample sequences and error assertions when changing stream contracts. Never restore unused batch code solely to satisfy legacy tests.

Adapter fixtures explicitly own ModelContext; managed weight teardown is independent of capability/session consumption. Shared registration/reuse tests live under root Tests/ModelKit/Management/Runtime.

Local model fixtures use flat Models directories: Silero and Nemotron. Required backend files are loaded directly; Silero provisioning shares model-Catalog.json; Nemotron comparison uses the same 2240 ms Core ML catalog as iOS. App inference reads sandbox resources.

Isolated adapter fixtures explicitly import ModelManagement SPI to own test lifecycle; production adapters receive their context from the manager.

VoiceActivitySegmenter is owned by Actions/Tree/Speech/Detection. The segmentation fixtures exercise it alongside ModelKit. No model source is duplicated.

SDK boundary tests use caller-selected resampler rates and distinct model and playback PCM contracts.


## Files

- [Energy](Energy/README.md) covers energy fixtures and resources.
- [SileroTests.swift](SileroTests.swift)

[Enhancement](../Enhancement/README.md) owns the DSP and windowing regressions compiled in the SileroTests target.
