import Actions
import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import StorageCore
import Testing

@testable import Agents

@Test(.actionCatalog) func lifecycleAndBoundedQueue() async throws {
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        capacity: 1, chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello"))
    await #expect(throws: HarnessError.notRunning) { try await agent.receive(input) }
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    try await agent.pause()
    try await agent.receive(input)
    await #expect(throws: HarnessError.queueFull) { try await agent.receive(input) }
    #expect(await agent.status().queuedInputs == 1)
    try await agent.resume()
    #expect(await agent.status().processedInputs == 1)
    await agent.stop()
    await #expect(throws: HarnessError.invalidTransition) { try await agent.start() }
}

@Test(.actionCatalog) func outputOverflowFailsAgent() async throws {
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        outputCapacity: 2,
        chat: FixedTextChat(text: "<express emotion=\"happy\"/><express emotion=\"sad\"/><express emotion=\"love\"/>"),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await agent.start()
    try await agent.receive(
        AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("overflow")))
    try await openFixtureRound(agent)
    for _ in 0..<1000 {
        if await agent.status().lifecycle == .failed { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    #expect(await agent.status().lifecycle == .failed)
    await #expect(throws: HarnessError.notRunning) {
        try await agent.receive(
            AgentInput(
                id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("rejected")))
    }
    await agent.stop()
}

@Test(.actionCatalog) func capabilitiesRejectUndeclaredActions() throws {
    let descriptor = AgentDescriptor(
        category: .cognition, id: .assistant, name: "Mounted Assistant", inputs: [.text],
        outputs: [.actionCall, .nodeRequest, .control], capabilities: try fixtureAssistantRegistry())
    #expect(throws: HarnessError.forbiddenFunction) {
        try OutputValidator.validate(.actionCall(expectedActionCall(name: "move")), descriptor: descriptor)
    }
    #expect(throws: HarnessError.forbiddenTool) {
        try OutputValidator.validate(
            .nodeRequest(NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.deletePhotos")),
            descriptor: descriptor)
    }
    try OutputValidator.validate(
        .actionCall(.init(actionPath: ActionCall.waitPath, scope: .start)), descriptor: descriptor)
    let restricted = AgentDescriptor(
        category: .cognition, id: .assistant, name: "restricted", inputs: [.text], outputs: [])
    #expect(throws: HarnessError.forbiddenOutput) {
        try OutputValidator.validate(.control("start"), descriptor: restricted)
    }
    #expect(throws: HarnessError.forbiddenOutput) {
        try OutputValidator.validate(
            .actionCall(.init(actionPath: ActionCall.waitPath, scope: .start)), descriptor: restricted)
    }
}

private actor Recorder {
    var outputs: [OutputEnvelope] = []
    var actions = 0
    func record(_ output: OutputEnvelope) { outputs.append(output) }
    func act() { actions += 1 }
}

@Test(.actionCatalog) func islandPublicationSendsOutsideTheRequestThatSubmittedIt() async throws {
    let transport = SignalTransport()
    let producer = try await transport.register(address: "speechPerception", incarnation: "one") { _ in }
    let peer = try await transport.register(address: "fixture.peer", incarnation: "one") { _ in }
    let capture = try SignalRequestProtocol<Int, Int>(
        id: "fixture.capture.v1", maximumRequestBytes: 8, maximumReplyBytes: nil, requestSize: { _ in 8 })
    let present = try SignalRequestProtocol<Int, Int>(
        id: "fixture.present.v1", maximumRequestBytes: 8, maximumReplyBytes: nil, requestSize: { _ in 8 })
    let recorder = Recorder()
    let island = AgentIslandPublication()
    await island.bind { call, _ in
        guard call.path == "UI.Island.present" else { return }
        _ = try await transport.request(source: producer, target: peer, using: present, request: 1)
        await recorder.act()
    }
    await island.start()
    for name in [present.id, capture.id] { try await transport.registerSender(producer, channel: name, contract: name) }
    try await transport.registerRequest(present, endpoint: peer) { $0 }
    try await transport.registerRequest(capture, endpoint: peer) { value in
        await island.submit(.init(title: "Listening", primary: .symbol(name: "mic.fill")))
        return value
    }
    _ = try await transport.request(source: producer, target: peer, using: capture, request: 1)
    let deadline = ContinuousClock.now + .seconds(2)
    while await recorder.actions == 0, .now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await recorder.actions == 1)
    #expect(await island.lastFailure == nil)
    await island.stop()
    await transport.unregister(producer)
    await transport.unregister(peer)
}

