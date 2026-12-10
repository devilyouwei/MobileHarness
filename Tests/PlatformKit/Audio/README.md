# Audio tests

Tests cover native audio behavior, failure, cancellation and cleanup through production interfaces and explicit fixtures. Physical-device and real-model cases have separate entry conditions.

## File ownership

- [AudioCaptureReadinessTests.swift](AudioCaptureReadinessTests.swift) covers capture lifecycle and the audible cursor used when playback moves to the output-only graph.
- [AudioSampleBufferReaderTests.swift](AudioSampleBufferReaderTests.swift)
- [PCMResamplerTests.swift](PCMResamplerTests.swift)
