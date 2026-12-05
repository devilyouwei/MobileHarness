import Actions
import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import StorageCore
import StorageTasks
import Testing

@testable import Agents
@testable import Gateway

@Test func executionReturnProtocolsCannotBeRegisteredAsPeerMessages() {
    for name in ExecutionFeedback.protocols {
        #expect(CommunicationContracts.standard[name] == nil)
        #expect(throws: CommunicationError.invalidPayload) {
            try CommunicationContracts(additional: [.init(name: name, kind: .observation, validateMessage: { _ in })])
        }
    }
}

@Test func outgoingEvidenceIdentifiesTheProducingAgentAndKeepsThePhysicalInputAsParent() async throws {
    let repository = try AgentContextRepository(
        agent: .visionPerception, scope: UUID().uuidString, state: PoseInferenceContext())
    let parent = AgentInput(id: "frame", sessionID: "camera", payload: .event("frame"))
    let message = try OutgoingAgentMessage(
        message: AgentMessage(contract: "fixture.pose", content: "standing", validate: { _ in }), target: .assistant)
    try await repository.recordOutgoing(message, parent: parent)
    let context = try await repository.snapshot()
    let record = try #require(context.records.first)
    let evidence = try JSONDecoder().decode(OutgoingMessageEvidence.self, from: record.data)
    #expect(context.consumedBatches.isEmpty)
    #expect(evidence.messageID == message.message.id && record.id == message.id)
    #expect(evidence.source == .visionPerception && evidence.target == .assistant)
    #expect(evidence.contract == "fixture.pose" && evidence.parentID == parent.id)
    #expect(evidence.rootID == parent.metadata.rootID && evidence.sessionID == parent.sessionID)
}

@Test func actionToolControlAndLifecycleFeedbackUseDistinctProtocols() {
    let action = ActionResult(
        executionID: nil, owner: .init(agent: .assistant, incarnation: "fixture", sessionID: "session"),
        path: .init(domain: "Fixture", module: "Work", function: "run"), causality: .root(),
        status: .failed, effect: .notStarted, callID: "call", roundID: "round")
    let control = ActionControl(executionID: UUID().uuidString, controlSequence: 1, command: .pause)
    let payloads: [InputPayload] = [
        .executionFeedback(.actionFinished(action)),
        .toolResult(.init(callID: "tool", value: "value", isError: false, roundID: "round")),
        .executionFeedback(.actionControlReceipt(.init(control, status: .applied))),
        .executionFeedback(.roundFinished(.init(id: "round"))),
    ]
    #expect(
        payloads.map { InputMetadata(payload: $0, rootID: "fixture").contract } == [
            "action.result.v1", "tool.result.v1", "action.control.result.v1", "action.execution.event.v1",
        ])
}

@Test func peerRoutesRequireTheOwningEndpointDeclaration() throws {
    let task = "fixture.request.v1"
    let events = "fixture.events.v1"
    let contracts = try CommunicationContracts(additional: [
        .init(name: task, kind: .observation, validateMessage: { _ in }),
        .init(name: events, kind: .observation, isPublication: true, validateMessage: { _ in }),
    ])
    let producer = try fixtureAgentConfiguration(
        "producer",
        communication: .init(
            requests: [task], publications: [.init(channel: "peer.events", protocol: events)],
            subscriptions: [], sendChannels: [task: "peer.request"]))
    let consumer = try fixtureAgentConfiguration(
        "consumer",
        communication: .init(
            requests: [], publications: [], subscriptions: [],
            sendChannels: [task: "peer.request"],
            eventChannels: [events: "peer.events"]))
    let outsider = try fixtureAgentConfiguration("outsider")
    let policy = try CommunicationPolicy(contracts: contracts, configurations: [producer, consumer, outsider])
    #expect(policy.sendChannel(for: task, from: consumer.agentID) == "peer.request")
    #expect(policy.sendChannel(for: task, from: producer.agentID) == nil)
    #expect(policy.sendChannel(for: task, from: outsider.agentID) == nil)
    let filter = AgentEventFilter(
        channel: "peer.events", protocolID: events, sources: [producer.agentID], sessionID: "fixture-session")
    #expect(policy.permitsScopedSubscription(filter, consumer: consumer.agentID))
    #expect(!policy.permitsScopedSubscription(filter, consumer: outsider.agentID))
}

@Test func boundOutputPortsRejectCallsOutsideTheirOwnRoute() async throws {
    let source = AgentID.assistant
    let context = ProcessingContext(sessionID: "fixture-session", source: source.rawValue)
    let peer = OutputEnvelope(
        source: source, context: context,
        output: .communication(
            try OutgoingAgentMessage(
                message: AgentMessage(contract: "fixture.message.v1", content: "hello", validate: { _ in }))))
    let local = OutputEnvelope(
        source: source, context: context,
        output: .toolCall(.init(id: "tool", toolPath: "Fixture.run", arguments: [:])))
    let binding = AgentOutputBinding(
        execution: .init { envelope, _ in
            .init(source: envelope.source, inputID: envelope.inputID, sequence: 1, tool: nil, failure: nil)
        },
        peer: .init(
            submit: { envelope in
                .init(source: envelope.source, inputID: envelope.inputID, sequence: 2, tool: nil, failure: nil)
            }, retireTask: { _ in }, authorizeReceivedTask: { _, _ in {} }))
    await #expect(throws: HarnessError.forbiddenOutput) { try await binding.execution.execute(peer) }
    await #expect(throws: HarnessError.forbiddenOutput) { try await binding.peer.send(local) }
    #expect(try await binding.route(local).sequence == 1)
    #expect(try await binding.route(peer).sequence == 2)
}