private struct StatusRoundTripChat: ChatCapability {
    var availability: CapabilityAvailability { .available }
    var supportsToolCalls: Bool { true }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if let result = request.messages.last, result.role == .tool {
            let text = result.content.contains("Fixture busy") ? "Fixture busy" : "runtime healthy"
            try pair.emitter.yield(.text(text))
            try pair.emitter.yield(.finished(.stop))
        } else {
            try pair.emitter.yield(.toolCall(.init(id: "runtime", name: "runtimeInfo", argumentsJSON: "{}")))
            try pair.emitter.yield(.finished(.toolCalls))
        }
        pair.emitter.finish()
        return pair.session
    }
}

@Test(.actionCatalog, arguments: [false, true]) func toolRoundTripPreservesSessionAndCallID(_ fails: Bool) async throws
{
    let manager = AgentManager()
    let agent = try FixtureNativeAgent(
        chat: StatusRoundTripChat(),
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState())
    )
    try await manager.register(agent)
    let speechRequests = try await bindSpeechRequests(agent)
    try await manager.start(.assistant)
    let requests = AgentPeerTransport(manager: manager)
    let tools = DirectFixture()
    try await tools.register("System.Runtime.runtimeInfo") { _ in
        if fails { throw ActionExecutionFailure(code: .init(rawValue: "busy"), message: "Fixture busy") }
        return "runtime healthy"
    }
    let recorder = Recorder()
    let actions = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            ActionIdentifier(domain: "Speech", module: "Playback", function: "speak"): { _ in },
            ActionIdentifier(domain: "Avatar", module: "", function: "print"): { _ in },
        ]))
    let responses = await AgentOutputRouter(manager: manager, requests: requests, tools: tools, actions: actions) {
        switch $0.output {
        case .nodeRequest, .actionCall: await recorder.record($0)
        default: break
        }
    }
    let session = UUID().uuidString
    let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("query"))
    _ = try await manager.receiveLocally(input, to: .assistant)
    var iterator = fixtureOutputs(agent).makeAsyncIterator()
    let start = try #require(await iterator.next())
    guard case .roundStarted = start.output else {
        Issue.record("Expected round admission before the Tool call")
        return
    }
    try await responses.dispatch(start)
    let first = try #require(await iterator.next())
    guard case .nodeRequest(let call) = first.output else {
        Issue.record("Expected tool call")
        return
    }
    #expect(first.inputID == input.id)
    let directResult = try #require(try await tools.execute(call, envelope: first))
    #expect(directResult.callID == call.id)
    let delivered = try #require(try await responses.dispatch(first))
    #expect(delivered.isError == fails)
    #expect(delivered.failureCode?.rawValue == (fails ? "busy" : nil))
    #expect(delivered.deliveryFailure == nil)
    let seal = try #require(await iterator.next())
    guard case .roundFinished = seal.output else {
        Issue.record("Expected round settlement after the Tool call")
        return
    }
    try await responses.dispatch(seal)
    let nextStart = try #require(await iterator.next())
    guard case .roundStarted = nextStart.output else {
        Issue.record("Expected round admission before reply playback")
        return
    }
    try await responses.dispatch(nextStart)
    let reply = try #require(await iterator.next())
    #expect(reply.sessionID == session)
    #expect(
        await speechRequests.restored(reply.output)
            == .actionCall(
                expectedActionCall(name: "say", parameters: ["text": fails ? "Fixture busy" : "runtime healthy"])))
    try await responses.dispatch(reply)
    #expect(await recorder.outputs.count == 2)
    await agent.stop()
    await responses.shutdown()
}

@Test(.actionCatalog, arguments: [AgentID.assistant, .writer])
func functionDispatchResolvesAgentTagThroughRegisteredPath(source: AgentID) async throws {
    let manager = AgentManager()
    let fixture = try FixtureNativeAgent(
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState()))
    let template = fixture.descriptor
    let descriptor = AgentDescriptor(
        category: template.category, id: source, name: template.name,
        inputs: template.inputs, executionContracts: template.executionContracts,
        outputs: template.outputs, capabilities: template.capabilities)
    try await manager.register(ActionFeedbackReceiver(descriptor: descriptor))
    let round = UUID().uuidString
    let requests = AgentPeerTransport(manager: manager)
    let recorder = Recorder()
    let missing = await AgentOutputRouter(manager: manager, requests: requests, tools: DirectFixture()) { _ in }
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("test"))
    let envelope = OutputEnvelope(
        source: source, context: input.context,
        output: .actionCall(expectedActionCall(name: "express", parameters: ["emotion": "smile"])),
        roundID: round, taskScope: input.taskScope)
    await #expect(throws: (any Error).self) { try await missing.dispatch(envelope) }
    let actions = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            ActionIdentifier(domain: "Expression", module: "", function: "express"): { _ in await recorder.act() }
        ]), deliverResult: { _ in .accepted })
    let responses = await AgentOutputRouter(
        manager: manager, requests: requests, tools: DirectFixture(), actions: actions
    ) {
        _ in
    }
    await #expect(throws: HarnessError.forbiddenOutput) {
        try await responses.dispatch(
            OutputEnvelope(source: source, context: input.context, output: envelope.output))
    }
    try await responses.dispatch(
        OutputEnvelope(source: source, context: input.context, output: .roundStarted(round), roundID: round))
    try await responses.dispatch(envelope)
    try await responses.dispatch(
        OutputEnvelope(source: source, context: input.context, output: .roundFinished(round), roundID: round))
    await #expect(throws: CancellationError.self) { try await responses.dispatch(envelope) }
    try await responses.dispatch(
        OutputEnvelope(
            source: source, context: input.context, output: .control("agent.finished"), roundID: round,
            taskScope: input.taskScope))
    #expect(await recorder.actions == 1)
    // The path is not a public tag: callers must use the agent's declared alias.
    await #expect(throws: HarnessError.forbiddenFunction) {
        try await responses.dispatch(
            OutputEnvelope(
                source: source, context: input.context,
                output: .actionCall(expectedActionCall(name: "Display.express")), roundID: round,
                taskScope: input.taskScope))
    }
    await responses.shutdown()
}

