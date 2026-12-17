# Assistant input recovery

Implemented on 2026-12-17. See the [validation report](../validation/Assistant-Input-Recovery.md) for automated evidence and device acceptance boundaries.

## Admission and dispatch

AssistantChatInput, AssistantChatWorker, AssistantChatGeneration and AssistantChatEmission own the lifetime of a full-duplex input batch. Count original messages for the home queue and role status. A failed preparation waits for fresh user input. Allow one temporary same-session, same-task user message above the ordinary 32-member limit when it can retry the full retained batch. Keep unrelated backlog, peer, text, source and live-work limits bounded. Serialize preparation, prevent a second overflow slot and never replay a dispatched request. On dispatch consume the whole batch. On another pre-dispatch failure report the provider error first, fail and release only the temporary member, preserve the preceding members and wait for a new user input. Ordinary pre-dispatch failures retain all members.

AssistantInputBatch and both Assistant InputProtocol resources separate previously failed members from new messages in the dynamic user text. Preserve attribution, order within each group, and a clear latest correction rule. Do not merge speech fragments across the boundary or add provider errors to the prompt. Preserve normal formatting on fresh requests.

AssistantHistoryStore in Storage/Database/AssistantMessages releases the transient model request and rendered prompt of a failed preparation, keeping the original admitted turn available for replacement. Check the dispatch flag while holding the history write gate. Failed attempts must neither accumulate in memory nor turn a later initial request into an observation. Preserve dispatched invocations and durable logs. Document the operation in the AssistantMessages README and validate the final model request identity and history with Assistant tests.

## Listening lifecycle

AssistantSpeechInterruption and AssistantHostSessionControl handle a close independently of queue admission. Fence old capture, in-flight input and retry completions. Discard all ordinary pending messages for the interaction session including typed, speech, peer and retained batch members. Retire corresponding Work, history, decision jobs, quiet judgements, retry blocks and wait state. Publish updated counts. User revocation retains the existing reply interruption, playback and confirmed execution cleanup path. A model-issued listening stop clears queued input without cancelling its own executing round. Preserve other sessions, durable conversation history, AgentTask, background Writer work, credentials, prompts and runtime issue history.

SpeechPerception publishes explicit manual reactivation through ListeningPolicyChange in AgentContracts. Assistant reopens the speaking gate for that user action. Automatic capture recovery and model changes leave speaking independent. Update the architecture, Agents, SpeechPerception, Assistant Input, Workflow, Output, role and test READMEs as applicable.

## Verification

Use scripted providers in Tests/Agents/Assistant/InputDecisionTests.swift to exercise the full queue, recovery after a failed extra input, receipt boundaries, actual counts, prompt grouping, repeated failure, late callbacks, scoped close and manual reopen. Run focused tests, scripts/check.sh, scripts/build-ios.sh and offline Assistant regressions. Record validation separately from real-model and physical-device acceptance.