private func communicationFixtureContracts() throws -> CommunicationContracts {
    try CommunicationContracts(
        additional: AgentContracts.communication.registered.filter { $0.kind == .observation } + [
            .init(
                name: "fixture.transcript.v1", kind: .observation,
                validateMessage: { message in
                    guard let value = message.perception, message.operation == .submit else {
                        throw CommunicationError.invalidPayload
                    }
                    try value.validate()
                })
        ])
}
extension AgentMessage {
    fileprivate static func requestedTranscript(_ text: String, final: Bool) -> AgentMessage {
        AgentMessage(
            contract: "fixture.transcript.v1", content: PerceptionMessage.transcript(text, final: final),
            operation: .submit, validate: { try $0.validate() })
    }
}

func communicationConfiguration(_ id: String, subscribes: Bool = false, publishes: Bool = false) throws
    -> AgentConfiguration
{
    var channels: [String: [String: Any]] = [:]
    if id == "direct" || id == "producer" {
        channels["fixture.transcript.v1"] = ["type": "send", "name": "configured.direct", "receive": id == "direct"]
    }
    if subscribes || publishes {
        var binding: [String: Any] = ["type": "pubSub", "name": "user.input.speech", "publish": publishes]
        if subscribes {
            binding["sources"] = ["producer"]
            binding["events"] = ["final"]
        }
        channels[SpeechRecognition.contract] = binding
    }
    let bindings = try JSONDecoder().decode(
        [String: AgentChannelBinding].self, from: JSONSerialization.data(withJSONObject: channels))
    let communication = try CommunicationDeclaration(
        channels: bindings, contracts: communicationFixtureContracts())
    return try fixtureAgentConfiguration(id, communication: communication)
}