@Test(.actionCatalog) func unknownAndFailingToolsReturnCorrelatedErrors() async throws {
    let registry = DirectFixture()
    let unknown = NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.unknown")
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("tool"))
    let result = try #require(
        try await registry.execute(
            unknown,
            envelope: OutputEnvelope(
                source: .assistant, context: input.context, output: .nodeRequest(unknown), taskScope: input.taskScope)))
    #expect(result.isError && result.callID == unknown.id)
    try await registry.register("Fixture.Control.broken") { _ in throw HarnessError.notRunning }
    let broken = NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.broken")
    let failure = try #require(
        try await registry.execute(
            broken,
            envelope: OutputEnvelope(
                source: .assistant, context: input.context, output: .nodeRequest(broken), taskScope: input.taskScope)))
    #expect(failure.isError)
}

@Test(.actionCatalog) func completionToolsReturnFailureOutcomesAndPropagateCancellation() async throws {
    let registry = DirectFixture()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("tool"))
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.showPose")
    let envelope = OutputEnvelope(
        source: .visionPerception, context: input.context, output: .nodeRequest(call), taskScope: input.taskScope)
    try await registry.registerCompletion("Camera.showPose") { invocation in
        let origin = invocation.context
        #expect(invocation.executionID == call.id)
        #expect(invocation.call.parameters == call.arguments)
        #expect(origin.sessionID == input.sessionID)
        #expect(origin.source == AgentID.visionPerception.rawValue)
    }
    #expect(try await registry.execute(call, envelope: envelope) == nil)
    await #expect(throws: FixtureRouteError.duplicateHandler) {
        try await registry.register("Camera.showPose") { _ in "unexpected" }
    }
    try await registry.register("Fixture.Control.value") { _ in "" }
    await #expect(throws: FixtureRouteError.duplicateHandler) {
        try await registry.registerCompletion("Fixture.Control.value") { _ in }
    }
    let value = NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.value")
    let result = try #require(try await registry.execute(value, envelope: envelope))
    #expect(result.value.isEmpty)  // Empty data is still a result, unlike Void completion.
    try await registry.registerCompletion("Fixture.Control.failure") { _ in throw HarnessError.notRunning }
    let failed = try #require(
        try await registry.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.failure"), envelope: envelope))
    #expect(failed.isError)
    #expect(failed.value.contains("notRunning"))
    try await registry.registerCompletion("Fixture.Control.cancel") { _ in throw CancellationError() }
    let cancelled = try #require(
        try await registry.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.cancel"), envelope: envelope))
    #expect(cancelled.isError)
    #expect(cancelled.failureCode == .cancelled)
}

