# Conversation tests

These tests exercise conversation presentation and native entry points through their interfaces and explicit test doubles. They cover observable behavior, failure, cancellation and cleanup. Real-model and device cases require explicit opt-in.

## File ownership

- [CaptionPresentationTests.swift](CaptionPresentationTests.swift) covers conversation captions, readiness gating and expression acknowledgments across model preparation.
- [ConversationHistoryPresentationTests.swift](ConversationHistoryPresentationTests.swift) covers history presentation, including independent action-result and user-request sections and recorded user-image thumbnails in Assistant details. It covers both dedicated image messages and earlier captures with images on the original input.
- [EyeGazePresentationTests.swift](EyeGazePresentationTests.swift) verifies continuous native iOS gaze updates and changes in face width.