actor ObservationRecorder: Agent {
    nonisolated let descriptor: AgentDescriptor
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    var inputs: [AgentInput] = []
    var attempts = 0
    var statusCalls = 0
    var lifecycle: AgentLifecycle = .registered
    let reject: Bool
    let blockText: String?
    let ownedExecutions: (any WriterExecutionRepository)?
    nonisolated let admissions = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(16))
    init(id: String, reject: Bool = false, blockText: String? = nil, executions: (any WriterExecutionRepository)? = nil)
    {
        self.ownedExecutions = executions
        self.blockText = blockText
        self.reject = reject
        descriptor = AgentDescriptor(
            category: .cognition, id: AgentID(rawValue: id), name: id, inputs: [.observation], outputs: [])
    }
    func start() { lifecycle = .running }
    func pause() { lifecycle = .paused }
    func resume() { lifecycle = .running }
    func stop() { lifecycle = .stopped }
    func status() -> AgentStatus {
        statusCalls += 1
        return AgentStatus(lifecycle: lifecycle, queuedInputs: 0, processedInputs: inputs.count)
    }
    func receiveRequest(_ request: AgentProtocolRequest) async throws -> AgentRequestReply {
        try await receive(request.input)
        return .init(requestID: request.input.id, reference: request.input.id)
    }
    func receive(_ input: AgentInput) async throws {
        attempts += 1
        guard lifecycle == .running else { throw HarnessError.notRunning }
        guard !reject else { throw HarnessError.queueFull }
        admissions.continuation.yield(input.id)
        if case .transcript(let text, _)? = input.payload.perception, text == blockText {
            try await Task.sleep(for: .seconds(30))
        }
        try Task.checkCancellation()
        if let ownedExecutions, case .observation(let message) = input.payload,
            let signal = message.content(as: AgentTaskSignal.self), signal.kind == .request,
            signal.scope.execution == .background
        {
            let payload = try JSONDecoder().decode([String: String].self, from: signal.data)
            _ = try await ownedExecutions.beginRequest(
                delegateID: signal.scope.id, workspaceID: payload["workspaceID"],
                goal: payload["goal"] ?? signal.goal ?? payload["request"] ?? "",
                input: signal.scope.executor == .writer
                    ? payload["request"] ?? "" : String(decoding: signal.data, as: UTF8.self),
                sourceDialog: nil, agent: signal.scope.executor.rawValue)
        }
        inputs.append(input)
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func eventSubscriptionsDirectDeliveryAndIdentityFencing() async throws {
        let configurations = try [
            communicationConfiguration("producer", publishes: true),
            communicationConfiguration("consumer", subscribes: true), communicationConfiguration("direct"),
        ]
        let policy = try CommunicationPolicy(
            contracts: communicationFixtureContracts(), configurations: configurations)
        let manager = AgentManager()
        let source = ObservationRecorder(id: "producer")
        let consumer = ObservationRecorder(id: "consumer")
        let direct = ObservationRecorder(id: "direct")
        let session = UUID().uuidString
        for agent in [source, consumer, direct] {
            try await manager.register(agent, sessionID: session)
            await agent.start()
        }
        let input = AgentPeerTransport(manager: manager, policy: policy)
        let output = await AgentOutputRouter(
            manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
        for descriptor in await manager.descriptors() {
            _ = try await output.bindOutput(for: manager.agent(descriptor.id))
        }
        let port = try await output.messaging(for: source.descriptor.id)
        let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("source"))
        try await port.publish(.transcript("hello", final: true), parent: parent)
        await input.flushPublications()
        #expect(await consumer.inputs.first?.metadata.origin == .agent)
        #expect(await direct.inputs.isEmpty)
        let sent = try await port.send(
            .requestedTranscript("direct", final: true), parent: parent, to: direct.descriptor.id)
        #expect(sent.requestID == sent.reference)
        #expect(await direct.inputs.first?.metadata.topic == "configured.direct")
        await #expect(throws: CommunicationError.unsupportedContract) {
            try await port.send(
                .requestedTranscript("forbidden", final: true), parent: parent, to: consumer.descriptor.id)
        }
        try await port.publish(.transcript("preview", final: false), parent: parent)
        try await manager.remove(source.descriptor.id)
        await #expect(throws: CommunicationError.staleIncarnation) {
            try await port.publish(.transcript("stale", final: true), parent: parent)
        }
        await manager.stopAll()
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: ["delivered", "rejected", "unobserved"])
func publicationSettlementReportsActualRecipients(scenario: String) async throws {
    let session = UUID().uuidString
    let manager = AgentManager()
    let policy = try CommunicationPolicy(
        contracts: communicationFixtureContracts(),
        configurations: [
            communicationConfiguration("producer", publishes: true),
            communicationConfiguration("consumer", subscribes: true),
        ])
    let source = ObservationRecorder(id: "producer")
    try await manager.register(source, sessionID: session)
    await source.start()
    let consumer = ObservationRecorder(id: "consumer", reject: scenario == "rejected")
    if scenario != "unobserved" {
        try await manager.register(consumer, sessionID: session)
        await consumer.start()
    }
    let outcomes = AsyncStream<(Set<AgentID>, [AgentID: String])>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let input = AgentPeerTransport(
        manager: manager, policy: policy, signals: SignalTransport(),
        publicationSettled: { _, delivered, rejected in outcomes.continuation.yield((delivered, rejected)) })
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
    for descriptor in await manager.descriptors() {
        _ = try await output.bindOutput(for: manager.agent(descriptor.id))
    }
    let port = try await output.messaging(for: source.descriptor.id)
    try await port.publish(
        .transcript("hello", final: true),
        parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent")))
    await input.flushPublications()
    var iterator = outcomes.stream.makeAsyncIterator()
    let (delivered, rejected) = try #require(await iterator.next())
    let consumerID = AgentID(rawValue: "consumer")
    #expect(delivered.contains(consumerID) == (scenario == "delivered"))
    #expect((rejected[consumerID] != nil) == (scenario == "rejected"))
    await output.shutdown()
    await manager.stopAll()
}

private func directFixture(blockText: String? = nil, reject: Bool = false) async throws
    -> (AgentManager, AgentPeerTransport, AgentOutputRouter, AgentMessaging, ObservationRecorder, String)
{
    let policy = try CommunicationPolicy(
        contracts: communicationFixtureContracts(),
        configurations: [
            communicationConfiguration("producer", publishes: true),
            communicationConfiguration("consumer", subscribes: true), communicationConfiguration("direct"),
        ])
    let manager = AgentManager()
    let session = UUID().uuidString
    let source = ObservationRecorder(id: "producer")
    let consumer = ObservationRecorder(id: "consumer")
    let direct = ObservationRecorder(id: "direct", reject: reject, blockText: blockText)
    for agent in [source, consumer, direct] {
        try await manager.register(agent, sessionID: session)
        await agent.start()
    }
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
    for descriptor in await manager.descriptors() { _ = try await output.bindOutput(for: manager.agent(descriptor.id)) }
    return (manager, input, output, try await output.messaging(for: source.descriptor.id), direct, session)
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func directMessagingRejectsExpiredParentWrongSessionAndStoppedTarget() async throws {
        let (manager, _, output, port, target, session) = try await directFixture()
        let payload = InputPayload.text("parent")
        let expired = AgentInput(
            id: UUID().uuidString,
            sessionID: session, payload: payload,
            metadata: InputMetadata(
                payload: payload, rootID: UUID().uuidString, deadline: .now.advanced(by: .seconds(-1))))
        await #expect(throws: CommunicationError.expired) {
            try await port.send(
                .requestedTranscript("hello", final: true), parent: expired, to: .init(rawValue: "direct"))
        }
        await #expect(throws: CommunicationError.scopeClosed) {
            try await port.publish(
                .transcript("wrong session", final: true),
                parent: AgentInput(
                    id: UUID().uuidString, sessionID: UUID().uuidString, payload: payload))
        }
        try await manager.stop(target.descriptor.id)
        let report = try await port.sendResult(
            .requestedTranscript("stopped", final: true),
            parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: payload),
            to: target.descriptor.id)
        #expect(report.delivered.isEmpty && report.rejected[target.descriptor.id] != nil)
        await manager.stopAll()
        await output.shutdown()
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog, .timeLimit(.minutes(1))) func directCallsOverlapAndCancellationBelongsToCaller() async throws
    {
        let (manager, _, output, port, target, session) = try await directFixture(blockText: "block")
        let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent"))
        let first = Task {
            try await port.sendResult(
                .requestedTranscript("block", final: true), parent: parent, to: target.descriptor.id)
        }
        var events = target.admissions.stream.makeAsyncIterator()
        _ = await events.next()
        let second = try await port.sendResult(
            .requestedTranscript("second", final: true), parent: parent, to: target.descriptor.id)
        #expect(second.delivered == [target.descriptor.id])
        #expect(await target.inputs.count == 1)
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        // Cancelling the first call does not retract the second accepted message.
        #expect(await target.inputs.count == 1)
        let third = try await port.sendResult(
            .requestedTranscript("third", final: true), parent: parent, to: target.descriptor.id)
        #expect(third.delivered == [target.descriptor.id])
        await manager.stopAll()
        await output.shutdown()
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog, .timeLimit(.minutes(1))) func directOutputCapacityRejectsAndRecoversAfterCallerCancellation()
        async throws
    {
        let (manager, _, output, port, target, session) = try await directFixture(blockText: "block")
        let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent"))
        var tasks: [Task<DeliveryReport, Error>] = []
        var events = target.admissions.stream.makeAsyncIterator()
        for _ in 0..<16 {
            tasks.append(
                Task {
                    try await port.sendResult(
                        .requestedTranscript("block", final: true), parent: parent, to: target.descriptor.id)
                })
            _ = await events.next()
        }
        await #expect(throws: CommunicationError.capacityExceeded) {
            try await port.send(.requestedTranscript("overflow", final: true), parent: parent, to: target.descriptor.id)
        }
        for task in tasks { task.cancel() }
        for task in tasks { await #expect(throws: CancellationError.self) { try await task.value } }
        let report = try await port.sendResult(
            .requestedTranscript("recovered", final: true), parent: parent, to: target.descriptor.id)
        #expect(report.delivered == [target.descriptor.id])
        await manager.stopAll()
        await output.shutdown()
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func publicationReportsReceiverRejectionIndependently() async throws {
        let policy = try CommunicationPolicy(
            contracts: communicationFixtureContracts(),
            configurations: [
                communicationConfiguration("producer", publishes: true), communicationConfiguration("direct"),
                communicationConfiguration("good", subscribes: true),
                communicationConfiguration("full", subscribes: true),
            ])
        let manager = AgentManager()
        let session = UUID().uuidString
        let source = ObservationRecorder(id: "producer")
        let good = ObservationRecorder(id: "good")
        let full = ObservationRecorder(id: "full", reject: true)
        for agent in [source, good, full] {
            try await manager.register(agent, sessionID: session)
            await agent.start()
        }
        let input = AgentPeerTransport(manager: manager, policy: policy)
        let output = await AgentOutputRouter(
            manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
        for descriptor in await manager.descriptors() {
            _ = try await output.bindOutput(for: manager.agent(descriptor.id))
        }
        let port = try await output.messaging(for: source.descriptor.id)
        try await port.publish(
            .transcript("hello", final: true),
            parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent")))
        await input.flushPublications()
        #expect(await good.inputs.count == 1)
        #expect(await full.inputs.isEmpty)
        await manager.stopAll()
        await output.shutdown()
    }
}

@Test(.actionCatalog) func assistantSubscribesOnlyToFinalASRInTheSharedTopic() throws {
    let policy = try CommunicationPolicy(
        contracts: communicationFixtureContracts(), configurations: AgentConfigurations.all())
    let assistant = try #require(policy.agents[.assistant])
    let speech = try #require(policy.agents[AgentID(rawValue: "speechPerception")])
    let session = UUID().uuidString
    func signal(final: Bool, source: String = "speechPerception", topic: String = "user.input.speech") -> AgentInput {
        let id = UUID().uuidString
        let payload = InputPayload.observation(.transcript("hello", final: final))
        return AgentInput(
            id: id, sessionID: session, payload: payload,
            metadata: .init(payload: payload, source: source, origin: .agent, rootID: id, topic: topic))
    }

    let final = signal(final: true)
    #expect(policy.destinations(for: final) == [.assistant])
    #expect(policy.acceptsPublication(final, target: .assistant))
    #expect(!policy.accepts(final, target: .assistant))
    let runtime = AgentInput(
        id: UUID().uuidString, sessionID: final.sessionID, payload: final.payload,
        metadata: .init(payload: final.payload, source: "runtime", origin: .runtime, rootID: final.id))
    #expect(!policy.accepts(runtime, target: .assistant))
    #expect(policy.destinations(for: signal(final: false)).isEmpty)
    #expect(policy.destinations(for: signal(final: true, source: "writer")).isEmpty)
    #expect(policy.destinations(for: signal(final: true, topic: "user.input.speech.v1")).isEmpty)
    #expect(
        Set(speech.publications.map(\.protocol)) == [
            ListeningPolicyChange.contract, SpeechRecognition.contract, SpeechActivity.contract,
            SpeechKeywordMatch.contract,
            "perception.audio.source.v1",
        ])
    #expect(assistant.publications == [.init(channel: "agent.task", protocol: "agent.task.events.v1")])
    #expect(speech.subscriptions.isEmpty)
    let inputs = assistant.subscriptions.filter { $0.sources == [AgentID.speechPerception.rawValue] }
    #expect(
        Set(inputs.map(\.protocol)) == [
            ListeningPolicyChange.contract, SpeechRecognition.contract, SpeechActivity.contract,
            SpeechKeywordMatch.contract,
        ])
    #expect(
        assistant.subscriptions.first { $0.protocol == AssistantInterrupt.contract }?.sources == [
            AgentID.applicationControl.rawValue
        ])

    #expect(
        assistant.subscriptions.contains {
            $0.protocol == UserTextInput.contract && $0.sources == ["applicationControl"]
        })
    #expect(policy.sendChannel(for: NewConversationRequest.contract, from: .applicationControl) == "conversation.new")
    #expect(policy.sendChannel(for: UserTextInput.contract, from: .applicationControl) == nil)
    #expect(policy.sendChannel(for: ListeningPolicyChange.contract, from: .speechPerception) == nil)
    #expect(Set(assistant.requests) == [NewConversationRequest.contract, AgentTaskQuestion.contract])
    #expect(policy.sendChannel(for: AgentTaskQuestion.contract, from: .writer) == "agent.task.ask")
    #expect(
        try AgentConfigurations.load(named: "Assistant").restrictingCommunication(to: [], contracts: policy.contracts)
            .executionFeedback == [
                ExecutionFeedback.contract, ExecutionFeedback.actionResultContract,
                ExecutionFeedback.toolResultContract,
                ExecutionFeedback.controlResultContract,
            ])
    #expect(assistant.subscriptions.contains { $0.channel == "agent.interruption" })
}