@Test(.actionCatalog) func gatewayForwardsWaitBoundariesAndRejectsUnbalancedCompletion() async throws {
    let manager = AgentManager()
    let fixture = try FixtureNativeAgent(
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState()))
    try await manager.register(ActionFeedbackReceiver(descriptor: fixture.descriptor))
    let round = UUID().uuidString
    let recorder = Recorder()
    let scheduler = ChannelScheduler(
        registry: try ScheduledFixture(definitions: [
            ActionBinding(
                path: .init(domain: "Expression", module: "", function: "express"), displayName: "Expression",
                kind: .finite, completion: "Acknowledged",
                resolvingResources: { request in
                    if request.parameters["emotion"] == "missing" { throw ResourceError.busy }
                    return []
                }, handler: { _ in await recorder.act() })
        ]), deliverResult: { _ in .accepted })
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: scheduler
    ) { _ in }
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("groups"))
    try await gateway.dispatch(
        OutputEnvelope(source: .assistant, context: input.context, output: .roundStarted(round), roundID: round))
    for _ in 0..<2 {
        try await gateway.dispatch(
            OutputEnvelope(
                source: .assistant, context: input.context,
                output: .actionCall(.init(actionPath: ActionCall.waitPath, scope: .start)),
                roundID: round, taskScope: input.taskScope)
        )
        try await gateway.dispatch(
            OutputEnvelope(
                source: .assistant, context: input.context,
                output: .actionCall(expectedActionCall(name: "express", parameters: ["emotion": "smile"])),
                roundID: round, taskScope: input.taskScope))
        let rejection = try await gateway.execute(
            OutputEnvelope(
                source: .assistant, context: input.context,
                output: .rejectedCall(
                    CallRejection(kind: .action, alias: "unknown", reason: .unknownCapability)),
                roundID: round, taskScope: input.taskScope))
        #expect(rejection.isError)
        try await gateway.dispatch(
            OutputEnvelope(
                source: .assistant, context: input.context,
                output: .actionCall(.init(actionPath: ActionCall.waitPath, scope: .end)),
                roundID: round, taskScope: input.taskScope))
    }
    try await gateway.dispatch(
        OutputEnvelope(source: .assistant, context: input.context, output: .roundFinished(round), roundID: round))
    try await gateway.dispatch(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .control("agent.finished"), roundID: round,
            taskScope: input.taskScope))
    #expect(await recorder.actions == 2)
    let malformed = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("malformed"))
    let badRound = UUID().uuidString
    try await gateway.dispatch(
        OutputEnvelope(
            source: .assistant, context: malformed.context, output: .roundStarted(badRound), roundID: badRound))
    try await gateway.dispatch(
        OutputEnvelope(
            source: .assistant, context: malformed.context,
            output: .actionCall(.init(actionPath: ActionCall.waitPath, scope: .start)),
            roundID: badRound, taskScope: malformed.taskScope))
    await #expect {
        try await gateway.dispatch(
            OutputEnvelope(
                source: .assistant, context: malformed.context, output: .roundFinished(badRound),
                roundID: badRound, taskScope: malformed.taskScope))
    } throws: { error in
        error.localizedDescription == String(describing: ActionSchedulingError.invalidSchedule)
    }
    await gateway.shutdown()
}

@Test(.actionCatalog) func messageFailureIsRecordedWithoutFailingProducer() async throws {
    let port = AgentMessaging { _, _, _ in throw CommunicationError.scopeClosed }
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fixture"))
    let report = try await port.sendResult(.transcript("hello", final: true), parent: input, to: .assistant)
    #expect(report.failure != nil)
    let history = await port.history.snapshot()
    #expect(history.count == 1)
    #expect(history.first?.inputID == input.id)
    #expect(history.first?.report.failure != nil)
    for _ in 0..<128 {
        _ = try await port.sendResult(.transcript("hello", final: true), parent: input, to: .assistant)
    }
    #expect(await port.history.snapshot().count == 128)
    #expect(await port.history.evictedCount == 1)
}

@Test(.actionCatalog) func gatewayAccumulatesCompletionToolFailureAndContinuesOtherOutputs() async throws {
    let manager = AgentManager()
    let agent = try RuntimeToolFixture()
    try await manager.register(agent)
    try await manager.start(.assistant)
    let registry = DirectFixture()
    try await registry.registerCompletion("Avatar.print") { _ in throw HarnessError.notRunning }
    try await registry.registerCompletion("Avatar.beginReplyTurn") { _ in }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: registry,
        sink: { _ in })
    let failures = try await gateway.observeFailures()
    var failureIterator = failures.makeAsyncIterator()
    #expect(await failureIterator.next()?.records.isEmpty == true)
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("fixture"))
    let failedCall = Nodes.Avatar.print(text: "hello").identified()
    let first = try await gateway.execute(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .nodeRequest(failedCall), taskScope: input.taskScope))
    #expect(first.isError)
    let failureSnapshot = try #require(await failureIterator.next())
    #expect(failureSnapshot.records.count == 1)
    #expect(failureSnapshot.records.first?.title == "Avatar.print")
    #expect(failureSnapshot.records.first?.message == first.tool?.value)
    #expect(first.tool?.failureCode == .handlerFailed)
    #expect(failureSnapshot.records.first?.failureCode == "handlerFailed")

    let nextCall = Nodes.Avatar.beginReplyTurn().identified()
    let second = try await gateway.execute(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .nodeRequest(nextCall), taskScope: input.taskScope))
    #expect(!second.isError)
    for kind in [CallRejection.Kind.action, .tool] {
        for reason in [GenerationError.unknownCapability, .invalidParameters] {
            let rejected = try await gateway.execute(
                OutputEnvelope(
                    source: .assistant, context: input.context,
                    output: .rejectedCall(
                        CallRejection(kind: kind, alias: "bad", callID: UUID().uuidString, reason: reason)),
                    taskScope: input.taskScope))
            #expect(rejected.isError)
        }
    }
    let historyFailure = try await gateway.execute(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .control("agent.historyError: fixture"),
            taskScope: input.taskScope))
    #expect(historyFailure.isError)
    let continued = try await gateway.execute(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .nodeRequest(nextCall), taskScope: input.taskScope))
    #expect(!continued.isError)
    #expect(await gateway.executionResults().outputs.count == 8)
    // Coalesced observations retain all bounded failures, independent of Tool-result delivery.
    for _ in 0..<100 {
        _ = try await gateway.execute(
            OutputEnvelope(
                source: .assistant, context: input.context, output: .nodeRequest(failedCall), taskScope: input.taskScope
            ))
    }
    let latest = try #require(await failureIterator.next())
    #expect(latest.records.count == 100)
    #expect(latest.evictedCount == 6)
    #expect(await gateway.executionResults().actions.records.isEmpty)
    var subscriptions = [failures]
    for _ in 0..<7 { subscriptions.append(try await gateway.observeFailures()) }
    await #expect(throws: AgentOutputRouter.ObservationError.capacityExceeded) {
        _ = try await gateway.observeFailures()
    }
    await gateway.shutdown()
    withExtendedLifetime(subscriptions) {}

}

