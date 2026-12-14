# Agents tests

These tests cover role runtime, cognition and cross-module workflows. Fixtures replace models, devices, PCM and selected presentation endpoints. Workflows bind the production Actions, Gateway and Storage interfaces where applicable.

Core covers configuration, Actions prompt selection and usage counting, foreground Tasks, communication, failures and generation rounds. Assistant covers conversation, parsing, history and resources. Photographer covers capture and tracking. SpeechPerception covers audio input. Writer covers delegation, editing and publishing.

## Test levels

[Container context tests](Core/ContainerContextTests.swift) exercise scoped State reads, observations, speaking events and task transitions through a real Shell with local storage and a fixed chat fixture.

See the [project test levels](../README.md#测试分层). Mixed rows contain both unit checks and production-component workflows. Use each case’s actual boundary to determine its level.

| Owner | Level | Files or suites |
| --- | --- | --- |
| Assistant | Integration Tests | [AssistantChatTests](Assistant/AssistantChatTests.swift), [ConversationHistoryTests](Assistant/ConversationHistoryTests.swift), [HistoryIntentTests](Assistant/HistoryIntentTests.swift), [InteractionPipelineTests](Assistant/InteractionPipelineTests.swift), [ResourceHostFailureTests](Assistant/ResourceHostFailureTests.swift), [ResourceIntentTests](Assistant/ResourceIntentTests.swift), [ResourceObservationTests](Assistant/ResourceObservationTests.swift), [ResourcePresentationTests](Assistant/ResourcePresentationTests.swift) |
| Assistant | Unit Tests / Integration Tests | [AssistantEvaluationRunnerTests](Assistant/AssistantEvaluationRunnerTests.swift), [FunctionTokenParserTests](Assistant/FunctionTokenParserTests.swift), [InputDecisionTests](Assistant/InputDecisionTests.swift), [ListeningModeTests](Assistant/ListeningModeTests.swift), [PromptTemplateTests](Assistant/PromptTemplateTests.swift) |
| Assistant | Unit Tests | [SentenceFunctionTests](Assistant/SentenceFunctionTests.swift) |
| Core | Unit Tests / Integration Tests | [AgentArchitectureTests](Core/AgentArchitectureTests.swift), [AgentTaskSkillTests](Core/AgentTaskSkillTests.swift), [ContainerContextTests](Core/ContainerContextTests.swift), [ContextCommandTests](Core/ContextCommandTests.swift), [GenerationRoundTests](Core/GenerationRoundTests.swift), [AgentContainerTests](Core/AgentContainerTests.swift) |
| Core | Unit Tests | [AgentConfigurationTests](Core/AgentConfigurationTests.swift), [BehaviorTranslationTests](Core/BehaviorTranslationTests.swift), [GenerationObservationTests](Core/GenerationObservationTests.swift) |
| Core | Integration Tests | [AgentSpecialistTests](Core/AgentSpecialistTests.swift), [CommunicationTests](Core/CommunicationTests.swift), [ContainerFailureTests](Core/ContainerFailureTests.swift), [RuntimeTests](Core/RuntimeTests.swift) |
| Photographer | Unit Tests | [CameraSamplingTests](Photographer/CameraSamplingTests.swift), [EyeTrackingTests](Photographer/EyeTrackingTests.swift) |
| Photographer | Unit Tests / Integration Tests | [PhotoFeedbackTests](Photographer/PhotoFeedbackTests.swift), [PhotographyPipelineTests](Photographer/PhotographyPipelineTests.swift) |
| Photographer | Integration Tests | [PhotographerCameraTests](Photographer/PhotographerCameraTests.swift) |
| SpeechPerception | Unit Tests / Integration Tests | [SoundSourceTests](SpeechPerception/SoundSourceTests.swift), [VoiceTests](SpeechPerception/VoiceTests.swift) |
| SpeechPerception | Integration Tests | [SpeechEnhancementWorkflowTests](SpeechPerception/SpeechEnhancementWorkflowTests.swift) |
| Writer | Integration Tests | [WriterAgentTests](Writer/WriterAgentTests.swift), [WriterEvaluationRunnerTests](Writer/WriterEvaluationRunnerTests.swift) |
| Writer | Unit Tests / Integration Tests | [WriterWorkflowTests](Writer/WriterWorkflowTests.swift) |

## Running and interpreting the tests

Run `./scripts/check.sh` for the default project checks. The serial phase isolates timing-sensitive and native-presentation regressions. See the owning READMEs and [test entry points](../README.md#执行入口) for model, network and device requirements. Report fixture-based and native acceptance results separately.

## Fixture support

[AssistantCommunicationFixture](Assistant/AssistantCommunicationFixture.swift), [ContainerExecutionFixtures](Support/ContainerExecutionFixtures.swift), [DirectInputSupport](Support/DirectInputSupport.swift), [FixedTextChat](Support/FixedTextChat.swift), [FixtureCommunications](Support/FixtureCommunications.swift), [SpeechRequestProbe](Support/SpeechRequestProbe.swift), [WorkflowCatalogFixture](Support/WorkflowCatalogFixture.swift), [WriterCommunicationFixture](Writer/WriterCommunicationFixture.swift) provide fixtures, probes and catalog bindings for their owning targets. Assistant fixtures derive model paths from the compiled Actions tree. The peer fixtures exercise Gateway independently of direct Action and Tool dispatch.

## Related documentation

- [Assistant](Assistant/README.md)
- [Core](Core/README.md)
- [Photographer](Photographer/README.md)
- [SpeechPerception](SpeechPerception/README.md)
- [Support](Support/README.md)
- [Writer](Writer/README.md)

Consumer fixtures bind their static endpoints. Assistant subscribes to Writer at startup and tracks peer tasks by session. Other task initiators own their dynamic subscription handles. Publication waits for admission. Assertions on consumption use observable results or an explicit test flush.