@Test(.actionCatalog) func communicationSchemaRejectsOldVersionsFieldsAndInvalidPublicationPairs() throws {
    let config = try communicationConfiguration("receiver")
    #expect(config.agentID.rawValue == "receiver")
    let data = try AgentConfigurations.data(AgentConfigurations.roleAsset("Assistant", "Agent.json"))
    var root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    root["version"] = 9
    #expect(throws: AgentConfigurationError.unsupportedVersion(9)) {
        try AgentConfigurations.decodeResource(JSONSerialization.data(withJSONObject: root), expectedID: .assistant)
    }
    root["version"] = 17
    root["signals"] = [:] as [String: String]
    #expect(throws: AgentConfigurationError.invalidFormat) {
        try AgentConfigurations.decodeResource(JSONSerialization.data(withJSONObject: root), expectedID: .assistant)
    }
    for producer in [false, true] {
        let configurations =
            try [communicationConfiguration("receiver", subscribes: true)]
            + (producer ? [communicationConfiguration("producer")] : [])
        #expect(throws: CommunicationError.unauthorized) {
            try CommunicationPolicy(contracts: communicationFixtureContracts(), configurations: configurations)
        }
    }
    let policy = try CommunicationPolicy(
        contracts: communicationFixtureContracts(),
        configurations: [
            communicationConfiguration("receiver", subscribes: true),
            communicationConfiguration("producer", publishes: true),
        ])
    #expect(policy.agents[.init(rawValue: "receiver")]?.subscriptions.count == 1)

}