@Test(.actionCatalog) func toolDeadlineJoinsCleanupAndExplicitCancellationPropagates() async throws {
    let registry = DirectFixture()
    let cleanup = Recorder()
    try await registry.registerCompletion("Fixture.Control.slow", timeout: .milliseconds(10)) { _ in
        do { try await Task.sleep(for: .seconds(60)) } catch {
            await cleanup.act()
            throw error
        }
    }
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.slow")
    let context = ActionExecutionContext(
        source: "fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString, sequence: 1)
    let result = try #require(
        try await registry.execute(
            call, context: context))
    #expect(result.isError)
    #expect(result.value.contains("timed out"))
    #expect(result.failureCode == .timedOut)
    #expect(await cleanup.actions == 1)
    let task = Task { try await registry.execute(call, context: context) }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test(.actionCatalog) func toolFeedbackRejectionPreservesSuccessfulExecutionValue() async throws {
    let manager = AgentManager()
    let agent = try RuntimeToolFixture()
    try await manager.register(agent)
    try await manager.start(.assistant)
    try await agent.pause()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("occupied"))
    try await agent.receive(input)
    let tools = DirectFixture()
    try await tools.register("Avatar.print") { _ in "completed value" }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: tools,
        sink: { _ in })
    let result = try await gateway.execute(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .nodeRequest(
                NodeInvocation(id: UUID().uuidString, fixturePath: "Avatar.print", arguments: ["text": "fixture"])
            ), taskScope: input.taskScope))
    #expect(result.isError)
    #expect(result.tool?.value == "completed value")
    #expect(result.tool?.isError == false)
    #expect(result.failure != nil)
    #expect(result.failureCode == .deliveryFailed)
    #expect(result.tool?.failureCode == nil)
    await agent.stop()
}

@Node(path: "Fixture.Control", doc: "Fixture")
private final class ToolTimeoutFixture: Sendable {

    @Action(
        name: "slow",
        doc: .init(
            name: "Fixture",
            strings: ["en": ["Control.slow.title": "Slow fixture", "Control.slow.doc": "Slow fixture"]]),
        timeout: .milliseconds(10))
    func slow() {}
}
private struct ToolTimeoutModule: FixtureRoutes {
    let definitions: [ActionBinding]
}
@Test(.actionCatalog) func toolDefinitionTimeoutOverridesRuntimeDefaultAndRejectsInvalidDefinition() async throws {
    let definition = ActionBinding(
        function: ToolTimeoutFixture.slowDefinition(handler: { _ in
            try await Task.sleep(for: .seconds(60))
        }), protocols: [.tool], executionPolicy: .direct)
    #expect(definition.timeout == .milliseconds(10))
    let registry = try DirectFixture(modules: [ToolTimeoutModule(definitions: [definition])])
    let result = try #require(
        try await registry.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.slow"),
            context: ActionExecutionContext(
                source: "fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString,
                sequence: 1)))
    #expect(result.isError && result.value.contains("timed out"))
    #expect(throws: FixtureRouteError.invalidDefinition("Fixture.Control.bad")) {
        try DirectFixture(modules: [
            ToolTimeoutModule(definitions: [
                ActionBinding(path: "Fixture.Control.bad", timeout: .zero, completing: { _ in })
            ])
        ])
    }
}

