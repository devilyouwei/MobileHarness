# Speech Recognition Notices

## Status

Implemented; see the [validation report](../../validation/Speech-Recognition-Notices.md). The on-device toast and face have not been checked.

## Problem

When Apple's recognizer rejects one utterance, for example `SFSpeechErrorDomain` code 1 with the description `RecogRejected`, SpeechPerception publishes an empty final with the error text, Assistant emits `agent.error: speech recognition: …` and SpeechPerception also emits `agent.error: speech perception: …`. The execution log then shows an error for what is an ordinary "did not catch that" outcome, and the user sees nothing.

## Behaviour

SpeechPerception classifies each failure of one utterance's recognition. A classified failure is a user-facing notice, not an error:

| Recognizer result | Notice (English / Simplified Chinese) |
| --- | --- |
| `SFSpeechErrorDomain` 1 (internal service error, including `RecogRejected`); legacy `kAFAssistantErrorDomain` 1110 (no speech detected) and 203 (retry) | "I didn't catch that. Please say it again." / "没听清，请再说一遍。" |
| `SFSpeechErrorDomain` 2 (audio could not be read) | "The audio wasn't clear, maybe too much background noise. Please say it again." / "声音不清楚，可能背景太嘈杂，请再说一遍。" |
| `SFSpeechErrorDomain` 12 (timeout) | "That took too long to recognize. Please say it again." / "识别超时，请再说一遍。" |

For a notice SpeechPerception:

1. Publishes the empty final without `failure`, so Assistant ends the turn without `agent.error`.
2. Calls `UI.Toast.show` with the notice in the app language and `Expression.express` with the new `confused` emotion, as internal tool calls.
3. Does not emit `agent.error`. Listening continues as before.

Any other failure, such as an unavailable locale model, a missing parameter, a malformed custom model, cancellation or an unknown error, stays an error with the current output.

`confused` is a transient and persistent emotion like the others: one eye narrowed with a lowered outer corner, the other widened, tilted apart.

## Ownership and files

| File | Change |
| --- | --- |
| `Agents/SpeechPerception/Workflow/SpeechRecognitionNotice.swift` | New: classification and notice keys. |
| `Agents/SpeechPerception/Workflow/SpeechRecognitionWorkflow.swift` | Publishes notices instead of failures for classified errors. |
| `Agents/SpeechPerception/SpeechPerceptionAgent.swift` | Grants `UI.Toast.show` and `Expression.express` as internal tools. |
| `SpeechPerception.bundle/Notices*.json` | Localized notice texts. |
| `Actions/Support/Contracts/ExpressionTypes.swift`, `Actions/Tree/Expression`, `UI/Conversation` | The `confused` emotion and its eye pose. |

## Acceptance

- Tests: classification of each listed code and of unclassified errors; a rejected utterance produces the toast and expression calls and an empty final without failure; the eye pose of `confused`.
- `./scripts/check.sh` and `./scripts/build-ios.sh` pass. The toast and face on device are checked separately.
