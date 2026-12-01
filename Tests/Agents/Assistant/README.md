# Assistant tests

## Static instruction growth limits

PromptTemplateTests bounds the assembled Assistant static instruction/catalog text to fewer than 26,000 UTF-8 bytes for base Skills and 40,000 with Photography. These thresholds measure static instruction growth. Dynamic State and complete-request limits are checked separately.

## Prompt ownership coverage

AgentConfigurationTests cover localized role and Skill Markdown, structured role metadata, unknown fields and identity mismatch. PromptTemplateTests cover instance-permission filtering, exclusion of unsupported peers and private instructions, generic peer Task teaching, and Writer format/retry templates. The expression and wait regression parses the English and Simplified Chinese BasicInteraction examples through the Assistant generator and checks the order of speech, expressions, standalone timers and paired boundaries. It checks that one expression encloses an entire count, each expression in a spoken sequence encloses its own speech and captions, and a silent sequence uses one-shot Actions. Existing task, cancellation, library and Writer workflow tests exercise the execution boundary independently of public descriptions.

## Files

- [AssistantChatTests.swift](AssistantChatTests.swift)
- [ConversationHistoryTests.swift](ConversationHistoryTests.swift)
- [FunctionTokenParserTests.swift](FunctionTokenParserTests.swift)
- [HistoryIntentTests.swift](HistoryIntentTests.swift)
- [InputDecisionTests.swift](InputDecisionTests.swift)
- [InteractionPipelineTests.swift](InteractionPipelineTests.swift)
- [PromptTemplateTests.swift](PromptTemplateTests.swift)
- [ResourceHostFailureTests.swift](ResourceHostFailureTests.swift)
- [ResourceIntentTests.swift](ResourceIntentTests.swift)
- [ResourceObservationTests.swift](ResourceObservationTests.swift)
- [ResourcePresentationTests.swift](ResourcePresentationTests.swift)
- [SentenceFunctionTests.swift](SentenceFunctionTests.swift)

[AssistantEvaluationRunnerTests.swift](AssistantEvaluationRunnerTests.swift) covers deterministic communication helpers and an opt-in smoke test with one model, one task and at most eight requests. Multi-case and multi-model evaluations belong to experiments.

[AssistantCommunicationFixture.swift](AssistantCommunicationFixture.swift) provides synthetic endpoints for deterministic protocol tests and single-request smoke tests through the Assistant and Gateway.

InputDecisionTests use a Decision fixture with controlled cleanup to verify that replacement waits for cancellation, only the latest candidate reaches inference, stale results cannot interrupt, and input handling recovers after timeout or exit. Agent integration tests check that superseded inputs enter the next batch. Physical-device cancellation of Laya/CoreAI inference requires separate validation.

Listening consent regressions cover stopping a reply with a gesture, revoking consent during a post-interruption wait, reopening before an old reply cancellation, rejecting stale consent, and dismissing a genuine capture recovery notice on stop. A synthetic chat verifies that queued text continues after cleanup.

Wake-name interruption coverage checks a command in one final or a separate final, an isolated call, delayed cleanup, withdrawal of listening consent, and microphone replacement. It observes model requests and saved playback file IDs through the Assistant output stream. A separate wake endpoint submits the internal playback Tool after cleanup and before the continuation window settles.

Interruption history regressions check that text tokens require both speech and caption receipts, incomplete middle tokens are omitted, and paired tokens preserve both boundaries after successful completion. They also inspect SQLite replies and model request logs before and after opening a database with legacy marker fields.