@Test(.actionCatalog) func toolFailureCapturesProducerDescriptionWithoutDeviceClassification() async throws {
    struct FixtureFailure: LocalizedError { var errorDescription: String? { String(repeating: "业务资源异常", count: 200) } }
    let registry = DirectFixture()
    try await registry.registerCompletion("Fixture.Control.failure") { _ in throw FixtureFailure() }
    let result = try #require(
        try await registry.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.failure"),
            context: ActionExecutionContext(
                source: "Fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString,
                sequence: 1)))
    #expect(result.isError)
    #expect(result.value.count == 512)
    #expect(result.value.hasPrefix("业务资源异常"))
}

@Test(.actionCatalog) func toolProducerCodesPreserveAdmissionAndArgumentSemantics() async throws {
    let registry = DirectFixture()
    try await registry.registerCompletion("Fixture.Control.argument") { _ in
        _ = try ActionArguments([:]).requiredInt("count", range: 1...3)
    }
    try await registry.registerCompletion("Fixture.Control.background") { _ in
        throw ActionExecutionFailure(code: .init(rawValue: "background"), message: "App must be foreground")
    }
    let context = ActionExecutionContext(
        source: "Fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString)
    for (path, code) in [
        ("Fixture.Control.argument", "invalidArguments"), ("Fixture.Control.background", "background"),
        ("Fixture.Control.unknown", "unknownTool"),
    ] {
        let call = NodeInvocation(id: UUID().uuidString, fixturePath: path)
        let response = try #require(try await registry.execute(call, context: context))
        #expect(response.callID == call.id)
        #expect(response.isError && response.failureCode?.rawValue == code)
        #expect(response.deliveryFailure == nil)
    }
    let response = try #require(
        try await registry.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.background"), context: context))
    #expect(response.value == "App must be foreground")
    let delivered = ToolResult(
        callID: response.callID, value: response.value, isError: response.isError,
        failureCode: response.failureCode?.rawValue)
    #expect(delivered.failureCode == "background")
}

/// Bounded fixture for testing admission and feedback without model or hardware work.
private actor ToolResultRecorder: Agent {
    nonisolated let descriptor: AgentDescriptor
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    private(set) var inputs: [ExecutionReceipt] = []
    private var lifecycle: AgentLifecycle = .registered
    init() throws {
        descriptor = AgentDescriptor(
            category: .cognition,
            id: .assistant, name: "Tool result fixture", inputs: [.text],
            executionContracts: [ExecutionFeedback.toolResultContract], outputs: [.nodeRequest],
            capabilities: try CapabilityRegistry(internalTools: [InternalTool(path: "System.Runtime.runtimeInfo")]))
    }
    func start() { lifecycle = .running }
    func pause() { lifecycle = .paused }
    func resume() { lifecycle = .running }
    func stop() { lifecycle = .stopped }
    func status() -> AgentStatus {
        AgentStatus(lifecycle: lifecycle, queuedInputs: 0, processedInputs: inputs.count)
    }
    func receive(_ input: AgentInput) throws { throw HarnessError.unsupportedInput }
    func receiveExecution(_ input: ExecutionReceipt) throws {
        guard lifecycle == .running else { throw HarnessError.notRunning }
        guard inputs.count < 8 else { throw CommunicationError.capacityExceeded }
        inputs.append(input)
    }
}

@Test(.actionCatalog, arguments: [false, true]) func returningToolPreservesExecutionCausality(_ fails: Bool)
    async throws
{
    let manager = AgentManager()
    let agent = try ToolResultRecorder()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    await agent.start()
    let registry = DirectFixture()
    try await registry.register("System.Runtime.runtimeInfo") { _ in
        if fails { throw ActionExecutionFailure(code: .init(rawValue: "busy"), message: "Actual failure") }
        return "Actual value"
    }
    let configuration = try fixtureAgentConfiguration(
        "assistant",
        communication: .init(
            requests: [], publications: [], subscriptions: [],
            sendChannels: [:]))
    let policy = try CommunicationPolicy(configurations: [configuration])
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager, policy: policy),
        tools: registry, policy: policy
    ) { _ in }
    let root = UUID().uuidString
    let payload = InputPayload.text("earlier admitted request")
    // Execution may finish after its original input's admission deadline.
    let parent = AgentInput(
        id: UUID().uuidString,
        sessionID: session, payload: payload,
        metadata: InputMetadata(
            payload: payload, rootID: root, parentID: UUID().uuidString,
            deadline: .now.advanced(by: .seconds(-1))), turn: AgentTurn(id: UUID().uuidString, ordinal: 3))
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: "System.Runtime.runtimeInfo", arguments: [:])
    let envelope = OutputEnvelope(
        source: .assistant, context: parent.context, output: .nodeRequest(call), sequence: 7,
        taskScope: parent.taskScope)
    let result = try await gateway.execute(envelope)
    #expect(result.tool?.isError == fails)
    #expect(result.tool?.deliveryFailure == nil)
    let feedback = try #require(await agent.inputs.first)
    #expect(feedback.payload.contract == "tool.result.v1")
    #expect(feedback.causality.rootID == root)
    #expect(feedback.causality.inputID == parent.id)
    #expect(feedback.causality.sequence == 7)
    #expect(feedback.deadline == nil)
    #expect(feedback.causality.turn == parent.turn)
    #expect(feedback.sessionID == session)
    if case .toolResult(let value) = feedback.payload {
        #expect(value.callID == call.id)
        #expect(value.isError == fails)
        #expect(value.value == (fails ? "Actual failure" : "Actual value"))
    } else {
        Issue.record("Expected actual Tool feedback")
    }
    await gateway.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog, arguments: [false, true])
