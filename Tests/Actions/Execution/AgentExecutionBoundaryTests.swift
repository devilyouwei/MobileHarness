import Actions
import AgentCore
import AppLifecycle
import AppStorage
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Synchronization
import Testing

@testable import Agents
@testable import Gateway

@Test(.actionCatalog) @MainActor func agentsSettleIdenticallyNamedRoundsIndependently() async throws {
    let harness = try await GatewayHarness()
    try await harness.root.start()
    let manager = AgentManager()
    let input = AgentPeerTransport(manager: manager)
    let output = AgentOutputRouter(
        manager: manager, requests: input, catalog: try harness.actions.catalog(),
        execution: harness.engine, sink: { _ in })
    let first = ActionFeedbackReceiver()
    let second = ActionFeedbackReceiver(id: .writer)
    let session = "shared-session"
    let round = "shared-round"
    func dispatch(_ event: AgentOutput, from receiver: ActionFeedbackReceiver) async throws {
        let input = AgentInput(id: "request", sessionID: session, payload: .event("fixture"))
        _ = try await output.dispatch(
            .init(
                source: receiver.descriptor.id, context: input.context,
                output: event, roundID: round))
    }
    for receiver in [first, second] {
        try await manager.register(receiver, sessionID: session)
        try await dispatch(.roundStarted(round), from: receiver)
    }
    try await dispatch(.roundBranchSealed(.action, round), from: first)
    try await dispatch(.roundFinished(round), from: second)
    #expect(await first.finishedRounds.isEmpty)
    #expect(await second.finishedRounds == [round])
    try await dispatch(.roundFinished(round), from: first)
    #expect(await first.finishedRounds == [round])
    await output.shutdown()
    await manager.stopAll()
    try await harness.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func directActionFeedbackPreservesIdentityAndRetriesTheRole() async throws {
    let executions = GatewayCounter()
    let actions = ActionsContainer()
    let path = ActionIdentifier(domain: "Settings", module: "Bluetooth", function: "readStatus")
    try actions.configure(
        BehaviorAssembly(capabilityModules: [
            GatewayFixtureModule(definitions: [
                .init(
                    path: path, displayName: "Fixture", kind: .finite, completion: "Joined.",
                    handler: { invocation in
                        await executions.increment()
                        if invocation.call.parameters["fail"] == "true" { throw GatewayTestError.cleanup }
                    })
            ])
        ]))
    try actions.configureExecution(resources: [])
    try actions.start()
    let root = GatewayContainer()
    let ports = try root.configure()
    let assembly = AgentGatewayAssembly(
        signals: ports.signals, admission: ports.admission,
        configuration: .init(catalog: try actions.catalog(), policy: try bundledExecutionPolicy()))
    let agents = try assembly.bind(ports: ports, observations: root.observations, actions: actions)
    let agent = ActionFeedbackReceiver()
    let session = UUID().uuidString
    try await agents.manager.register(agent, sessionID: session)
    _ = try await agents.output.bindOutput(for: agent)
    try await root.start()

    let incarnation = try await agents.manager.identity(.assistant)
    let owner = ExecutionOwner(agent: .assistant, incarnation: incarnation, sessionID: session)
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: session, inputID: UUID().uuidString)
    let round = UUID().uuidString
    let call = UUID().uuidString
    let modelRoundID = UUID().uuidString
    let job = try ScheduledAction(
        envelope: .init(
            schedulingScope: .batch(round),
            callID: call, context: context,
            correlation: AgentExecutionCorrelation(
                causality: .root(id: context.inputID), roundID: modelRoundID)),
        call: .init(actionPath: path), owner: owner, feedback: .terminal)
    _ = try await agents.execution.scopeBoundary(.init(batchID: round, scope: .start), lane: .action, owner: owner)
    let executionID = try await agents.execution.enqueueFixture(invocation: job)
    let settlement = try #require(
        try await agents.execution.scopeBoundary(.init(batchID: round, scope: .end), lane: .action, owner: owner))
    try await settlement.wait()

    #expect(await executions.count == 1)
    #expect(await agent.attempts == 2)
    let inputs = await agent.inputs
    try #require(inputs.count == 1)
    if case .executionFeedback(.actionFinished(let result)) = inputs[0].payload {
        #expect(result.executionID == executionID && result.roundID == modelRoundID && result.callID == call)
        #expect(result.owner == owner && result.status == .succeeded)
        #expect(inputs[0].causality.inputID == context.inputID)
    } else {
        Issue.record("Expected an adapted Action terminal")
    }
    let tool = ToolRequest(id: UUID().uuidString, toolPath: path.description)
    let failingTool = ToolRequest(id: UUID().uuidString, toolPath: path.description, arguments: ["fail": "true"])
    let toolInvocation = FunctionInvocation(tool: tool, context: context, batchID: round)
    _ = try await agents.execution.scopeBoundary(.init(batchID: round, scope: .start), lane: .tool, owner: owner)
    let receipt = try await agents.execution.execute(toolInvocation, owner: owner)
    #expect(receipt == .completed)
    await #expect(throws: GatewayTestError.cleanup) {
        try await agents.execution.execute(.init(tool: failingTool, context: context, batchID: round), owner: owner)
    }
    let toolSettlement = try #require(
        try await agents.execution.scopeBoundary(.init(batchID: round, scope: .end), lane: .tool, owner: owner))
    try await toolSettlement.wait()
    #expect(await executions.count == 3)
    #expect(await agent.inputs.count == 1)

    await #expect(throws: SignalTransportError.staleEndpoint) {
        try await ports.signals.endpoint(address: "actions.execution")
    }
    #expect(await agent.attempts == 2)
    await agents.output.shutdown()
    await agents.manager.stopAll()
    try await root.stop()
    try await actions.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func directExecutionAdmitsCallsBehindTimerAndCancelsBeforeEffect(timedOpening: Bool) async throws {
    let effects = GatewayCounter()
    let firstEntered = GatewayTestGate()
    let finishFirst = GatewayTestGate()
    let harness = try await GatewayHarness { _ in
        await effects.increment()
        if await effects.count == 1 {
            await firstEntered.release()
            await finishFirst.wait()
        }
    }
    try await harness.root.start()
    let action = try gatewayJob()
    let owner = try #require(action.owner)
    var generator = AgentGenerator(
        capabilities: try CapabilityRegistry(
            actions: [
                .init(
                    alias: "perform", path: .init(domain: "Fixture", module: "Execution", function: "perform")),
                .fixtureWait,
            ]))
    let xml = timedOpening ? "<wait time='60'><perform/></wait>" : "<wait time='60'/><perform/>"
    let calls = try (generator.append(xml) + generator.finish()).compactMap(\.actionCall)
    try #require(calls.count == (timedOpening ? 3 : 2))
    let input = AgentInput(id: action.envelope.inputID, sessionID: owner.sessionID, payload: .text("fixture"))
    let round = UUID().uuidString
    let stream = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(calls.count + 2))
    for output in [.roundStarted(round)] + calls.map(AgentOutput.actionCall) + [.roundFinished(round)] {
        stream.continuation.yield(
            OutputEnvelope(source: .assistant, context: input.context, output: output, roundID: round))
    }
    stream.continuation.finish()
    let execution = harness.execution
    let dispatcher = ActionDispatcher(executor: execution)
    try await AssistantGenerationTransport.consume(stream.stream, publicationChannels: [:]) { envelope in
        switch envelope.output {
        case .roundStarted:
            for lane in [CallLane.action, .tool] {
                _ = try await execution.scopeBoundary(
                    .init(batchID: ExecutionScope.batchID(forRound: round), scope: .start), lane: lane, owner: owner)
            }
        case .actionCall(let call):
            try await dispatcher.dispatch(
                call, envelope: envelope, owner: owner, root: execution.acquireRootChannel(for: owner), feedback: .none)
        case .roundBranchSealed(let lane, _):
            _ = try await execution.scopeBoundary(
                .init(batchID: ExecutionScope.batchID(forRound: round), scope: .end), lane: lane, owner: owner)
        case .roundFinished: break
        default: throw GatewayTestError.cleanup
        }
    }
    let queued = await harness.engine.executionSnapshot().records
    let job = try #require(queued.first { $0.path == gatewayPath })
    #expect(queued.count == 2 && job.phase == .queued)
    #expect(await effects.count == 0)
    #expect(
        await harness.engine.executionSnapshot().records.contains {
            $0.path.description == "wait" && $0.phase == .running
        })
    let first = ToolRequest(id: UUID().uuidString, toolPath: gatewayPath.description)
    let second = ToolRequest(id: UUID().uuidString, toolPath: gatewayPath.description)
    async let firstResult = execution.execute(.init(tool: first, context: action.envelope.context), owner: owner)
    await firstEntered.wait()
    let secondResult = try await execution.execute(.init(tool: second, context: action.envelope.context), owner: owner)
    await finishFirst.release()
    let joinedFirst = try await firstResult
    #expect(secondResult == .completed && joinedFirst == .completed)
    #expect(
        await harness.engine.executionSnapshot().records.contains {
            $0.path.description == "wait" && $0.phase == .running
        })
    #expect(
        await harness.execution.cancel(
            endpoint: owner.endpoint, incarnation: owner.incarnation, sessionID: owner.sessionID))
    #expect(await harness.engine.executionSnapshot().records.first { $0.id == job.id }?.phase == .cancelled)
    let settlement = try #require(
        try await execution.scopeBoundary(
            .init(batchID: ExecutionScope.batchID(forRound: round), scope: .end), lane: .action, owner: owner))
    await #expect(throws: CancellationError.self) { try await settlement.wait() }
    #expect(await effects.count == 2)
    try await harness.stop()
}

