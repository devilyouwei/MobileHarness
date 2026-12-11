# Speech recognition notices validation

Covers [Speech Recognition Notices](../requirements/technical/Speech-Recognition-Notices.md). Run on macOS with Xcode on 2026-12-11.

| Check | Result |
| --- | --- |
| `speechRecognitionNoticesClassifyRejectedUtterancesAndKeepFaultsAsErrors`: listed codes, unlisted codes, capability errors and a wrapped underlying error | Passed. |
| `speechRecognitionFailureReportsAndNextUtteranceStillPublishes`: a `RecogRejected` utterance shows the localized toast and `confused`, publishes an empty final without failure and no `agent.error`; a capability failure keeps the error; the next utterance is recognized | Passed (2 cases). |
| `confusedEyesAreUnevenAndDistinctFromThinking` | Passed. |
| `builtInBehaviorAssemblyCoversAllAgentCatalogsAndPreservesTypedValidation`, with presentation interaction installing `UI.Toast` as in the app | Passed. |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed. |
| `./scripts/check.sh` | Phase 1: 1,299 tests, 4 failed. Phase 2: 223 passed. |
| `./scripts/build-ios.sh` and device build with resource verification (58 Agent assets) | Succeeded; installed on the iPhone 17 Pro. |

Phase 1 failures:

- `builtInBehaviorAssemblyCoversAllAgentCatalogsAndPreservesTypedValidation` failed because its fixture had no `UI.Toast`. It was fixed and passes.
- `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles` and `twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs` are timing tests that passed when run alone.
- `cancellationPersistsReceivedTextBeforeStoppingProducer` is the known Assistant failure.

## Not run

On-device observation of the toast and the confused face after a rejected utterance.