@Test(.actionCatalog) func domainValueErrorsPreserveCommunicationAdmissionRejection() throws {
    #expect(throws: SpeechValidationError.invalidRequest) { try AssistantSpeechOutput.validate(text: "") }
    #expect(throws: VisionValidationError.invalidObservation) {
        try PoseObservation(width: 0, height: 480, sequence: 1, timestamp: 0, rotation: 0, people: [])
    }
    // Codable construction does not use the validating initializer: transport must still validate.
    let pose = try JSONDecoder().decode(
        PoseObservation.self,
        from: Data("{\"width\":0,\"height\":480,\"sequence\":1,\"timestamp\":0,\"rotation\":0,\"people\":[]}".utf8))
    #expect(throws: CommunicationError.invalidPayload) { try AgentMessage.pose(pose).validatedSize() }
    let valid = AgentMessage.transcript("hello", final: true)
    #expect(
        try JSONDecoder().decode(SpeechRecognition.self, from: valid.encodedContent())
            == SpeechRecognition(.final, text: "hello", generation: nil))
    #expect(try valid.validatedSize() > 0)
}

private struct RegisteredFixtureMessage: Codable, Sendable, Equatable { let value: Int }
private func registeredFixtureContract(
    startsNewWork: Bool = false, maximumBytes: Int = 64
) -> CommunicationContract {
    CommunicationContract(
        name: "fixture.custom.v1", kind: .observation, isPublication: true, maximumBytes: maximumBytes,
        startsNewWork: startsNewWork,
        validateMessage: { message in
            guard let value = message.content(as: RegisteredFixtureMessage.self), value.value >= 0 else {
                throw CommunicationError.invalidPayload
            }
        })
}
private func registeredFixtureConfiguration(
    _ id: String, contracts: CommunicationContracts, publishes: Bool
) throws -> AgentConfiguration {
    let protocolID = "fixture.custom.v1"
    let channel = "configured.events"
    let communication = CommunicationDeclaration(
        requests: [],
        publications: publishes ? [.init(channel: channel, protocol: protocolID)] : [],
        subscriptions: publishes ? [] : [.init(channel: channel, protocol: protocolID, sources: ["producer"])])
    try communication.validate(contracts: contracts)
    return try fixtureAgentConfiguration(id, communication: communication)
}

