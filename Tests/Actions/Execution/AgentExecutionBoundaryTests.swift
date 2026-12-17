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

@Test(.actionCatalog) func observationRouterRejectsExecutionAndPreservesControlObservations() async throws {
    let manager = AgentManager()
    let agent = ActionFeedbackReceiver()
    let session = "observations"
    try await manager.register(agent, sessionID: session)
    let observed = GatewayCounter()
    let output = AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), actions: nil,
        sink: { _ in await observed.increment() })
    let input = AgentInput(id: "event", sessionID: session, payload: .event("fixture"))
    func envelope(_ value: AgentOutput) -> OutputEnvelope {
        .init(source: .assistant, context: input.context, output: value)
    }
    let requests: [AgentOutput] = [
        .roundStarted("r"), .actionCall(.init(actionPath: gatewayPath)),
        .nodeRequest(.init(id: "tool", fixturePath: gatewayPath.description)),
        .actionControl(.init(executionID: "action", controlSequence: 1, command: .cancel)),
        .actionsSubmitted("r"), .roundFinished("r"), .roundAborted("r"),
    ]
    for request in requests {
        await #expect(throws: ActionSchedulingError.unavailable) {
            try await output.execute(envelope(request))
        }
    }
    await #expect(throws: ActionSchedulingError.unavailable) {
        try await output.resourceControl(for: .assistant, sessionID: session)
    }
    #expect(await observed.count == 0)
    let history = try await output.execute(envelope(.control("agent.historyError: failed write")))
    #expect(history.failure == "agent.historyError: failed write")
    for value in ["progress", "assistant.historyError: notice", "agent.finished"] {
        let result = try await output.execute(envelope(.control(value)))
        #expect(!result.isError)
    }
    #expect(await observed.count == 3)
    let snapshot = await output.executionResults()
    #expect(snapshot.outputs.count == 4)
    #expect(snapshot.actions.records.isEmpty)
    await output.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog) func onlyCurrentAgentControlsTerminateInputs() {
    #expect(AgentOutput.control("agent.finished").terminalReason == .completed)
    #expect(AgentOutput.control("agent.cancelled").terminalReason == .cancelled)
    #expect(AgentOutput.control("agent.error: failed").terminalReason == .failed)
    for value in ["assistant.finished", "assistant.error: ignored", "agent.historyError: write", "agent.finishedLater"]
    {
        #expect(AgentOutput.control(value).terminalReason == nil)
    }
    #expect(AgentOutput.roundAborted("r").terminalReason == nil)
}