@Test(.actionCatalog) @MainActor func directRoundBoundariesArePerCallLaneAndRejectLateActions() async throws {
    let entered = GatewayTestGate()
    let release = GatewayTestGate()
    let harness = try await GatewayHarness { _ in
        await entered.release()
        await release.wait()
    }
    try await harness.root.start()
    let round = UUID().uuidString
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "generation", sessionID: "session")
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "input")
    let action = try ScheduledAction(
        envelope: .init(
            schedulingScope: .batch(round), callID: "call", context: context),
        call: .init(actionPath: gatewayPath), owner: owner)
    let execution = harness.execution
    await #expect(throws: ActionSchedulingError.invalidSchedule) {
        _ = try await execution.enqueueFixture(invocation: action)
    }
    _ = try await execution.scopeBoundary(.init(batchID: round, scope: .start), lane: .action, owner: owner)
    _ = try await execution.scopeBoundary(.init(batchID: round, scope: .start), lane: .tool, owner: owner)
    _ = try await execution.enqueueFixture(invocation: action)
    await entered.wait()
    do {
        let sealedAction = try #require(
            try await execution.scopeBoundary(.init(batchID: round, scope: .end), lane: .action, owner: owner))
        let sealedTool = try #require(
            try await execution.scopeBoundary(.init(batchID: round, scope: .end), lane: .tool, owner: owner))
        try await sealedTool.wait()
        await #expect(throws: ActionSchedulingError.invalidSchedule) {
            _ = try await execution.enqueueFixture(invocation: action)
        }
        await release.release()
        try await sealedAction.wait()
        let repeatedEnd = try #require(
            try await execution.scopeBoundary(.init(batchID: round, scope: .end), lane: .action, owner: owner))
        try await repeatedEnd.wait()
        try await harness.stop()
    } catch {
        await release.release()
        try await harness.stop()
        throw error
    }
}

