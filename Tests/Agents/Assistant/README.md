# Assistant tests

FunctionTokenParserTests and SentenceFunctionTests exercise the shared pair and logical call limits, including the first rejected group or sentence.

## Static instruction growth limits

PromptTemplateTests bounds the assembled Assistant static instruction/catalog text to fewer than 26,000 UTF-8 bytes for base Skills and 40,000 with Photography. These thresholds measure static instruction growth. Dynamic State and complete-request limits are checked separately.

## Prompt ownership coverage

The communication fixture supplies peer and conversation services through the live worker’s Channel. ListeningModeTests invokes the Speech Action through both native and model paths and checks quiet Chat admission and wake behavior.

AgentConfigurationTests check packaged role metadata, unknown fields and identity mismatches. The resource coverage in PromptTemplateTests matches each role package, including Assistant’s delegation and State media templates to the bytes read from the Agents bundle and compiles packaged templates. Writer prompt cases check content and recovery templates. Task, cancellation, library and Writer workflow tests cover execution independently of prompt assets. The opt-in `MH_ASSISTANT_WRITER_ROUTING=1` smoke case uses the existing smoke provider configuration to check the parsed Writer delegation for four independent Chinese requests.

PromptTemplateTests also checks the Assistant system message order: input, output, the Actions Shell guide, the tree directly after it, then the peer list. It checks the positive and negative Shell XML examples with the production parser, text mapping and mounted catalog in both languages. Node guide tests check scope filtering, alias rendering and localized workflows.

## Files

- [AssistantChatTests.swift](AssistantChatTests.swift) checks the stable leading policy and declarations and a separate current State before user text. In both duplex modes, missing and foreign round IDs must fail without consuming the valid native result. Late duplicates must also fail.
- [ConversationHistoryTests.swift](ConversationHistoryTests.swift) verifies restored message order, retained replies, interruption markers, filtered Action results after interrupted and failed requests across SQLite reopen and native tool pairing.
- [FunctionTokenParserTests.swift](FunctionTokenParserTests.swift)
- [HistoryIntentTests.swift](HistoryIntentTests.swift) drives conversation replacement through ApplicationControl, Assistant and Memory with a registered owner and a live task Node. It covers cancellation before archival, retained dialogue, per-role task transitions, terminal result protection, native history reads through a separate task boundary reader, cross-page task boundaries across execution sessions, missing producer metadata and the original request order after reopening SQLite. ConversationHistoryTests verifies the upgrade of multiple pending sessions to one current task per owner while retaining older records and request references.
- [InputDecisionTests.swift](InputDecisionTests.swift) verifies the shared bilingual context, compact native question, complete latest utterance after a long reply, streamed Chat Boolean decoding and rejection of malformed results. [ListeningModeTests.swift](ListeningModeTests.swift) checks that quiet wake keeps its own prompt on the same provider.
- [InteractionPipelineTests.swift](InteractionPipelineTests.swift) checks device requests, environment ordering and isolation of model preparation from ordinary output requests.
- [PromptTemplateTests.swift](PromptTemplateTests.swift)
- [ResourceHostFailureTests.swift](ResourceHostFailureTests.swift)
- [ResourceIntentTests.swift](ResourceIntentTests.swift)
- [ResourceObservationTests.swift](ResourceObservationTests.swift)
- [ResourcePresentationTests.swift](ResourcePresentationTests.swift)
- [SentenceFunctionTests.swift](SentenceFunctionTests.swift)

[AssistantEvaluationRunnerTests.swift](AssistantEvaluationRunnerTests.swift) covers deterministic communication helpers and an opt-in smoke test with one model, one task and at most eight requests. The optional `MH_WORKFLOW_GUIDE_SMOKE=1` case checks preview-only, same-response opening and timed capture, speech before capture, and a counted serial performance covering all twelve one-shot expressions. Multi-case and multi-model evaluations belong to experiments.

[AssistantCommunicationFixture.swift](AssistantCommunicationFixture.swift) provides synthetic endpoints for deterministic protocol tests and single-request smoke tests through the Assistant and Gateway.

AssistantChatTests, ConversationHistoryTests and InputDecisionTests acknowledge round opening before observing model work. Batch and retry tests run a synthetic output consumer across attempts. AssistantChatTests verify caption dispatch without an Expression Tool and a single Island completion for text, native output, failure and cancellation. They verify that model errors and session cancellation preserve active tasks. They cover direct cancellation with a full paused queue and rejection of legacy control messages. InputDecisionTests verify that a local runtime observation cannot interrupt, an authorized Gateway publication reaches admission and an undeclared sender is rejected.

InputDecisionTests use a Decision fixture with controlled cleanup to verify that replacement waits for cancellation, only the latest candidate reaches inference, stale results cannot interrupt, and input handling recovers after timeout or exit. Agent integration tests check that superseded inputs enter the next batch. Physical-device cancellation of Laya/CoreAI inference requires separate validation.

Listening consent regressions cover stopping a reply with a gesture, revoking consent during a post-interruption wait, reopening before an old reply cancellation, rejecting stale consent, and dismissing a genuine capture recovery notice on stop. Scripted Chat checks that a stopped queue loses its old text and accepts new text. InputDecisionTests covers 32 combined ASR finals, one temporary retry member, rejection on repeated failure, successful recovery, the localized boundary, per-member counts, late capture rejection and explicit reopening of speaking. ListeningModeTests also exercise a Writer completion after the capture inactivity timeout in both duplex modes, including speech and rendered caption agreement, stale conversations and duplicate reports.

Wake-name interruption coverage checks a command in one final or a separate final, an isolated call, delayed cleanup, deletion of the saved profile during cleanup, withdrawal of listening consent, and microphone replacement. It observes model requests and saved playback file IDs through the Assistant output stream. A separate wake endpoint submits the internal playback Tool after cleanup and before the continuation window settles.

Interruption history regressions check that text tokens require both speech and caption receipts, incomplete middle tokens are omitted, and paired tokens preserve both boundaries after successful completion. They also inspect SQLite replies and model request logs before and after opening a database with legacy marker fields.
