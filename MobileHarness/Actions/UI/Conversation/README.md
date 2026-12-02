# Conversation presentation

ConversationPresentationController applies conversation updates to the active UI session. It checks the generation before forwarding a caption, voice-state update or presentation effect.

Agents authorizes calls before Gateway admission. Actions owns execution and UI owns the rendered state.

| File | Responsibility |
| --- | --- |
| [CaptionActions.swift](CaptionActions.swift) | Validate caption arguments and invoke the presentation port. |
| [ConversationPresentation.swift](ConversationPresentation.swift) | Track recognition and reply identities and reject stale or cancelled updates. |
| [ConversationPresentationController.swift](ConversationPresentationController.swift) | Deliver accepted text and voice state and join expression acknowledgments. |
| [VoicePresentationHandling.swift](../../Support/Contracts/VoicePresentationHandling.swift) | Declare the session presentation interface. |
| [VoiceStateActions.swift](VoiceStateActions.swift) | Validate voice status and submit it for display. |

SpeechPerception replaces or finalizes the user transcript. ASR and typed home input can update the user slot while Assistant continues appending to the current reply. A beginReplyTurn for a different user turn retires the previous reply and clears its slot. The UI keeps the latest 32 retired reply turn IDs to fence a delayed begin. Reply fragments also require the active caption owner.

Assistant establishes its reply identity with beginReplyTurn. The source sequence ledger admits up to 32 producers. Future updates must match the current turn, source, request and group. A continuation in the same user turn retains the text already displayed. Caption retirement leaves admitted playback under its execution owner. Recognition restart resets the recognition fence.

The independent request-wait Tool goes directly to the root expression port. See [UI domain](../README.md) and [Actions](../../README.md).
