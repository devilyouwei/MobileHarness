# UI Action tests

## Boundaries

[AlbumNavigationTests.swift](AlbumNavigationTests.swift) checks that Album publishes a Home window, that generic capture remains discoverable and that navigation pages publish no model Actions. The voice workflow exercises the real Album bindings with temporary storage and synthetic window acknowledgments, including pagination, selection, zoom and invalid zoom.

[FeedbackActionTests.swift](FeedbackActionTests.swift) injects a typed feedback port into FeedbackControl and checks defaults, explicit values, invalid consumed parameters, ignored unused parameters and explicit missing-capability failures. PCM assertions use synthetic samples; they do not establish native sound or haptic acceptance.

[UIToolTests.swift](UIToolTests.swift) invokes CaptionControl with typed update substitutes to check append, replacement, finalization and turn fences. Other cases in the file exercise explicit native/session integration; these are separate from instance Node unit coverage.

The expression lifecycle and generated binding cases belong to [Contracts](../Contracts/README.md). No compile, Swift test execution, native UI or physical-device acceptance is implied by source alignment.
