# Reply waiting and interruption history

## Request and evidence

The waiting eyes should alternate scale for the full Assistant model request, including the streamed response. Local model preparation supplies an independent loading reason. Display either reason until its owner ends it. Neither caption, playback, nor voice activity owns a waiting reason.

In the November 30 device database, conversation 19 contains interrupted requests 3379 and 3380 with no captured output. Requests 3383 through 3385 have completed HTTP streams whose text deltas spell the reserved interruption marker. Earlier requests included that marker as assistant history.

## Implementation and acceptance

- ConversationState owns the pending request. Resetting expression overlays must preserve its identity. AssistantChatEmission brackets collection with an independent internal Tool. AssistantExecutionSession awaits the UI update before inference and joins cleanup on success, failure and cancellation. RuntimePresentation routes it to the root expression port independently of voice and caption admission. The native sizing layers can animate during a finite expression. Root invalidation clears both reasons.
- On the first caption event of a recognized utterance or admission of typed home input, retire the prior reply caption. Later partials and finalization update only the user slot. Fence stale reply fragments by user-turn identity without cancelling speech or expression execution. The top caption takes its visibility from its own text independently of the bottom-slot notice. Release request waiting on the provider terminal event before draining generated outputs, with cleanup on all error paths. Test streamed text, termination, overlapping preparation, stale caption delivery and same-turn updates.
- AssistantHistoryProjection reconstructs a system message from structured interruption evidence. Retained action text and native tool calls keep their roles. Suppress exact historical echoes of the reserved marker in the model projection while retaining raw evidence in storage.
- AssistantChatWorker preserves native call/result adjacency when queued evidence is truncated. AssistantChatGeneration refreshes its leading instructions while retaining historical system markers and keeping them out of recorded user input. Explain system ownership in both Assistant InputProtocol resources.
- Verify projection for an empty or partially executed reply, both tool-history modes, and a completed echo. Check that skill-aware instruction refresh carries the marker into the request. Update the Assistant workflow and UI conversation READMEs. Physical animation and live model behavior require separate acceptance.

## Validation

The focused request-lifecycle tests passed, including a blocked presentation acknowledgment before model invocation, streaming text, a native Tool completion before transport closure, cancellation, and failures both before and after opening a stream. The broader caption, transcript, request waiting and model preparation filter passed all 74 tests. All five simulator build schemes passed, including the application resource checks. Swift formatting and diff checks passed for the changed files.

The repository-wide check stopped at its production model catalog assertion. The checked-in catalog contains 13 packages and the check expects ten. Physical-device visual acceptance, research-tool regressions and live-model experiments were not run for this change.