extension LiveRuntimeTests {
    @Test(.actionCatalog, arguments: [false, true])
    func registeredMessagesRouteAndUseDeclaredDeadlinePolicy(startsNewWork: Bool) async throws {
        let contracts = try CommunicationContracts(additional: [registeredFixtureContract(startsNewWork: startsNewWork)]
        )
        let policy = try CommunicationPolicy(
            contracts: contracts,
            configurations: [
                registeredFixtureConfiguration("producer", contracts: contracts, publishes: true),
                registeredFixtureConfiguration("receiver", contracts: contracts, publishes: false),
            ])
        let manager = AgentManager()
        let session = UUID().uuidString
        let producer = ObservationRecorder(id: "producer")
        let receiver = ObservationRecorder(id: "receiver")
        for agent in [producer, receiver] {
            try await manager.register(agent, sessionID: session)
            await agent.start()
        }
        let gateway = AgentPeerTransport(manager: manager, policy: policy)
        let output = await AgentOutputRouter(
            manager: manager, requests: gateway, tools: ToolRegistry(), policy: policy, sink: { _ in })
        for descriptor in await manager.descriptors() {
            _ = try await output.bindOutput(for: manager.agent(descriptor.id))
        }
        let port = try await output.messaging(for: producer.descriptor.id)
        let payload = InputPayload.event("parent")
        let expired = AgentInput(
            id: UUID().uuidString,
            sessionID: session, payload: payload,
            metadata: InputMetadata(
                payload: payload, rootID: UUID().uuidString, deadline: .now.advanced(by: .seconds(-1))))
        let content = RegisteredFixtureMessage(value: 7)
        let message = AgentMessage(contract: "fixture.custom.v1", content: content, validate: { _ in })
        if startsNewWork {
            try await port.publish(message, parent: expired)
        } else {
            await #expect(throws: CommunicationError.expired) { try await port.publish(message, parent: expired) }
            try await port.publish(
                message, parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: payload))
        }
        await gateway.flushPublications()
        let delivered = try #require(await receiver.inputs.first)
        guard case .observation(let received) = delivered.payload else {
            Issue.record("Missing generic message")
            return
        }
        #expect(delivered.metadata.topic == "configured.events")
        #expect(received.content(as: RegisteredFixtureMessage.self) == content)
        #expect(received.perception == nil)
        #expect(delivered.metadata.deadline == nil)
        await manager.stopAll()
    }
}

