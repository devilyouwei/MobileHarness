# MOSS-TTS-Nano tests

Purpose: validate input selection, bounded PCM conversion and managed local synthesis. Design goals: meaningful deterministic checks plus explicit opt-in real-model evidence.

Tests cover mixed-language voice selection, text/locale rejection, stereo downmix, frame sizing/timing, invalid PCM and total-duration overflow, tokenizer normalization, missing-resource errors and no fallback. `HARNESS_TEST_MOSS=1` adds tokenizer parity, real Chinese/English/mixed speech, finite non-silent PCM, busy rejection, cancellation, unload/reload and shutdown checks.

Startup and diagnostics warm up the provider before conversation admission and timing tests. The warmup consumes PCM in memory without playing it or reserving a Speech playback handle. Lazy kernel compilation errors propagate.

## Files

- [MossNanoTests.swift](MossNanoTests.swift)

## Test levels and availability

Unit tests cover input, tokenizer and PCM rules. Integration tests exercise missing resources and real provider lifecycles. Platform-specific code uses availability checks. Explicitly enabling HARNESS_TEST_MOSS on an unsupported system fails the test.