@Test(.actionCatalog, arguments: [false, true]) @MainActor
func directToolCallsPreserveLargeResultsAndCheckTheBoundOwner(secondRole: Bool) async throws {
    let path = ActionIdentifier(domain: "Editor", module: "Fixture", function: "read")
    let size = 4 * 1024 * 1024 + 1
    let calls = GatewayCounter()
    let firstMayFinish = GatewayCounter()
    let actions = ActionsContainer()
    try actions.configure(
        BehaviorAssembly(capabilityModules: [
            GatewayFixtureModule(definitions: [
                .init(
                    path: path, displayName: "Read fixture", kind: .finite, completion: "Read complete.",
                    completing: { invocation in
                        await calls.increment()
                        let deadline = ContinuousClock.now + .seconds(3)
                        while await calls.count < 2 {
                            guard .now < deadline else { throw GatewayTestError.cleanup }
                            try await Task.sleep(for: .milliseconds(10))
                        }
                        let prefix = invocation.call.parameters["marker"] ?? ""
                        if prefix == "1" {
                            while await firstMayFinish.count == 0 {
                                guard .now < deadline else { throw GatewayTestError.cleanup }
                                try await Task.sleep(for: .milliseconds(5))
                            }
                        }
                        return .value(prefix + String(repeating: "a", count: size))
                    })
            ])
        ]))
    let execution = try actions.configureExecution(resources: [])
    try actions.start()
    let owner = ExecutionOwner(endpoint: "writer", incarnation: "one", sessionID: "session")
    let tool = ToolRequest(id: UUID().uuidString, toolPath: path.description)
    let foreign = FunctionInvocation(
        tool: tool, context: .init(source: owner.endpoint, sessionID: "other", inputID: "input"))
    await #expect(throws: ActionExecutionError.invalidInvocation) { try await execution.execute(foreign, owner: owner) }
    #expect(await calls.count == 0)
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "input")
    let firstRound = UUID().uuidString
    let secondOwner =
        secondRole ? ExecutionOwner(endpoint: "assistant", incarnation: "two", sessionID: owner.sessionID) : owner
    let secondRound = secondRole ? UUID().uuidString : firstRound
    let secondContext = ActionExecutionContext(
        source: secondOwner.endpoint, sessionID: secondOwner.sessionID, inputID: context.inputID)
    _ = try await execution.scopeBoundary(.init(batchID: firstRound, scope: .start), lane: .tool, owner: owner)
    if secondRole {
        _ = try await execution.scopeBoundary(
            .init(batchID: secondRound, scope: .start), lane: .tool, owner: secondOwner)
    }
    let firstTool = ToolRequest(id: tool.id, toolPath: tool.toolPath, arguments: ["marker": "1"])
    let secondTool = ToolRequest(
        id: secondRole ? tool.id : UUID().uuidString, toolPath: tool.toolPath, arguments: ["marker": "2"])
    async let first = execution.execute(.init(tool: firstTool, context: context, batchID: firstRound), owner: owner)
    let admissionDeadline = ContinuousClock.now + .seconds(3)
    while await calls.count == 0 {
        guard .now < admissionDeadline else { throw GatewayTestError.cleanup }
        try await Task.sleep(for: .milliseconds(5))
    }
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await execution.execute(.init(tool: firstTool, context: context, batchID: firstRound), owner: owner)
    }
    async let second = execution.execute(
        .init(tool: secondTool, context: secondContext, batchID: secondRound), owner: secondOwner)
    let secondResult = try await second
    await firstMayFinish.increment()
    if case (.value(let firstValue), .value(let secondValue)) = (try await first, secondResult) {
        #expect(firstValue.utf8.count == size + 1 && firstValue.hasPrefix("1"))
        #expect(secondValue.utf8.count == size + 1 && secondValue.hasPrefix("2"))
    } else {
        Issue.record("Expected one complete result for each Tool round")
    }
    #expect(await calls.count == 2)
    try await actions.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func visionSessionCallsPresentationToolsAfterCameraRequestReturns() async throws {
    let posePath = ActionIdentifier(domain: "Camera", module: "", function: "showPose")
    let gazePath = ActionIdentifier(domain: "Avatar", module: "", function: "moveEyes")
    let poseCalls = GatewayCounter()
    let gazeCalls = GatewayCounter()
    let actions = ActionsContainer()
    try actions.configure(
        BehaviorAssembly(capabilityModules: [
            GatewayFixtureModule(definitions: [
                .init(
                    path: posePath, displayName: "Pose fixture", kind: .finite, completion: "Presented.",
                    handler: { _ in await poseCalls.increment() }),
                .init(
                    path: gazePath, displayName: "Gaze fixture", kind: .finite, completion: "Presented.",
                    handler: { _ in await gazeCalls.increment() }),
            ])
        ]))
    let execution = try actions.configureExecution(resources: [])
    try actions.start()
    let root = GatewayContainer()
    let signals = try root.configure().signals
    let visionPerception = try await signals.register(address: AgentID.visionPerception.rawValue, incarnation: "one") {
        _ in
    }
    let cameraFixture = try await signals.register(address: "camera.fixture", incarnation: "one") { _ in }
    let owner = ExecutionOwner(endpoint: AgentID.visionPerception.rawValue, incarnation: "one", sessionID: "vision")
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "frame")
    let pose = FunctionInvocation(
        tool: .init(id: "pose", toolPath: posePath.description), context: context)
    let gaze = FunctionInvocation(
        tool: .init(id: "gaze", toolPath: gazePath.description), context: context)
    let vision = VisionCaptureSessionHost()
    let frames = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let presented = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let open = try SignalRequestProtocol<Bool, Task<Void, any Error>>(
        id: "fixture.camera.open.v1", maximumRequestBytes: 1, maximumReplyBytes: nil, requestSize: { _ in 1 })
    try await signals.registerSender(visionPerception, channel: open.id, contract: open.id)
    try await signals.registerRequest(open, endpoint: cameraFixture) { _ in
        return Task {
            defer { presented.continuation.finish() }
            try await vision.run {
                for await _ in frames.stream {
                    let poseResult = try await execution.execute(pose, owner: owner)
                    let gazeResult = try await execution.execute(gaze, owner: owner)
                    #expect(poseResult == .completed)
                    #expect(gazeResult == .completed)
                    presented.continuation.yield(true)
                }
                try Task.checkCancellation()
            }
        }
    }
    try await root.start()
    let session = try await signals.request(
        source: visionPerception, target: cameraFixture, using: open, request: true)
    frames.continuation.yield(())
    var receipts = presented.stream.makeAsyncIterator()
    #expect(await receipts.next() == true)
    try await vision.suspend()
    await #expect(throws: CancellationError.self) { try await session.value }
    frames.continuation.finish()
    try await vision.stop()
    try await root.stop()
    try await actions.stop()
    #expect(await poseCalls.count == 1)
    #expect(await gazeCalls.count == 1)
}

@Test(.actionCatalog) @MainActor func directExecutionRejectsRetiredAndStaleOwnersBeforeEffects() async throws {
    let count = GatewayCounter()
    let harness = try await GatewayHarness { _ in await count.increment() }
    try await harness.root.start()
    harness.caller.incarnation.withLock { $0 = nil }
    await #expect(throws: CommunicationError.staleIncarnation) {
        try await harness.execution.enqueueFixture(invocation: gatewayJob())
    }
    harness.caller.incarnation.withLock { $0 = "replacement" }
    await #expect(throws: CommunicationError.staleIncarnation) {
        try await harness.execution.enqueueFixture(invocation: gatewayJob())
    }
    #expect(await count.count == 0)
    try await harness.stop()
}