func directToolRejectionReturnsOnceWithoutInboxDelivery(hasRound: Bool) async throws {
    let manager = AgentManager()
    let agent = try ToolResultRecorder()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    await agent.start()
    let registry = DirectFixture()
    try await registry.register("System.Runtime.runtimeInfo") { _ in
        Issue.record("An unauthorized call must not execute")
        return "unexpected"
    }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: registry
    ) {
        _ in
    }
    let consumer = try await gateway.bindOutput(for: agent)
    let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("runtime"))
    let call = NodeInvocation(
        id: UUID().uuidString, fixturePath: "System.Runtime.runtimeInfo", arguments: ["unexpected": "arg"])
    let result = try await consumer.execution.call(
        .init(
            source: .assistant, context: input.context, output: .nodeRequest(call),
            roundID: hasRound ? UUID().uuidString : nil, callID: hasRound ? call.id : nil))
    #expect(result.isError && result.failureCode == .permissionDenied)
    #expect(await agent.inputs.isEmpty)
    await gateway.shutdown()
    await manager.stopAll()
}

private actor HeldSignalTool {
    nonisolated let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private(set) var executions = 0
    func execute() async throws -> String {
        executions += 1
        started.continuation.yield(())
        var iterator = release.stream.makeAsyncIterator()
        _ = await iterator.next()
        try Task.checkCancellation()
        return "Committed effect"
    }
    func finish() { release.continuation.yield(()) }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func returningToolOwnerStopCancelsWithoutDeliveringToReplacementAgent()
    async throws
{
    let manager = AgentManager()
    let original = try ToolResultRecorder()
    let session = UUID().uuidString
    try await manager.register(original, sessionID: session)
    await original.start()
    let held = HeldSignalTool()
    let registry = DirectFixture()
    try await registry.register("System.Runtime.runtimeInfo") { _ in try await held.execute() }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: registry
    ) { _ in }
    let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("intent"))
    let operation = Task {
        try await gateway.execute(
            OutputEnvelope(
                source: .assistant, context: parent.context,
                output: .nodeRequest(
                    NodeInvocation(id: UUID().uuidString, fixturePath: "System.Runtime.runtimeInfo", arguments: [:])),
                taskScope: parent.taskScope)
        )
    }
    var started = held.started.stream.makeAsyncIterator()
    _ = try #require(await started.next())
    try await manager.remove(.assistant)
    let replacement = try ToolResultRecorder()
    try await manager.register(replacement, sessionID: session)
    await replacement.start()
    await held.finish()
    let result = try await operation.value
    #expect(result.isCancellationOnly && !result.isError)
    #expect(result.failureCode == .cancelled)
    #expect(result.tool == nil)
    #expect(await replacement.inputs.isEmpty)
    #expect(await held.executions == 1)
    await gateway.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog) func agentInitiatedToolReturnsOnceToItsOwner() async throws {
    let manager = AgentManager()
    let agent = try ToolResultRecorder()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    await agent.start()
    let registry = DirectFixture()
    let recorder = Recorder()
    try await registry.register("System.Runtime.runtimeInfo") { _ in
        await recorder.act()
        return "Completed once"
    }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: registry
    ) { _ in }
    let execution = try await gateway.bindExecution(for: agent)
    let context = ProcessingContext(sessionID: session, source: "assistant")
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: "System.Runtime.runtimeInfo", arguments: [:])
    let result = try await execution.execute(
        OutputEnvelope(source: .assistant, context: context, output: .nodeRequest(call)))
    #expect(result.tool?.value == "Completed once")
    #expect(result.tool?.isError == false)
    #expect(result.tool?.deliveryFailure == nil)
    let inputs = await agent.inputs
    try #require(inputs.count == 1)
    #expect(inputs[0].causality.inputID == context.requestID)
    guard case .toolResult(let feedback) = inputs[0].payload else {
        Issue.record("Expected the Tool receipt")
        return
    }
    #expect(feedback.callID == result.tool?.callID && feedback.value == "Completed once")
    #expect(await recorder.actions == 1)
    await gateway.shutdown()
    await manager.stopAll()
}

