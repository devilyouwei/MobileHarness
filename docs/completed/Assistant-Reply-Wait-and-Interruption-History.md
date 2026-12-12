# Reply waiting and interruption history

## Request and evidence

The waiting eyes should alternate scale for the full Assistant model request, including the streamed response. Local model preparation supplies an independent loading reason. Display either reason until its owner ends it. Neither caption, playback, nor voice activity owns a waiting reason.

In the November 30 device database, conversation 19 contains interrupted requests 3379 and 3380 with no captured output. Requests 3383 through 3385 have completed HTTP streams whose text deltas spell the reserved interruption marker. Earlier requests included that marker as assistant history.

## Implementation and acceptance

- ConversationState owns the pending request. Resetting expression overlays must preserve its identity. AssistantChatEmission brackets collection with an independent internal Tool. AssistantExecutionSession awaits the UI update before inference and joins cleanup on success, failure and cancellation. RuntimePresentation routes it to the root expression port independently of voice and caption admission. The native sizing layers can animate during a finite expression. Root invalidation clears both reasons.
- ASR and typed input update only the user caption. ConversationState keeps the preceding reply visible and accepts its fragments until AssistantChatEmission emits beginReplyTurn at provider dispatch for a different user turn. A provider without a dispatch callback establishes dispatch on its first generation evidence. Preparing, queuing or failing before dispatch preserves both caption owners. Direct replies establish ownership when emitted. Same-turn continuations keep the accumulated reply. Test recognition during streaming, typed admission, pre-dispatch failure and delayed reply fragments. Document these boundaries in the UI conversation, Actions presentation and listening, and Assistant output READMEs.
- AssistantHistoryProjection reconstructs a system message from structured interruption evidence. Retained action text and native tool calls keep their roles. Suppress exact historical echoes of the reserved marker in the model projection while retaining raw evidence in storage.
- AssistantChatWorker preserves native call/result adjacency when queued evidence is truncated. AssistantChatGeneration refreshes its leading instructions while retaining historical system markers and keeping them out of recorded user input. Explain system ownership in both Assistant InputProtocol resources.
- Verify projection for an empty or partially executed reply, both tool-history modes, and a completed echo. Check that skill-aware instruction refresh carries the marker into the request. Update the Assistant workflow and UI conversation READMEs. Physical animation and live model behavior require separate acceptance.

## Persisted reply whitespace

SQLiteAssistantMessagePersistence trims the assembled Assistant message body at the database boundary. AssistantHistoryStore applies the same rule to retained interruption text. Preserve the original generation for UTF-8 range settlement when trimming changes the body. Document the contract in the AssistantMessages README and verify fragment boundaries and reopened history in SQLiteRecordTests.

## Validation

The focused request-lifecycle tests passed, including a blocked presentation acknowledgment before model invocation, streaming text, a native Tool completion before transport closure, cancellation, and failures both before and after opening a stream. The broader caption, transcript, request waiting and model preparation filter passed all 74 tests. All five simulator build schemes passed, including the application resource checks. Swift formatting and diff checks passed for the changed files.

The repository-wide check stopped at its production model catalog assertion. The checked-in catalog contains 13 packages and the check expects ten. Physical-device visual acceptance, research-tool regressions and live-model experiments were not run for this change.

For the December 1 caption fix, 44 related Swift tests passed, including ASR during an ongoing reply, typed input admission, dispatch before the first output, failure before dispatch and same-turn ReACT continuations. All five simulator schemes built and the app resource checks passed. The full check again stopped at the model catalog assertion. Physical-device, research-tool and live-model tests were not run for this fix.