@Test(.actionCatalog) func leaseAcquisitionPreservesOwnerAndReleaseFailures() async throws {
    let manager = AgentManager()
    let session = "lease"
    try await manager.register(ActionFeedbackReceiver(), sessionID: session)
    let resource = ResourceID(rawValue: "test.lease")
    let resources = try ResourceCoordinator(definitions: [
        ResourceDefinition(id: resource, allowedOwners: [.assistant]) {}
    ])
    let output = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: ChannelScheduler(registry: ScheduledFixture(), resources: resources),
        hooks: .init(afterLeaseAcquisition: { try await manager.stop(.assistant) }), sink: { _ in })
    let control = try await output.resourceControl(for: .assistant, sessionID: session)
    do {
        _ = try await control.acquire([resource], .seconds(10))
        Issue.record("An owner retired during acquisition must not receive the lease")
    } catch let failure as NativeCleanupFailure {
        try #require(failure.errors.count == 2)
        #expect(failure.errors[0] as? CommunicationError == .staleIncarnation)
        #expect(failure.errors[1] as? ResourceError == .staleLease)
    }
    await output.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog) @MainActor func agentsSettleIdenticallyNamedRoundsIndependently() async throws {
    let harness = try await GatewayHarness()
    try await harness.root.start()
    let manager = AgentManager()
    let input = AgentPeerTransport(manager: manager)
    let output = AgentOutputRouter(
        manager: manager, requests: input, actions: try AgentActionPorts(harness.actions), sink: { _ in })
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
    try await dispatch(.actionsSubmitted(round), from: first)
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
    let engine = try actions.configureExecution(resources: [])
    try actions.start()
    let root = GatewayContainer()
    let ports = try root.configure()
    let assembly = AgentRuntimeAssembly(
        signals: ports.signals, admission: ports.admission,
        configuration: .init(policy: try bundledExecutionPolicy()))
    let agents = try assembly.bind(observations: root.observations, actions: actions)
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
    _ = try await engine.scopeBoundary(.init(batchID: round, scope: .start), owner: owner)
    let executionID = try await engine.enqueueFixture(invocation: job)
    let settlement = try #require(
        try await engine.scopeBoundary(.init(batchID: round, scope: .end), owner: owner))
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
    let tool = NodeInvocation(id: UUID().uuidString, fixturePath: path.description)
    let failingTool = NodeInvocation(id: UUID().uuidString, fixturePath: path.description, arguments: ["fail": "true"])
    let toolInvocation = FunctionInvocation(tool: tool, context: context, roundID: round)
    let receipt = try await engine.execute(toolInvocation, owner: owner)
    #expect(receipt == .completed)
    await #expect(throws: GatewayTestError.cleanup) {
        try await engine.execute(.init(tool: failingTool, context: context, roundID: round), owner: owner)
    }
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
    let owners = OwnerRegistry()
    let shell = ActionShell(engine: execution, revision: UUID(), owners: owners)
    let channel = try await shell.register(credential: owners.issue(for: owner))
    let handle = try await channel.start(
        roundID: round, context: action.envelope.context, batchID: ExecutionScope.batchID(forRound: round))
    try await AssistantGenerationTransport.consume(stream.stream, publicationChannels: [:]) { envelope in
        switch envelope.output {
        case .roundStarted: break
        case .actionCall:
            try await handle.push(ScheduledAction(envelope: envelope, owner: owner))
        case .actionsSubmitted:
            _ = try await handle.end()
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
    let first = NodeInvocation(id: UUID().uuidString, fixturePath: gatewayPath.description)
    let second = NodeInvocation(id: UUID().uuidString, fixturePath: gatewayPath.description)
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
    let settlement = try await handle.end()
    await #expect(throws: CancellationError.self) { try await settlement.wait() }
    // The router joins the interrupted round after the endpoint has already stopped playback.
    try await handle.cancel()
    try await handle.cancel()
    await #expect(throws: CancellationError.self) { try await settlement.wait() }
    #expect(await effects.count == 2)
    try await harness.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func interruptionAfterActionSubmissionAllowsAnotherRoundOnTheSameSession() async throws {
    let harness = try await GatewayHarness()
    try await harness.root.start()
    let manager = AgentManager()
    let router = AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        actions: try AgentActionPorts(harness.actions), sink: { _ in })
    let agent = ActionFeedbackReceiver(
        descriptor: .init(
            category: .cognition, id: .assistant, name: "Interruption", inputs: [],
            executionContracts: [ExecutionFeedback.contract, ExecutionFeedback.actionResultContract],
            outputs: [.control, .actionCall], capabilities: try CapabilityRegistry(actions: [.fixtureWait])))
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    let identity = try await manager.identity(.assistant)
    harness.caller.incarnation.withLock { $0 = identity }
    func send(_ event: AgentOutput, round: String, call: String? = nil) async throws {
        let input = AgentInput(id: round, sessionID: session, payload: .text("reply"))
        _ = try await router.dispatch(
            .init(source: .assistant, context: input.context, output: event, roundID: round, callID: call))
    }
    let first = UUID().uuidString
    try await send(.roundStarted(first), round: first)
    try await send(.actionCall(ActionCall(System.wait(time: 60))), round: first, call: UUID().uuidString)
    try await send(.actionsSubmitted(first), round: first)
    try await router.cancelCalls(for: agent, sessionID: session, interruptionID: UUID().uuidString)
    let next = UUID().uuidString
    try await send(.roundStarted(next), round: next)
    try await send(.roundFinished(next), round: next)
    #expect(await agent.finishedRounds == [first, next])
    await router.shutdown()
    await manager.stopAll()
    try await harness.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func directCallCanOutliveAnActionRoundWithoutJoiningItsLedger() async throws {
    let entered = GatewayTestGate()
    let release = GatewayTestGate()
    let harness = try await GatewayHarness { _ in
        await entered.release()
        await release.wait()
    }
    try await harness.root.start()
    let job = try gatewayJob(id: "input")
    let owner = try #require(job.owner)
    let context = job.envelope.context
    let owners = OwnerRegistry()
    let shell = ActionShell(engine: harness.execution, revision: UUID(), owners: owners)
    let channel = try await shell.register(credential: owners.issue(for: owner))
    let round = try await channel.start(roundID: "correlation")
    let call = NodeInvocation(id: "native", fixturePath: gatewayPath.description)
    let execution = harness.execution
    async let direct = execution.execute(.init(tool: call, context: context, roundID: round.id), owner: owner)
    await entered.wait()
    do {
        let report = try await round.end().results()
        #expect(report.status == .succeeded && report.executions.isEmpty)
        await release.release()
        let result = try await direct
        #expect(result == .completed)
    } catch {
        await release.release()
        throw error
    }
    try await harness.stop()
}

@Test(.actionCatalog) func rejectedScheduleFencesLaterCallsAndCancelsInsteadOfSealing() async throws {
    let manager = AgentManager()
    let agent = ActionFeedbackReceiver(
        descriptor: .init(
            category: .cognition, id: .assistant, name: "Burst", inputs: [],
            executionContracts: [ExecutionFeedback.contract, ExecutionFeedback.actionResultContract],
            outputs: [.control, .actionCall], capabilities: try CapabilityRegistry(actions: [.fixtureWait])))
    let session = "burst"
    try await manager.register(agent, sessionID: session)
    let attempts = Mutex(0)
    let boundaries = Mutex<[CallScope]>([])
    let router = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        hooks: .init(
            beforeAdmission: {
                attempts.withLock { $0 += 1 }
                throw ActionSchedulingError.channelCapacityExceeded("assistant")
            }, boundary: { boundary in boundaries.withLock { $0.append(boundary.scope) } }), sink: { _ in })
    let input = AgentInput(id: "i", sessionID: session, payload: .text("count"))
    func send(_ event: AgentOutput, call: String? = nil) async throws -> OutputExecutionResult {
        try await router.execute(
            .init(source: .assistant, context: input.context, output: event, roundID: "r", callID: call))
    }
    #expect(try await send(.roundStarted("r")).failure == nil)
    let wait = AgentOutput.actionCall(ActionCall(System.wait(time: 1)))
    let failure = try await send(wait, call: "first")
    #expect(failure.failure?.contains("channelCapacityExceeded") == true)
    let skipped = try await send(wait, call: "second")
    #expect(skipped.failureCode == .cancelled)
    #expect(skipped.failure == failure.failure)
    #expect(try await send(.actionsSubmitted("r")).failure == nil)
    #expect(try await send(.roundFinished("r")).failure == nil)
    #expect(attempts.withLock { $0 } == 1)
    #expect(boundaries.withLock { $0 } == [.start])
    #expect(await agent.finishedRounds == ["r"])
    await router.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog) @MainActor func sealedActionBatchRejectsLateActionsAndReplaysSettlement() async throws {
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
    _ = try await execution.scopeBoundary(.init(batchID: round, scope: .start), owner: owner)
    _ = try await execution.enqueueFixture(invocation: action)
    await entered.wait()
    do {
        let sealedAction = try #require(
            try await execution.scopeBoundary(.init(batchID: round, scope: .end), owner: owner))
        await #expect(throws: ActionSchedulingError.invalidSchedule) {
            _ = try await execution.enqueueFixture(invocation: action)
        }
        await release.release()
        try await sealedAction.wait()
        let repeatedEnd = try #require(
            try await execution.scopeBoundary(.init(batchID: round, scope: .end), owner: owner))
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
    let tool = NodeInvocation(id: UUID().uuidString, fixturePath: path.description)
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
    let firstTool = NodeInvocation(id: tool.id, fixturePath: tool.path, arguments: ["marker": "1"])
    let secondTool = NodeInvocation(
        id: secondRole ? tool.id : UUID().uuidString, fixturePath: tool.path, arguments: ["marker": "2"])
    async let first = execution.execute(.init(tool: firstTool, context: context, roundID: firstRound), owner: owner)
    let admissionDeadline = ContinuousClock.now + .seconds(3)
    while await calls.count == 0 {
        guard .now < admissionDeadline else { throw GatewayTestError.cleanup }
        try await Task.sleep(for: .milliseconds(5))
    }
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await execution.execute(.init(tool: firstTool, context: context, roundID: firstRound), owner: owner)
    }
    async let second = execution.execute(
        .init(tool: secondTool, context: secondContext, roundID: secondRound), owner: secondOwner)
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
        tool: .init(id: "pose", fixturePath: posePath.description), context: context)
    let gaze = FunctionInvocation(
        tool: .init(id: "gaze", fixturePath: gazePath.description), context: context)
    let vision = VisionSession()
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

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func ownerStateRejectsStopDuringPersistenceLookupWithoutShell() async throws {
    actor Consumer: Agent, OwnerStateConsumer {
        nonisolated let descriptor = AgentDescriptor(
            category: .cognition, id: .writer, name: "Owner fixture", inputs: [], outputs: [])
        nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
        private(set) var access: OwnerStateAccess?
        var duringLookup: (@Sendable () async -> Void)?

        func bindStateAccess(_ access: OwnerStateAccess) { self.access = access }
        func stopOnLookup(_ manager: AgentManager) { duringLookup = { await manager.stopAll() } }
        func persistence(session: String) async -> OwnerPersistence {
            await duringLookup?()
            return .init()
        }
        func start() {}
        func pause() {}
        func resume() {}
        func stop() { duringLookup = nil }
        func status() -> AgentStatus { .init(lifecycle: .running, queuedInputs: 0, processedInputs: 0) }
        func receive(_ input: AgentInput) throws { throw HarnessError.unsupportedInput }
    }

    let harness = try await GatewayHarness()
    try await harness.root.start()
    let manager = AgentManager()
    let consumer = Consumer()
    try await manager.register(consumer, sessionID: "writer")
    let router = AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        actions: try AgentActionPorts(harness.actions, scheduling: false), sink: { _ in })
    _ = try await router.bindExecution(for: consumer)
    let access = try #require(await consumer.access)
    let original = try await access.credential("writer")
    await consumer.stopOnLookup(manager)
    await #expect(throws: CommunicationError.staleIncarnation) { try await access.credential("writer") }
    #expect(throws: NodeError.self) { try original.check() }
    await router.shutdown()
    try await harness.stop()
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