/// Deterministic native consumer for transport tests; independent of Assistant text expansion.
private actor RuntimeToolFixture: Agent {
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    nonisolated let descriptor: AgentDescriptor
    init(id: AgentID = .assistant, extraTools: [InternalTool] = []) throws {
        descriptor = AgentDescriptor(
            category: .cognition,
            id: id, name: "Native fixture", inputs: [.text], executionContracts: [ExecutionFeedback.toolResultContract],
            outputs: [.actionCall, .nodeRequest, .control],
            capabilities: try CapabilityRegistry(
                internalTools: [
                    InternalTool(path: "Avatar.print", required: ["text"]),
                    InternalTool(path: "Avatar.beginReplyTurn"),
                ] + extraTools))
    }
    private var lifecycle: AgentLifecycle = .registered
    private var queued = 0
    func start() { lifecycle = .running }
    func pause() { lifecycle = .paused }
    func resume() { lifecycle = .running }
    func stop() { lifecycle = .stopped }
    func status() -> AgentStatus { .init(lifecycle: lifecycle, queuedInputs: queued, processedInputs: 0) }
    func receive(_ input: AgentInput) throws { try reserve() }
    func receiveExecution(_ receipt: ExecutionReceipt) throws { try reserve() }
    private func reserve() throws {
        guard queued < 1 else { throw HarnessError.queueFull }
        queued += 1
    }
}

@Test(.actionCatalog, arguments: ["cancel", "mixed", "delivery"])
func interruptedVoiceStateIsCancelledWithoutHidingRealFailures(mode: String) async throws {
    let voiceState = InternalTool(path: "Avatar.setVoiceState", required: ["state"])
    let manager = AgentManager()
    let agent = try RuntimeToolFixture(id: .speechPerception, extraTools: [voiceState])
    try await manager.register(agent)
    try await manager.start(.speechPerception)
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString,
        payload: .text("interrupted recognition"))
    let registry = DirectFixture()
    if mode == "delivery" {
        // A cancelled handler plus failed feedback delivery remains a real incident.
        try await agent.pause()
        try await agent.receive(input)
        try await registry.register("Avatar.setVoiceState") { _ in throw CancellationError() }
    } else {
        try await registry.registerCompletion("Avatar.setVoiceState") { invocation in
            if invocation.call.parameters["state"] == "listening" { return }
            if mode == "mixed" {
                throw ActionReportedError(
                    try ActionReport(entries: [
                        .init(path: "update", status: .cancelled, code: .cancelled),
                        .init(
                            path: "cleanup", status: .failed, code: .handlerFailed,
                            details: ["failureDescription": "Actual cleanup failure"]),
                    ]))
            }
            throw CancellationError()
        }
    }
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: registry,
        sink: { _ in })
    let call = Nodes.Avatar.setVoiceState(state: "processing").identified()
    let outcome = try await gateway.execute(
        OutputEnvelope(
            source: .speechPerception, context: input.context, output: .nodeRequest(call), taskScope: input.taskScope))
    #expect(outcome.isError == (mode != "cancel"))  // Cancelled evidence is not a runtime incident.
    #expect(outcome.tool?.failureCode == (mode == "mixed" ? .handlerFailed : .cancelled))
    #expect(outcome.isCancellationOnly == (mode == "cancel"))
    let observed = try await gateway.observeFailures()
    var iterator = observed.makeAsyncIterator()
    let snapshot = try #require(await iterator.next())
    #expect(snapshot.records.isEmpty == (mode == "cancel"))
    if mode == "mixed" { #expect(outcome.tool?.value.contains("Actual cleanup failure") == true) }
    if mode == "delivery" {
        #expect(outcome.failureCode == .deliveryFailed && outcome.tool?.deliveryFailure != nil)
    } else {
        let next = try await gateway.execute(
            OutputEnvelope(
                source: .speechPerception, context: input.context,
                output: .nodeRequest(Nodes.Avatar.setVoiceState(state: "listening").identified()), sequence: 2,
                taskScope: input.taskScope)
        )
        #expect(!next.isError && !next.isCancellationOnly)
    }
    let retained = await gateway.executionResults(source: .speechPerception, inputID: input.id)
    #expect(retained.outputs.first?.tool?.callID == call.id)
    #expect(retained.outputs.first?.tool?.failureCode == (mode == "mixed" ? .handlerFailed : .cancelled))
    await gateway.shutdown()
    await manager.stopAll()
}
