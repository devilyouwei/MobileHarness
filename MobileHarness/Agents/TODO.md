# Agents architecture review

Review one numbered item at a time with the user. Each item is a proposal awaiting a decision. Keep its number stable while other items are removed. Remove an item once its agreed change has been implemented and verified, or once the user explicitly discards it. Delete this file when the last item is removed. Deletion of the file marks completion of the review.

## Execution and communication

- **05. Ordinary inputs and execution receipts share a payload type.** `AgentInput` carries Tool results, Action results and execution lifecycle events. Action completion has both `.actionResult` and `.executionFeedback(.actionFinished)` forms. Review a typed execution-receipt entry point and one terminal representation. Verify owner validation, correlation, duplicate delivery and round settlement, including any custom Agent consumers. [Input payload](Support/Core/AgentInput.swift) · [Delivery adapter](Support/Execution/AgentExecutionFeedbackDelivery.swift) · [Assistant receiver](Assistant/Workflow/AssistantChatRoundFeedback.swift)

## Local state and control

- **06. VisionPerception wraps camera presentation state as an input message.** The UI listener packages busy state, preview identity and saved media identity into `CameraStateObservation`. The receiver branches directly to a state update before ordinary classification. Review direct snapshot updates and the corresponding camera classification branch. Verify sequence checks, listener shutdown and continued admission of user shutter requests. [UI listener](VisionPerception/Input/VisionPerceptionUI.swift) · [Classification](VisionPerception/Input/CameraSignalSelection.swift) · [State update](VisionPerception/Workflow/VisionRequestWorkflow.swift)

- **07. Host interruption enters Assistant as an observation.** The execution session wraps host interrupt and cancel commands in an `assistant.control` message and calls the ordinary receive method. Review a typed lifecycle entry point. Verify that host interruption still joins cleanup and that peer-originated interruptions still use their authenticated Gateway route. [Host caller](Assistant/AssistantExecutionSession.swift) · [Control payload](Assistant/Workflow/AssistantSessionControl.swift) · [Receiver](Assistant/Input/AssistantChatInput.swift)

- **08. SpeechPerception creates a text input for its own listening update.** Applying listening policy creates a new `AgentInput` with the text `Listening policy` solely to issue a local Tool call. Review deriving execution context from the originating request. Verify session, parent request, generation and revision correlation. [Listening policy application](SpeechPerception/SpeechPerceptionAgent.swift)

## Scheduling metadata and file ownership

- **09. Agent-side channel mirrors and old caption terminology remain.** Review `ActionRegistration.defaultChannel`, `InternalAction.channel`, `ActionCall.channel`, the registry's channel set and the channel written into Assistant capability snapshots. Update the references to a Caption lane and registration-owned lanes. Preserve old history readability, sender ordering, completed function-token tracking and diagnostics for the actual lane selected by Actions. [Registration](Support/Core/Capability/ActionRegistration.swift) · [Registry](Support/Core/Capability/CapabilityRegistry.swift) · [Call](Support/Core/Output/AgentOutput.swift) · [Snapshot](Assistant/Workflow/AssistantConversationPersistence.swift) · [Caption comments](Assistant/Workflow/AssistantChatWorker.swift) · [Module guide](README.md)

- **10. Gateway-named composition also owns execution bindings.** The Gateway ports and assembly expose the peer transport alongside the Actions execution engine and feedback router. Review names and placement so callers can identify the direct execution boundary. Verify peer delivery and local execution separately. [Ports](AgentGatewayPorts.swift) · [Assembly](Support/AgentGatewayAssembly.swift)

- **11. A settings Signals file also settles Tool results.** Review placing `settleSettingsOrDeviceCall` with ApplicationControl execution work. Preserve pending-call correlation, error reporting and follow-up presentation. [Settlement implementation](ApplicationControl/Workflow/ApplicationSettingsSignals.swift)

## Cleanup candidates

- **12. Verify consumers of the public `AssistantContextBuilder`.** The repository's generation path uses `AssistantChatRequestBuilder`. Check external API use before deciding whether to remove the unused builder. [Candidate](Assistant/Input/AssistantSignalSelection.swift) · [Active generation path](Assistant/Workflow/AssistantChatGeneration.swift)

- **13. Verify consumers of the public `ActionResultInbox`.** Only tests instantiate it in this repository. Decide whether it supports external custom Agents or belongs in test support. Preserve the receipt deduplication behavior exercised by those clients. [Inbox](Support/Core/Runtime/ActionResultInbox.swift) · [Lifecycle test](../../Tests/Actions/Execution/ActionLifecycleTests.swift)

- **14. `recordSignal` ignores its disposition argument.** Review removing the parameter from evidence recording and its callers. Keep classification with the role that applies admission policy. Verify evidence recording and batch consumption. [Repository method](Support/Context/AgentContextRepository.swift)
