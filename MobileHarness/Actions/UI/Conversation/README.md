# Conversation presentation

The controller validates the UI generation and active session before forwarding captions, voice status and expression effects to UI. Agents authorizes calls before Gateway admission. Actions owns execution and UI owns the rendered state.

| File | Responsibility |
| --- | --- |
| [CaptionActions.swift](CaptionActions.swift) | Validate caption arguments and invoke the presentation port. |
| [ConversationPresentation.swift](ConversationPresentation.swift) | Track recognition and reply identities and reject stale or cancelled updates. |
| [ConversationPresentationController.swift](ConversationPresentationController.swift) | Deliver accepted text and voice state and join expression acknowledgments. |
| [VoicePresentationHandling.swift](../../Support/Contracts/VoicePresentationHandling.swift) | Declare the session presentation interface. |
| [VoiceStateActions.swift](VoiceStateActions.swift) | Validate voice status and submit it for display. |

SpeechPerception replaces or finalizes the user transcript. The first accepted transcript event in a new utterance clears the preceding reply caption once. Voice phase and partial transcript updates cannot clear that reply again. Typed home input uses the same caption boundary on acceptance. The UI keeps the latest 32 retired caption turn IDs to fence a delayed begin. Reply fragments also require the active caption owner.

Assistant establishes its reply identity with beginReplyTurn. The source sequence ledger admits up to 32 producers. Future updates must match the current turn, source, request and group. A continuation in the same user turn retains the text already displayed. Caption retirement leaves admitted playback under its execution owner. Recognition restart resets the recognition fence.

The independent request-wait Tool goes directly to the root expression port. See [UI domain](../README.md) and [Actions](../../README.md).