@Test(.actionCatalog) func registeredSchemasRejectUnknownSpoofedOversizedAndInvalidAssembly() throws {
    let contracts = try CommunicationContracts(additional: [registeredFixtureContract()])
    let spoof = AgentMessage(contract: "fixture.custom.v1", content: "wrong type", validate: { _ in })
    #expect(throws: CommunicationError.invalidPayload) { try contracts.validatedSize(spoof) }
    let invalid = AgentMessage(
        contract: "fixture.custom.v1", content: RegisteredFixtureMessage(value: -1), validate: { _ in })
    #expect(throws: CommunicationError.invalidPayload) { try contracts.validatedSize(invalid) }
    let unknown = AgentMessage(
        contract: "fixture.unknown", content: RegisteredFixtureMessage(value: 1), validate: { _ in })
    #expect(throws: CommunicationError.unsupportedContract) { try contracts.validatedSize(unknown) }
    let tiny = try CommunicationContracts(additional: [registeredFixtureContract(maximumBytes: 4)])
    let large = AgentMessage(
        contract: "fixture.custom.v1", content: RegisteredFixtureMessage(value: 1), validate: { _ in })
    #expect(throws: CommunicationError.invalidPayload) { try tiny.validatedSize(large) }
    #expect(throws: CommunicationError.invalidPayload) {
        try CommunicationContracts(additional: [CommunicationContract(name: "fixture.custom", kind: .text)])
    }
    #expect(throws: CommunicationError.invalidPayload) {
        try CommunicationContracts(additional: [registeredFixtureContract(), registeredFixtureContract()])
    }
    #expect(throws: CommunicationError.invalidPayload) {
        try CommunicationContracts(additional: [registeredFixtureContract(maximumBytes: -1)])
    }
    #expect(throws: CommunicationError.invalidPayload) {
        try CommunicationContracts(additional: [CommunicationContract(name: "fixture.custom", kind: .observation)])
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog, .timeLimit(.minutes(1)))
    func publicationReturnsBeforeSubscribersFinishAndShutdownJoinsDelivery()
        async throws
    {
        let session = UUID().uuidString
        let manager = AgentManager()
        let policy = try CommunicationPolicy(
            contracts: communicationFixtureContracts(),
            configurations: [
                communicationConfiguration("producer", publishes: true),
                communicationConfiguration("consumer", subscribes: true), communicationConfiguration("direct"),
            ])
        let source = ObservationRecorder(id: "producer")
        let receiver = ObservationRecorder(id: "consumer", blockText: "blocked")
        for agent in [source, receiver] {
            try await manager.register(agent, sessionID: session)
            await agent.start()
        }
        let input = AgentPeerTransport(manager: manager, policy: policy)
        let output = await AgentOutputRouter(
            manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
        for descriptor in await manager.descriptors() {
            _ = try await output.bindOutput(for: manager.agent(descriptor.id))
        }
        let port = try await output.messaging(for: source.descriptor.id)
        let started = ContinuousClock.now
        try await port.publish(
            .transcript("blocked", final: true),
            parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent")))
        #expect(started.duration(to: .now) < .seconds(2))
        var admissions = receiver.admissions.stream.makeAsyncIterator()
        #expect(await admissions.next() != nil)
        #expect(await receiver.inputs.isEmpty)
        // A missing subscriber is a valid publication; no receipt or producer-history feedback appears.
        try await port.publish(
            .transcript("partial", final: false),
            parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent")))
        #expect(await port.history.snapshot().isEmpty)
        await output.shutdown()
        #expect(await source.status().lifecycle == .running)
        #expect(await receiver.inputs.isEmpty)
        await manager.stopAll()
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
    func publicationDoesNotWaitForAppObserverOrTurnItsFailureIntoAReceipt(blocking: Bool) async throws {
        let session = UUID().uuidString
        let manager = AgentManager()
        let policy = try CommunicationPolicy(
            contracts: communicationFixtureContracts(),
            configurations: [
                communicationConfiguration("producer", publishes: true),
                communicationConfiguration("consumer", subscribes: true),
                communicationConfiguration("direct"),
            ])
        let producer = ObservationRecorder(id: "producer")
        let consumer = ObservationRecorder(id: "consumer")
        for agent in [producer, consumer] {
            try await manager.register(agent, sessionID: session)
            await agent.start()
        }
        let observed = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let input = AgentPeerTransport(manager: manager, policy: policy)
        let output = await AgentOutputRouter(
            manager: manager, requests: input, tools: ToolRegistry(), policy: policy,
            observedContracts: ["user.input.speech.v1"],
            observeEvent: { value in
                observed.continuation.yield(value.id)
                if blocking { try await Task.sleep(for: .seconds(30)) }
                throw HarnessError.queueFull
            }, sink: { _ in })
        for descriptor in await manager.descriptors() {
            _ = try await output.bindOutput(for: manager.agent(descriptor.id))
        }
        let port = try await output.messaging(for: producer.descriptor.id)
        let start = ContinuousClock.now
        try await port.publish(
            .transcript("hello", final: true),
            parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent")))
        #expect(start.duration(to: .now) < .seconds(2))
        var observations = observed.stream.makeAsyncIterator()
        #expect(await observations.next() != nil)
        var admissions = consumer.admissions.stream.makeAsyncIterator()
        #expect(await admissions.next() != nil)
        #expect(await port.history.snapshot().isEmpty)
        #expect(await producer.inputs.isEmpty)
        await output.shutdown()
        await manager.stopAll()
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog, .timeLimit(.minutes(1)))
    func publicationObserverOverflowRecordsDiagnosticsWithoutBlockingPublisher()
        async throws
    {
        let session = UUID().uuidString
        let manager = AgentManager()
        let policy = try CommunicationPolicy(
            contracts: communicationFixtureContracts(),
            configurations: [
                communicationConfiguration("producer", publishes: true),
                communicationConfiguration("direct"),
            ])
        let producer = ObservationRecorder(id: "producer")
        try await manager.register(producer, sessionID: session)
        await producer.start()
        let diagnostics = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let input = AgentPeerTransport(
            manager: manager, policy: policy,
            publicationFailure: { _, _, error in diagnostics.continuation.yield(String(describing: error)) })
        let output = await AgentOutputRouter(
            manager: manager, requests: input, tools: ToolRegistry(), policy: policy,
            observedContracts: ["user.input.speech.v1"],
            observeEvent: { _ in
                try await Task.sleep(for: .seconds(30))
            }, sink: { _ in })
        for descriptor in await manager.descriptors() {
            _ = try await output.bindOutput(for: manager.agent(descriptor.id))
        }
        let port = try await output.messaging(for: producer.descriptor.id)
        let observations = try await input.observeSignals()
        let start = ContinuousClock.now
        for _ in 0..<129 {
            try await port.publish(
                .transcript("preview", final: false),
                parent: AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("parent")))
        }
        #expect(start.duration(to: .now) < .seconds(2))
        var failures = diagnostics.stream.makeAsyncIterator()
        #expect(await failures.next() != nil)
        var snapshots = observations.makeAsyncIterator()
        let latest = try #require(await snapshots.next())
        #expect(latest.records.allSatisfy { $0.phase != .dropped })
        #expect(await port.history.snapshot().isEmpty)
        await output.shutdown()
        await manager.stopAll()
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func taskPublicationNeverCreatesSubscriptionsOrProbesConsumerReadiness()
    async throws
{
    func configuration(_ id: String) throws -> AgentConfiguration {
        let executor = id == "executor"
        let task = AgentTaskRequest.contract
        let events = AgentTaskSignal.responseContract
        return try fixtureAgentConfiguration(
            id,
            communication: .init(
                requests: executor ? [task] : [],
                publications: executor ? [.init(channel: "agent.task", protocol: events)] : [],
                subscriptions: [], sendChannels: id == "other" ? [:] : [task: "agent.request"],
                eventChannels: [events: "agent.task"]))
    }
    let manager = AgentManager()
    let session = UUID().uuidString
    let requester = ObservationRecorder(id: "requester")
    let executor = ObservationRecorder(id: "executor")
    let other = ObservationRecorder(id: "other")
    for role in [requester, executor, other] {
        try await manager.register(role, sessionID: session)
        await role.start()
    }
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication,
        configurations: [
            configuration("requester"), configuration("executor"), configuration("other"),
        ])
    let signals = SignalTransport()
    let input = AgentPeerTransport(manager: manager, policy: policy, signals: signals)
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: ToolRegistry(), policy: policy, sink: { _ in })
    for role in [requester, executor, other] { _ = try await output.bindOutput(for: role) }
    let requesting = try await output.messaging(for: requester.descriptor.id)
    let publishing = try await output.messaging(for: executor.descriptor.id)
    let scope = AgentTaskScope(
        id: UUID().uuidString, requester: requester.descriptor.id, executor: executor.descriptor.id, sessionID: session)
    let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("request"))
    _ = try await requesting.send(
        AgentTaskSignal(kind: .request, scope: scope, businessContract: "fixture.task", data: Data()).message(),
        parent: parent, to: executor.descriptor.id)
    let event = try AgentTaskContent(text: "progress").signal(.progress, scope: scope).message()
    try await publishing.publish(event, parent: parent)
    await input.flushPublications()
    #expect(await signals.statistics().eventSubscriptions == 0)
    #expect(await requester.inputs.isEmpty)
    #expect(await requester.statusCalls == 0)
    let owned = try await requesting.subscribe(
        .init(
            channel: "agent.task", protocolID: "agent.task.events.v1", sources: [executor.descriptor.id],
            scope: scope.id, sessionID: session))
    await input.flushPublications()
    // Subscribing later never replays the publication that had no consumer.
    #expect(await requester.inputs.isEmpty)
    let unrelated = try await output.messaging(for: other.descriptor.id).subscribe(
        .init(
            channel: "agent.task", protocolID: "agent.task.events.v1", sources: [executor.descriptor.id],
            scope: scope.id, sessionID: session))
    await requester.pause()
    try await publishing.publish(event, parent: parent)
    await input.flushPublications()
    #expect(await requester.inputs.isEmpty)
    #expect(await other.inputs.isEmpty)
    #expect(await requester.statusCalls == 0)
    await requester.resume()
    try await publishing.publish(event, parent: parent)
    await input.flushPublications()
    #expect(await requester.inputs.count == 1)
    #expect(await other.inputs.isEmpty)
    var traces = try await input.observeSignals().makeAsyncIterator()
    let trace = try #require(await traces.next()?.records.last { $0.contract == "agent.task.events.v1" })
    #expect(trace.branches.map(\.target) == [requester.descriptor.id])
    #expect(trace.branches.first?.phase == .accepted)
    await owned.cancel()
    try await publishing.publish(event, parent: parent)
    await input.flushPublications()
    #expect(await requester.inputs.count == 1)
    #expect(await signals.statistics().eventSubscriptions == 1)
    await unrelated.cancel()
    await manager.stopAll()
    await output.shutdown()
    await signals.shutdown()
}
