# Feedback tones and haptics

FeedbackActions validates the requested tone, volume or haptic pulse and invokes the injected feedback port. A tone completes after playback drains. Haptic completion records pulse submission.

FeedbackTone caches six mono Float PCM waveforms at 48 kHz. It scales the immutable samples for each request. The native playback owner controls the device and its audio session.
