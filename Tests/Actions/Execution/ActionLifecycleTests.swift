import AgentCore
import CallRuntime
import Foundation
import FunctionContracts
import Gateway
import StorageCore
import Testing

@testable import Actions
@testable import Agents
@testable import ExecutionRuntime

private actor LifecycleGate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if open { return }
        await withCheckedContinuation {
            precondition(waiters.count < 8)
            waiters.append($0)
        }
    }
    func release() {
        open = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private actor LifecycleCounter {
    var value = 0
    func increment() { value += 1 }
}

private actor LifecyclePermitBox {
    private var value: ResourceExecutionPermit?
    func capture(_ permit: ResourceExecutionPermit?) { value = permit }
    func get() -> ResourceExecutionPermit? { value }
}

private actor ReceiptAgent: Agent {
    nonisolated let descriptor: AgentDescriptor
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    private var lifecycle: AgentLifecycle = .registered
    private var inbox = FixtureActionReceipts()
    private(set) var activities: [ActivityEvent] = []
    private(set) var lastInput: ExecutionReceipt?
    private var rejectOnce: Bool

    init(id: AgentID = .assistant, rejectOnce: Bool = false, capabilities: CapabilityRegistry? = nil) throws {
        self.rejectOnce = rejectOnce
        descriptor = AgentDescriptor(
            category: .cognition,
            id: id, name: "Receipt fixture", inputs: [],
            executionContracts: [ExecutionFeedback.contract, ExecutionFeedback.actionResultContract, "activity.event"],
            outputs: [.control, .actionCall, .nodeRequest],
            capabilities: try capabilities ?? CapabilityRegistry())
    }
    func start() { lifecycle = .running }
    func pause() { lifecycle = .paused }
    func resume() { lifecycle = .running }
    func stop() { lifecycle = .stopped }
    func status() -> AgentStatus {
        AgentStatus(lifecycle: lifecycle, queuedInputs: 0, processedInputs: inbox.results.count)
    }
    func receive(_ input: AgentInput) throws { throw HarnessError.unsupportedInput }
    func receiveExecution(_ input: ExecutionReceipt) throws {
        guard lifecycle == .running else { throw HarnessError.notRunning }
        if rejectOnce {
            rejectOnce = false
            throw HarnessError.queueFull
        }
        switch input.payload {
        case .executionFeedback(.actionFinished(let result)): inbox.accept(result)
        case .executionFeedback(.roundStarted), .executionFeedback(.roundFinished):
            break
        case .activityEvent(let event):
            guard activities.count < 8 else { throw HarnessError.queueFull }
            activities.append(event)
        default: throw HarnessError.unsupportedInput
        }
        lastInput = input
    }
    func results() -> [ActionResult] { inbox.results }
}

private let lifecyclePath = ActionIdentifier(domain: "Device", module: "Control", function: "perform")
private let armResource = ResourceID(rawValue: "robot.arm")
private let secondResource = ResourceID(rawValue: "robot.head")
private let otherAgent = AgentID(rawValue: "other")

private func lifecycleIsLocked(_ state: ResourceCoordinator.State?) -> Bool {
    if case .locked? = state { return true }
    return false
}

private func lifecycleOwner(_ agent: AgentID = .assistant) -> ExecutionOwner {
    ExecutionOwner(agent: agent, incarnation: UUID().uuidString)
}

private func lifecycleInvocation(
    owner: ExecutionOwner, path: ActionIdentifier = lifecyclePath, lease: ResourceLease? = nil,
    feedback: ActionFeedback = .terminal
) throws -> ScheduledAction {
    try ScheduledAction(
        envelope: OutputEnvelope(
            source: owner.agent,
            context: AgentInput(id: UUID().uuidString, sessionID: "session", payload: .event("test")).context,
            output: .actionCall(ActionCall(actionPath: path))),
        owner: owner, feedback: feedback, lease: lease)
}

private func lifecycleResources(stop: @escaping @Sendable () async throws -> Void = {}) throws -> ResourceCoordinator {
    try ResourceCoordinator(definitions: [
        ResourceDefinition(id: armResource, allowedOwners: [.assistant, otherAgent], stop: stop),
        ResourceDefinition(id: secondResource, allowedOwners: [.assistant, otherAgent], stop: {}),
    ])
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func failedResourceUseUnlocksAndOldPermitCannotAffectNewOwner()
    async throws
{
    let resources = try lifecycleResources()
    let permitBox = LifecyclePermitBox()
    let first = lifecycleOwner()
    await #expect(throws: HarnessError.notRunning) {
        try await resources.run(resources: [armResource], owner: first, lease: nil) {
            #expect(await resources.snapshot()[armResource] == .locked(first))
            await permitBox.capture(ResourceExecutionContext.permit)
            throw HarnessError.notRunning
        }
    }
    #expect(await resources.snapshot()[armResource] == .unlocked)
    let started = LifecycleGate()
    let finish = LifecycleGate()
    let next = lifecycleOwner(otherAgent)
    let running = Task {
        try await resources.run(resources: [armResource], owner: next, lease: nil) {
            await started.release()
            await finish.wait()
        }
    }
    await started.wait()
    let oldPermit = try #require(await permitBox.get())
    await #expect(throws: ResourceError.staleUse) { try await oldPermit.validate([armResource]) }
    #expect(await resources.snapshot()[armResource] == .locked(next))
    await finish.release()
    try await running.value
    #expect(await resources.snapshot()[armResource] == .unlocked)
}

@Test(.actionCatalog) func cancelledResourceExecutionReleasesWithoutReportingSuccess() async throws {
    let resources = try lifecycleResources()
    await #expect(throws: CancellationError.self) {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {
            // A native/custom handler may return without checking its cancellation signal.
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    #expect(await resources.snapshot()[armResource] == .unlocked)
    try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func stopErrorAfterWriterJoinDoesNotPreventNextResourceUse() async throws
{
    let resources = try ResourceCoordinator(definitions: [
        ResourceDefinition(
            id: armResource, allowedOwners: [.assistant, .visionPerception], preempts: [.assistant: [.visionPerception]]
        ) { throw HarnessError.notRunning }
    ])
    let started = LifecycleGate()
    let old = Task {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(.visionPerception), lease: nil) {
            await started.release()
            try await Task.sleep(for: .seconds(60))
        }
    }
    await started.wait()
    let executions = LifecycleCounter()
    await #expect(throws: HarnessError.notRunning) {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {
            await executions.increment()
        }
    }
    _ = await old.result
    #expect(await executions.value == 0)
    #expect(await resources.snapshot()[armResource] == .unlocked)
    try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {
        await executions.increment()
    }
    #expect(await executions.value == 1)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: ["agent", "operation", "shutdown"])
func cancelledResourceOwnerCleanupWaitsForAcknowledgmentAndAllowsAssistant(scope: String) async throws {
    let started = LifecycleGate()
    let stopping = LifecycleGate()
    let finishStop = LifecycleGate()
    let completed = LifecycleCounter()
    let owner = lifecycleOwner(.visionPerception)
    let resources = try ResourceCoordinator(
        definitions: [armResource, secondResource].map {
            ResourceDefinition(
                id: $0, allowedOwners: [.assistant, .visionPerception], executionGroup: armResource,
                preempts: [.assistant: [.visionPerception]]
            ) {
                await stopping.release()
                await finishStop.wait()
            }
        })
    let use = Task {
        try await resources.run(resources: [armResource], owner: owner, lease: nil) {
            await started.release()
            try await Task.sleep(for: .seconds(60))
        }
    }
    await started.wait()
    let closing = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        switch scope {
        case "agent": try await resources.close(endpoint: owner.endpoint, incarnation: owner.incarnation)
        case "operation": try await resources.close(owners: [owner])
        default: try await resources.closeLifecycle(permanently: true)
        }
        await completed.increment()
    }
    await stopping.wait()
    #expect(await completed.value == 0)
    #expect(await resources.snapshot()[armResource] == .locked(owner))
    await finishStop.release()
    try await closing.value
    _ = await use.result
    #expect(await resources.snapshot()[armResource] == .unlocked)
    if scope != "shutdown" {
        try await resources.run(resources: [secondResource], owner: lifecycleOwner(), lease: nil) {}
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: ["release", "acquire"])
func cancelledLeaseCleanupPreservesAcknowledgedUnlock(operation: String) async throws {
    let stops = LifecycleCounter()
    let stopping = LifecycleGate()
    let finishStop = LifecycleGate()
    let resources = try lifecycleResources {
        await stops.increment()
        if await stops.value > 1 {
            await stopping.release()
            await finishStop.wait()
        }
    }
    let owner = lifecycleOwner()
    let lease = try await resources.acquire(resources: [armResource], owner: owner, duration: .seconds(10)) { _ in }
    let cleanup = Task {
        if operation == "release" {
            try await resources.release(lease, owner: owner)
        } else {
            _ = try await resources.acquire(
                resources: [armResource], owner: lifecycleOwner(otherAgent), duration: .seconds(10)
            ) { _ in }
        }
    }
    await stopping.wait()
    cleanup.cancel()
    #expect(await resources.snapshot()[armResource] == .locked(owner))
    await finishStop.release()
    if operation == "release" {
        try await cleanup.value
    } else {
        await #expect(throws: CancellationError.self) { try await cleanup.value }
    }
    #expect(await resources.snapshot()[armResource] == .unlocked)
    #expect(await resources.lease(for: owner, resources: [armResource]) == nil)
    try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func cancelledVisionOwnerRemovalAllowsNextAssistantAction() async throws
{
    let started = LifecycleGate()
    let stopping = LifecycleGate()
    let finishStop = LifecycleGate()
    let actions = LifecycleCounter()
    let resources = try ResourceCoordinator(definitions: [
        ResourceDefinition(id: armResource, allowedOwners: [.assistant, .visionPerception]) {
            await stopping.release()
            await finishStop.wait()
        }
    ])
    let manager = AgentManager()
    let visionSession = UUID().uuidString
    let replySession = UUID().uuidString
    try await manager.register(ReceiptAgent(id: .visionPerception), sessionID: visionSession)
    try await manager.start(.visionPerception)
    let assistant = try ReceiptAgent(
        capabilities: CapabilityRegistry(actions: [
            ActionRegistration(alias: "perform", path: lifecyclePath)
        ]))
    try await manager.register(assistant, sessionID: replySession)
    try await manager.start(.assistant)
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "Test move", kind: .finite, completion: "Acknowledged.",
            resources: [armResource]
        ) { _ in await actions.increment() }
    ])
    let delivery = AgentExecutionFeedbackDelivery(manager: manager)
    let scheduler = ChannelScheduler(
        registry: registry, resources: resources, deliverResult: { await delivery.deliverActionResult($0) })
    let output = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: scheduler, sink: { _ in })
    _ = try await output.resourceControl(for: .visionPerception, sessionID: visionSession)
    let owner = try await manager.executionOwner(
        .visionPerception, incarnation: manager.identity(.visionPerception), sessionID: visionSession)
    let tracking = Task {
        try await resources.run(resources: [armResource], owner: owner, lease: nil) {
            await started.release()
            try await Task.sleep(for: .seconds(60))
        }
    }
    await started.wait()
    // CameraCoordinator cancels its vision connection before its catch removes the Photographer.
    let closeCamera = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await manager.remove(.visionPerception)
    }
    await stopping.wait()
    #expect(await resources.snapshot()[armResource] == .locked(owner))
    #expect(await actions.value == 0)
    await finishStop.release()
    try await closeCamera.value
    _ = await tracking.result
    let parent = AgentInput(id: UUID().uuidString, sessionID: replySession, payload: .event("move"))
    let round = UUID().uuidString
    for event in [
        AgentOutput.roundStarted(round), .actionCall(.init(actionPath: lifecyclePath)), .roundFinished(round),
    ] {
        try await output.dispatch(
            OutputEnvelope(
                source: .assistant, context: parent.context, output: event, roundID: round, taskScope: parent.taskScope)
        )
    }
    #expect(await actions.value == 1)
    #expect(await scheduler.diagnosticSnapshot().records.last?.phase == .succeeded)
    #expect(await resources.snapshot()[armResource] == .unlocked)
    #expect(await assistant.status().lifecycle == .running)
    await output.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func cancelledOwnerCleanupJoinsActualStopBeforeUnlocking() async throws {
    let started = LifecycleGate()
    let finishStop = LifecycleGate()
    let stopStarted = LifecycleGate()
    let owner = lifecycleOwner(.visionPerception)
    let resources = try ResourceCoordinator(
        definitions: [
            ResourceDefinition(id: armResource, allowedOwners: [.assistant, .visionPerception]) {
                await stopStarted.release()
                await finishStop.wait()
            }
        ])
    let tracking = Task {
        try await resources.run(resources: [armResource], owner: owner, lease: nil) {
            await started.release()
            try await Task.sleep(for: .seconds(60))
        }
    }
    await started.wait()
    let closing = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await resources.close(owners: [owner])
    }
    await stopStarted.wait()
    #expect(await resources.snapshot()[armResource] == .locked(owner))
    #expect(await resources.activeCleanupCount() == 1)
    await #expect(throws: ResourceError.busy) {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {}
    }
    await finishStop.release()
    try await closing.value
    _ = await tracking.result
    for _ in 0..<10000 {
        if await resources.activeCleanupCount() == 0 { break }
        await Task.yield()
    }
    #expect(await resources.activeCleanupCount() == 0)
    #expect(await resources.snapshot()[armResource] == .unlocked)
    try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func resourcePreemptionJoinsOldWriterAndRejectsReverseTakeover()
    async throws
{
    let permitBox = LifecyclePermitBox()
    let group = ResourceID(rawValue: "device.writer")
    let resources = try ResourceCoordinator(
        definitions: [armResource, secondResource].map {
            ResourceDefinition(
                id: $0, allowedOwners: [.assistant, .visionPerception], executionGroup: group,
                preempts: [.assistant: [.visionPerception]]
            ) {}
        })
    let started = LifecycleGate()
    let cleaning = LifecycleGate()
    let releaseCleanup = LifecycleGate()
    let admitted = LifecycleGate()
    let releaseAssistant = LifecycleGate()
    let count = LifecycleCounter()
    let old = Task {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(.visionPerception), lease: nil) {
            await permitBox.capture(ResourceExecutionContext.permit)
            await started.release()
            do { try await Task.sleep(for: .seconds(60)) } catch {
                await cleaning.release()
                await releaseCleanup.wait()
                throw error
            }
        }
    }
    await started.wait()
    // A disjoint ID still shares the same physical writer.
    let assistant = Task {
        try await resources.run(resources: [secondResource], owner: lifecycleOwner(), lease: nil) {
            await count.increment()
            await admitted.release()
            await releaseAssistant.wait()
        }
    }
    await cleaning.wait()
    #expect(await count.value == 0)
    #expect(await resources.snapshot().values.allSatisfy { lifecycleIsLocked($0) })
    let oldPermit = try #require(await permitBox.get())
    await #expect(throws: ResourceError.staleUse) { try await oldPermit.validate([armResource]) }
    await #expect(throws: ResourceError.busy) {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(.visionPerception), lease: nil) {}
    }
    await releaseCleanup.release()
    await admitted.wait()
    await #expect(throws: CancellationError.self) { try await old.value }
    await #expect(throws: ResourceError.busy) {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(.visionPerception), lease: nil) {}
    }
    await #expect(throws: ResourceError.busy) {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(), lease: nil) {}
    }
    await releaseAssistant.release()
    try await assistant.value
    try await resources.run(resources: [armResource], owner: lifecycleOwner(.visionPerception), lease: nil) {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func resourcePreemptionKeepsWholeWriterLockedUntilJoin()
    async throws
{
    let started = LifecycleGate()
    let releaseCleanup = LifecycleGate()
    let cleanupStarted = LifecycleGate()
    let count = LifecycleCounter()
    let resources = try ResourceCoordinator(
        definitions: [armResource, secondResource].map {
            ResourceDefinition(
                id: $0, allowedOwners: [.assistant, .visionPerception], executionGroup: armResource,
                preempts: [.assistant: [.visionPerception]]
            ) {}
        })
    let old = Task {
        try await resources.run(resources: [armResource], owner: lifecycleOwner(.visionPerception), lease: nil) {
            await started.release()
            do { try await Task.sleep(for: .seconds(60)) } catch {
                await cleanupStarted.release()
                await releaseCleanup.wait()
                throw error
            }
        }
    }
    await started.wait()
    let replacement = Task {
        try await resources.run(resources: [secondResource], owner: lifecycleOwner(), lease: nil) {
            await count.increment()
        }
    }
    await cleanupStarted.wait()
    #expect(await count.value == 0)
    #expect(await resources.snapshot().values.allSatisfy { lifecycleIsLocked($0) })
    await #expect(throws: ResourceError.busy) {
        try await resources.run(resources: [secondResource], owner: lifecycleOwner(), lease: nil) {}
    }
    await releaseCleanup.release()
    _ = await old.result
    try await replacement.value
    for _ in 0..<100 {
        if await resources.activeCleanupCount() == 0 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await resources.activeCleanupCount() == 0)
    #expect(await resources.snapshot().values.allSatisfy { $0 == .unlocked })
    try await resources.run(resources: [secondResource], owner: lifecycleOwner(), lease: nil) {
        await count.increment()
    }
    #expect(await count.value == 2)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func actionResultsRetryDeliveryWithoutRepeatingEffects() async throws {
    let manager = AgentManager()
    let agent = try ReceiptAgent(rejectOnce: true)
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(.assistant)
    let owner = try await manager.executionOwner(
        .assistant, incarnation: manager.identity(.assistant), sessionID: session)
    let input = AgentPeerTransport(manager: manager)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let counter = LifecycleCounter()
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(path: lifecyclePath, displayName: "测试动作", kind: .finite, completion: "Effect completed.") {
            _ in
            await counter.increment()
        }
    ])
    let scheduler = ChannelScheduler(registry: registry) { await resultDelivery.deliverActionResult($0) }
    let invocation = try lifecycleInvocation(owner: owner)
    let execution = try await scheduler.enqueueFixture(invocation: invocation)
    try await scheduler.finish(
        scope: .input(invocation.envelope.inputID), source: .endpoint(try #require(invocation.owner)))
    await scheduler.finishResultDelivery()
    let results = await agent.results()
    #expect(results.count == 1 && results.first?.executionID == execution)
    #expect(results.first?.status == .succeeded && results.first?.effect == .contractCompleted)
    #expect(await counter.value == 1)
    #expect(await scheduler.resultSnapshot().last?.delivery == "accepted")
    if let result = results.first {
        #expect(await resultDelivery.deliverActionResult(result) == .accepted)
        #expect(await agent.results().count == 1)

    }
}

@Test(.actionCatalog) func resultRedeliveryStopsAtTheLimitAndFailsTheRound() async throws {
    let counter = LifecycleCounter()
    let attempts = LifecycleCounter()
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(path: lifecyclePath, displayName: "测试动作", kind: .finite, completion: "Effect completed.") {
            _ in
            await counter.increment()
        }
    ])
    let scheduler = ChannelScheduler(registry: registry, resultDeliveryTimeout: .seconds(2)) { _ in
        await attempts.increment()
        return .retry
    }
    let owner = lifecycleOwner()
    let roundID = UUID().uuidString
    let invocation = try ScheduledAction(
        envelope: OutputEnvelope(
            source: owner.agent,
            context: AgentInput(id: UUID().uuidString, sessionID: "session", payload: .event("test")).context,
            output: .actionCall(ActionCall(actionPath: lifecyclePath)), roundID: roundID),
        owner: owner, feedback: .terminal)
    try await scheduler.enqueueFixture(invocation: invocation)
    try await scheduler.finish(scope: invocation.envelope.schedulingScope, source: .endpoint(owner))
    await scheduler.finishResultDelivery()
    #expect(await counter.value == 1)
    #expect(await attempts.value > 1)
    let record = try #require(await scheduler.resultSnapshot().last)
    #expect(record.delivery == "expired" && record.result?.invocation != nil)
    do {
        try await scheduler.finishBatchDelivery(ExecutionScope.batchID(forRound: roundID), owner: owner)
        Issue.record("An expired result must fail round delivery")
    } catch ActionSchedulingError.resultDeliveryFailed(_, _, let state) {
        #expect(state == "expired")
    }
}

@Test(.actionCatalog) func resultAndActivityDeliveryNeverCrossAgentIncarnations() async throws {
    let manager = AgentManager()
    let old = try ReceiptAgent()
    let session = UUID().uuidString
    try await manager.register(old, sessionID: session)
    try await manager.start(.assistant)
    let owner = try await manager.executionOwner(
        .assistant, incarnation: manager.identity(.assistant), sessionID: session)
    try await manager.remove(.assistant)
    let replacement = try ReceiptAgent()
    try await manager.register(replacement, sessionID: session)
    try await manager.start(.assistant)
    let signals = SignalTransport()
    let input = AgentPeerTransport(manager: manager, signals: signals)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let result = ActionResult(
        executionID: UUID().uuidString, owner: owner, path: lifecyclePath, causality: .root(),
        status: .succeeded, effect: .contractCompleted, completion: .completed)
    #expect(await resultDelivery.deliverActionResult(result) == .closed)
    #expect(
        await resultDelivery.deliverActivityEvent(
            ActivityEvent(
                activityID: UUID().uuidString, owner: owner, state: .failed, sequence: 1, causality: .root())
        )
            == .closed)
    #expect(await replacement.results().isEmpty)
    #expect(await replacement.activities.isEmpty)
    let current = try await manager.executionOwner(
        .assistant, incarnation: manager.identity(.assistant), sessionID: session)
    let currentResult = ActionResult(
        executionID: UUID().uuidString, owner: current, path: lifecyclePath, causality: .root(),
        status: .succeeded, effect: .contractCompleted, completion: .completed)
    #expect(await resultDelivery.deliverActionResult(currentResult) == .accepted)
    #expect(await replacement.results() == [currentResult])
    let activity = ActivityEvent(
        activityID: UUID().uuidString, owner: current, state: .started, sequence: 1, causality: .root())
    #expect(await resultDelivery.deliverActivityEvent(activity) == .accepted)
    #expect(await replacement.activities == [activity])
    var traces = try await input.observeSignals().makeAsyncIterator()
    #expect(await traces.next()?.records.isEmpty == true)
    #expect(await signals.statistics().endpoints == 0)
    #expect(await signals.statistics().deliveries == 0)
    await input.shutdown()
    #expect(await resultDelivery.deliverActivityEvent(activity) == .accepted)
    await resultDelivery.close()
    #expect(await resultDelivery.deliverActivityEvent(activity) == .closed)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func terminalSlotIsReservedBeforeActionAdmissionAndDoesNotHoldLane()
    async throws
{
    let deliveryStarted = LifecycleGate()
    let releaseDelivery = LifecycleGate()
    let counter = LifecycleCounter()
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(path: lifecyclePath, displayName: "测试动作", kind: .state, completion: "State committed.") { _ in
            await counter.increment()
        }
    ])
    let scheduler = ChannelScheduler(registry: registry, resultCapacity: 1) { _ in
        await deliveryStarted.release()
        await releaseDelivery.wait()
        return .accepted
    }
    let owner = lifecycleOwner()
    let first = try lifecycleInvocation(owner: owner)
    try await scheduler.enqueueFixture(invocation: first)
    try await scheduler.finish(scope: .input(first.envelope.inputID), source: .endpoint(try #require(first.owner)))
    await deliveryStarted.wait()
    await #expect(throws: ActionSchedulingError.resultCapacityExceeded) {
        try await scheduler.enqueueFixture(invocation: lifecycleInvocation(owner: owner))
    }
    let noFeedback = try lifecycleInvocation(owner: owner, feedback: .none)
    try await scheduler.enqueueFixture(invocation: noFeedback)
    try await scheduler.finish(
        scope: .input(noFeedback.envelope.inputID), source: .endpoint(try #require(noFeedback.owner)))
    #expect(await counter.value == 2)
    await releaseDelivery.release()
    await scheduler.finishResultDelivery()
}

@Test(.actionCatalog) func activityStartReturnsAHandleWithoutWaitingForActivityTermination() async throws {
    let activityID = UUID().uuidString
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "测试动作", kind: .activityStart, completion: "Capture active.",
            completing: { _ in
                .activityStarted(activityID)
            })
    ])
    let scheduler = ChannelScheduler(registry: registry) { _ in .accepted }
    let invocation = try lifecycleInvocation(owner: lifecycleOwner())
    try await scheduler.enqueueFixture(invocation: invocation)
    try await scheduler.finish(
        scope: .input(invocation.envelope.inputID), source: .endpoint(try #require(invocation.owner)))
    await scheduler.finishResultDelivery()
    #expect(await scheduler.resultSnapshot().last?.result?.completion == .activityStarted(activityID))
}

@Test(.actionCatalog) func resourceGroupsRejectUnauthorizedPartialAcquisitionAndStaleRelease() async throws {
    let resources = try lifecycleResources()
    let owner = lifecycleOwner()
    await #expect(throws: ResourceError.unknownResource) {
        try await resources.acquire(
            resources: [armResource, ResourceID(rawValue: "missing")], owner: owner, duration: .seconds(10)
        ) { _ in }
    }
    #expect(await resources.snapshot()[armResource] == .unlocked)
    await #expect(throws: ResourceError.unauthorized) {
        try await resources.acquire(
            resources: [armResource], owner: lifecycleOwner(AgentID(rawValue: "forbidden")), duration: .seconds(10)
        ) { _ in }
    }
    let revocations = LifecycleCounter()
    let first = try await resources.acquire(
        resources: [armResource, secondResource], owner: owner, duration: .seconds(10)
    ) { _ in await revocations.increment() }
    let replacementOwner = lifecycleOwner(otherAgent)
    let replacement = try await resources.acquire(
        resources: [armResource], owner: replacementOwner, duration: .seconds(10)
    ) { _ in }
    #expect(await resources.snapshot()[secondResource] == .unlocked)
    #expect(await revocations.value == 2)  // Initial gate and subsequent owner revocation.
    await #expect(throws: ResourceError.staleLease) { try await resources.release(first, owner: owner) }
    #expect(await resources.snapshot()[armResource] == .locked(replacementOwner))
    await #expect(throws: ResourceError.staleLease) {
        try await resources.renew(replacement, owner: owner, duration: .seconds(10))
    }
    try await resources.release(replacement, owner: replacementOwner)
}

@Test func standaloneResourceLeaseEnforcesItsRequestSize() async throws {
    let ids = (1...9).map { ResourceID(rawValue: "fixture.lease.\($0)") }
    let coordinator = try ResourceCoordinator(
        definitions: ids.map {
            ResourceDefinition(id: $0, allowedOwners: [.assistant], stop: {})
        })
    let owner = lifecycleOwner()
    await #expect(throws: ResourceError.capacityExceeded) {
        try await coordinator.acquire(resources: Set(ids), owner: owner, duration: .seconds(10)) { _ in }
    }
    let expected = Set(ids.prefix(8))
    let lease = try await coordinator.acquire(resources: expected, owner: owner, duration: .seconds(10)) { _ in }
    #expect(lease.resources == expected)
    try await coordinator.release(lease, owner: owner)
}

private actor RevocationDevice {
    let running = LifecycleGate()
    let stopped = LifecycleGate()
    private var active = false
    private(set) var starts = 0
    func perform() async throws {
        starts += 1
        active = true
        await running.release()
        await stopped.wait()
        try Task.checkCancellation()
    }
    func stop() async {
        if active {
            active = false
            await stopped.release()
        }
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func takeoverCancelsQueuedWorkAndJoinsDeviceStopBeforeGrant()
    async throws
{
    let device = RevocationDevice()
    let resources = try lifecycleResources { await device.stop() }
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "测试动作", kind: .finite, completion: "Device stopped.",
            resources: [armResource]
        ) {
            _ in
            try await device.perform()
        }
    ])
    let scheduler = ChannelScheduler(registry: registry, resources: resources)
    let owner = lifecycleOwner()
    let lease = try await resources.acquire(resources: [armResource], owner: owner, duration: .seconds(10)) {
        await scheduler.cancel(resources: $0)
    }
    let invocation = try lifecycleInvocation(owner: owner, lease: lease, feedback: .none)
    try await scheduler.enqueueFixture(invocation: invocation)
    await device.running.wait()
    let queued = try lifecycleInvocation(owner: owner, lease: lease, feedback: .none)
    try await scheduler.enqueueFixture(invocation: queued)
    let next = lifecycleOwner(otherAgent)
    let replacement = try await resources.acquire(resources: [armResource], owner: next, duration: .seconds(10)) {
        await scheduler.cancel(resources: $0)
    }
    #expect(await device.starts == 1)
    #expect(await resources.snapshot()[armResource] == .locked(next))
    #expect(await scheduler.diagnosticSnapshot().records.filter { $0.phase == .cancelled }.count == 2)
    await #expect(throws: CancellationError.self) { try await scheduler.enqueueFixture(invocation: invocation) }
    let stale = try lifecycleInvocation(owner: owner, lease: lease, feedback: .none)
    await #expect(throws: ResourceError.staleLease) { try await scheduler.enqueueFixture(invocation: stale) }
    try await resources.release(replacement, owner: next)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func cleanupKeepsLockUntilActualCleanupFinishes() async throws {
    let releaseStop = LifecycleGate()
    let stopStarted = LifecycleGate()
    let resources = try ResourceCoordinator(
        definitions: [
            ResourceDefinition(id: armResource, allowedOwners: [.assistant]) {
                await stopStarted.release()
                await releaseStop.wait()
            }
        ])
    let acquiring = Task {
        try await resources.acquire(resources: [armResource], owner: lifecycleOwner(), duration: .seconds(10)) { _ in }
    }
    await stopStarted.wait()
    #expect(lifecycleIsLocked(await resources.snapshot()[armResource]))
    await #expect(throws: ResourceError.busy) {
        _ = try await resources.acquire(resources: [armResource], owner: lifecycleOwner(), duration: .seconds(10)) {
            _ in
        }
    }
    await releaseStop.release()
    let acquired = try await acquiring.value
    try await resources.release(acquired, owner: acquired.owner)
    for _ in 0..<10000 {
        if await resources.activeCleanupCount() == 0 { break }
        await Task.yield()
    }
    #expect(await resources.activeCleanupCount() == 0)
    #expect(await resources.snapshot()[armResource] == .unlocked)
    let owner = lifecycleOwner()
    let lease = try await resources.acquire(resources: [armResource], owner: owner, duration: .seconds(10)) { _ in }
    try await resources.release(lease, owner: owner)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func leasesExpireAndStopWithoutAnotherCaller() async throws {
    let expirationStop = LifecycleGate()
    let count = LifecycleCounter()
    let resources = try lifecycleResources {
        await count.increment()
        if await count.value > 1 { await expirationStop.release() }
    }
    let owner = lifecycleOwner()
    let lease = try await resources.acquire(resources: [armResource], owner: owner, duration: .milliseconds(20)) { _ in
    }
    await expirationStop.wait()
    for _ in 0..<10000 {
        if await resources.snapshot()[armResource] == .unlocked { break }
        await Task.yield()
    }
    #expect(await resources.snapshot()[armResource] == .unlocked)
    await #expect(throws: ResourceError.staleLease) {
        try await resources.renew(lease, owner: owner, duration: .seconds(1))
    }
}

@Test(.actionCatalog) func protectedToolResolvesSharedDefinitionResourcesBeforeExecution() async throws {
    let resources = try lifecycleResources()
    let original = lifecycleOwner()
    let lease = try await resources.acquire(resources: [armResource], owner: original, duration: .seconds(10)) { _ in }
    let manager = AgentManager()
    let capabilities = try CapabilityRegistry(tools: [ToolRegistration(alias: "move", path: "Fixture.Control.move")])
    let agent = try ReceiptAgent(id: otherAgent, capabilities: capabilities)
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(otherAgent)
    let input = AgentPeerTransport(manager: manager)
    let count = LifecycleCounter()
    let definition = ActionBinding(
        path: .init(domain: "Fixture", module: "Control", function: "move"), displayName: "Move",
        kind: .finite, completion: "Effect accepted.", protocols: [.tool], executionPolicy: .direct,
        resolvingResources: { _ in [ActionResource(rawValue: armResource.rawValue)] },
        handler: { _ in await count.increment() })
    let tools = try DirectFixture(modules: [DynamicResourceToolFixture(definitions: [definition])])
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: tools,
        actions: ChannelScheduler(registry: ScheduledFixture(), resources: resources), sink: { _ in })
    let rejected = try await output.dispatch(
        OutputEnvelope(
            source: otherAgent,
            context: AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("test")).context,
            output: .nodeRequest(
                NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.move", arguments: [:]))))
    #expect(rejected?.isError == true)
    #expect(await count.value == 0)
    try await resources.release(lease, owner: original)
}

@Test(.actionCatalog) func controlPortsAreBoundToTheirAgentIncarnation() async throws {
    let resources = try lifecycleResources()
    let manager = AgentManager()
    let agent = try ReceiptAgent()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(.assistant)
    let output = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: ChannelScheduler(registry: ScheduledFixture(), resources: resources), sink: { _ in })
    let control = try await output.resourceControl(for: .assistant, sessionID: session)
    let lease = try await control.acquire([armResource], .seconds(10))
    try await manager.remove(.assistant)
    await #expect(throws: CommunicationError.staleIncarnation) { try await control.renew(lease, .seconds(10)) }
    // AgentManager stop hooks automatically clean the lease; stale release cannot affect later owners.
    await #expect(throws: ResourceError.staleLease) { try await control.release(lease) }
    #expect(await resources.snapshot()[armResource] == .unlocked)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func sessionCloseStopsResourceBeforeJoiningCancelledHandler()
    async throws
{
    let device = RevocationDevice()
    let resources = try lifecycleResources { await device.stop() }
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "测试动作", kind: .finite, completion: "Device stopped.",
            resources: [armResource]
        ) {
            _ in
            try await device.perform()
        }
    ])
    let scheduler = ChannelScheduler(registry: registry, resources: resources)
    let manager = AgentManager()
    let output = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: scheduler, sink: { _ in })
    let agent = try ReceiptAgent(rejectOnce: false)
    try await manager.register(agent)
    let owner = try await manager.executionOwner(
        .assistant, incarnation: manager.identity(.assistant), sessionID: "session")
    try await scheduler.enqueueFixture(invocation: lifecycleInvocation(owner: owner, feedback: .none))
    await device.running.wait()
    try await output.cancel(sessionID: "session")
    #expect(await resources.snapshot()[armResource] == .unlocked)
    #expect(await scheduler.diagnosticSnapshot().records.last?.phase == .cancelled)
}

@Test(.actionCatalog) func activityCompletionMustMatchItsRegisteredKind() async throws {
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "测试动作", kind: .finite, completion: "Finite operation.",
            completing: { _ in
                .activityStarted(UUID().uuidString)
            })
    ])
    await #expect(throws: ActionExecutionError.invalidCompletion) {
        try await FunctionExecutor(registry: registry).execute(lifecycleInvocation(owner: lifecycleOwner()))
    }
}

@Test(.actionCatalog) func failedActionReportsReachTheAgentWithoutAllowingSuccessOnlyCompletion() async throws {
    let manager = AgentManager()
    let agent = try ReceiptAgent()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(.assistant)
    let owner = try await manager.executionOwner(
        .assistant, incarnation: manager.identity(.assistant), sessionID: session)
    let input = AgentPeerTransport(manager: manager)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "Simulated failure", kind: .finite, completion: "Report retained.",
            completing: { _ in
                .report(ActionReport.failure(.handlerFailed))
            })
    ])
    let scheduler = ChannelScheduler(registry: registry) { await resultDelivery.deliverActionResult($0) }
    let invocation = try lifecycleInvocation(owner: owner)
    _ = try await scheduler.enqueueFixture(invocation: invocation)
    try await scheduler.finish(scope: .input(invocation.envelope.inputID), source: .endpoint(owner))
    await scheduler.finishResultDelivery()
    let results = await agent.results()
    #expect(results.count == 1 && results.first?.status == .failed)
    #expect(results.first?.report != nil && results.first?.failure == .handlerFailed)
    let invalid = ActionResult(
        executionID: UUID().uuidString, owner: owner, path: lifecyclePath, causality: .root(),
        status: .failed, effect: .unknown, completion: .completed, failure: .handlerFailed)
    #expect(await resultDelivery.deliverActionResult(invalid) == .closed)
    #expect(await agent.results().count == 1)
    await scheduler.shutdown()
    try await manager.stop(.assistant)
}

private struct DynamicResourceToolFixture: FixtureRoutes { let definitions: [ActionBinding] }

@Test(.actionCatalog) func scheduledFeedbackPreservesInitiatingCausalChainAfterInputExpiry() async throws {
    let session = UUID().uuidString
    let agent = try ReceiptAgent()
    let manager = AgentManager()
    try await manager.register(agent, sessionID: session)
    try await manager.start(.assistant)
    let owner = try await manager.executionOwner(
        .assistant, incarnation: manager.identity(.assistant), sessionID: session)
    let resultDelivery = AgentExecutionFeedbackDelivery(manager: manager)
    let root = UUID().uuidString
    let turn = AgentTurn(id: UUID().uuidString, ordinal: 9)
    let payload = InputPayload.event("fixture")
    let input = AgentInput(
        id: UUID().uuidString,
        sessionID: session, payload: payload,
        metadata: .init(
            payload: payload, rootID: root, parentID: UUID().uuidString,
            deadline: .now.advanced(by: .seconds(-1))), turn: turn)
    let call = ActionCall(actionPath: lifecyclePath)
    let invocation = try ScheduledAction(
        envelope: .init(source: .assistant, context: input.context, output: .actionCall(call), sequence: 17),
        owner: owner, feedback: .terminal)
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: lifecyclePath, displayName: "Fixture", kind: .finite,
            completion: "Completed.", handler: { _ in })
    ])
    let scheduler = ChannelScheduler(registry: registry) {
        await resultDelivery.deliverActionResult($0)
    }
    _ = try await scheduler.enqueueFixture(invocation: invocation)
    try await scheduler.finish(scope: .input(input.id), source: .endpoint(owner))
    await scheduler.finishResultDelivery()
    let received = try #require(await agent.lastInput)
    #expect(received.causality.rootID == root && received.causality.inputID == input.id)
    #expect(received.causality.sequence == 17)
    #expect(received.causality.turn == turn)
    #expect(received.deadline == nil)
    #expect(
        await agent.results().first?.causality
            == ExecutionCausality(
                envelope: OutputEnvelope(
                    source: .assistant, context: input.context, output: .actionCall(call), sequence: 17)))
    await scheduler.shutdown()
    try await manager.stop(.assistant)
}

private actor ProducerCancellationProbe {
    let entered = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(4))
    var cleaned: Set<String> = []
    func run(_ id: String) async throws -> ActionCompletion {
        entered.continuation.yield(id)
        do { try await Task.sleep(for: .seconds(60)) } catch {
            cleaned.insert(id)
            throw error
        }
        return .completed
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func hostProducerCancellationPreservesOtherSessionAndOtherAgent() async throws {
    let probe = ProducerCancellationProbe()
    let manager = AgentManager()
    let agent = try ReceiptAgent()
    let other = try ReceiptAgent(id: otherAgent)
    try await manager.register(agent)
    try await manager.register(other)
    try await manager.start(.assistant)
    try await manager.start(otherAgent)
    let displayPath = ActionIdentifier(domain: "Fixture", module: "Display", function: "perform")
    let registry = try ScheduledFixture(
        definitions: [lifecyclePath, displayPath].map { path in
            ActionBinding(
                path: path, displayName: "Fixture", kind: .finite, completion: "Actual completion.",
                completing: { invocation in try await probe.run(try #require(invocation.call.parameters["id"])) })
        })
    let scheduler = ChannelScheduler(registry: registry)
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: scheduler, sink: { _ in })
    let session = UUID().uuidString
    let assistantIdentity = try await manager.identity(.assistant)
    let otherIdentity = try await manager.identity(otherAgent)
    var original: OutputEnvelope?
    let current = try await manager.executionOwner(.assistant, incarnation: assistantIdentity, sessionID: session)
    for (id, path, owner) in [
        (
            "current", lifecyclePath,
            current
        ),
        (
            "otherSession", displayPath,
            try await manager.executionOwner(.assistant, incarnation: assistantIdentity, sessionID: UUID().uuidString)
        ),
        (
            "otherAgent", lifecyclePath,
            try await manager.executionOwner(otherAgent, incarnation: otherIdentity, sessionID: session)
        ),
    ] {
        let input = AgentInput(
            id: UUID().uuidString, sessionID: try await manager.session(for: owner), payload: .text(id))
        let envelope = OutputEnvelope(
            source: owner.agent, context: input.context,
            output: .actionCall(ActionCall(actionPath: path, parameters: ["id": id])),
            taskScope: input.taskScope)
        if id == "current" { original = envelope }
        try await scheduler.enqueueFixture(
            invocation: ScheduledAction(envelope: envelope, owner: owner, feedback: .none))
    }
    var entered = probe.entered.stream.makeAsyncIterator()
    let first = await entered.next()
    let second = await entered.next()
    #expect(Set([first, second].compactMap { $0 }) == ["current", "otherSession"])
    try await gateway.cancelCalls(for: agent, sessionID: session)
    #expect(await probe.cleaned == ["current"])
    #expect(await entered.next() == "otherAgent")
    let cancelled = try #require(original)
    await #expect(throws: CancellationError.self) {
        try await scheduler.finish(
            scope: cancelled.schedulingScope,
            source: .endpoint(current))
    }
    await gateway.shutdown()
    #expect(await probe.cleaned == ["current", "otherSession", "otherAgent"])
    await manager.stopAll()
}

@Test(.actionCatalog) func currentContextResourceRunFindsLeaseAndRejectsMissingOwner() async throws {
    let owner = lifecycleOwner()
    let resources = try ResourceCoordinator(definitions: [
        ResourceDefinition(id: armResource, allowedOwners: [.assistant], requiresLease: true, stop: {})
    ])
    let lease = try await resources.acquire(
        resources: [armResource], owner: owner, duration: .seconds(30), revoke: { _ in })
    #expect(await resources.isSettled(armResource))
    await #expect(throws: ResourceError.staleLease) {
        try await resources.runInCurrentContext(resources: [armResource]) { 1 }
    }
    let value = try await ResourceExecutionContext.$owner.withValue(owner) {
        try await resources.runInCurrentContext(resources: [armResource]) {
            #expect(ResourceExecutionContext.owner == owner)
            try await ResourceExecutionContext.permit?.validate([armResource])
            return 7
        }
    }
    #expect(value == 7)
    try await resources.release(lease, owner: owner)
    #expect(await resources.isSettled(armResource))
    try await resources.closeLifecycle(permanently: true)
}

@Test(.actionCatalog) func resourceSettlementDistinguishesActiveTransientWork() async throws {
    let resources = try lifecycleResources()
    let entered = LifecycleGate()
    let finish = LifecycleGate()
    #expect(await resources.isSettled(armResource))
    let work = Task {
        try await resources.runInCurrentContext(resources: [armResource]) {
            await entered.release()
            await finish.wait()
        }
    }
    await entered.wait()
    #expect(await !resources.isSettled(armResource))
    await finish.release()
    try await work.value
    #expect(await resources.isSettled(armResource))
    try await resources.closeLifecycle(permanently: true)
}

private struct RoundSettlementFixture {
    let owner = lifecycleOwner()
    let scheduler: ChannelScheduler
    let port: ActionsExecutionPort
    init(failEnd: Bool = false) {
        let descriptor = ActionExecutionDescriptor(
            path: lifecyclePath,
            declaration: .init(path: lifecyclePath, doc: "Fixture", tagForm: .both),
            displayName: "Effect", kind: .finite, protocols: [.action], executionPolicy: .scheduled,
            directResultPolicy: .completionOnly)
        port = ActionsExecutionPort(
            catalog: { .init(revision: UUID(), entries: [descriptor]) },
            prepare: { _, _ in
                .init(id: UUID(), revision: UUID(), descriptor: descriptor, resources: [], budget: .default)
            },
            execute: { _ in
                if failEnd && ActionTagRuntime.current.boundary == .end { throw ActionExecutionError.invalidInvocation }
                return .completed
            }, discard: { _ in })
        scheduler = ChannelScheduler(
            fixedHostSources: ["assistant", "writer", "fixture"], executor: port,
            deliverResult: { $0.executionID == "closed" ? .closed : .accepted })
    }
    func request(
        _ round: String, id: String = UUID().uuidString, phase: CallScope? = nil, feedback: ActionFeedback = .terminal
    ) throws -> ScheduledAction {
        let context = ActionExecutionContext(source: owner.endpoint, sessionID: "session", inputID: round)
        return try ScheduledAction(
            envelope: .init(
                schedulingScope: .batch(round),
                context: context),
            call: .init(actionPath: lifecyclePath), executionID: id, owner: owner,
            feedback: feedback, scope: phase)
    }
}

@Test func roundFailureSurvivesResultHistoryEviction() async throws {
    let fixture = RoundSettlementFixture()
    let scheduler = fixture.scheduler
    try await scheduler.enqueueFixture(invocation: fixture.request("A", id: "closed"))
    try await scheduler.finish(scope: .batch("A"), source: .endpoint(fixture.owner))
    for index in 0..<256 {
        let round = "B-\(index)"
        try await scheduler.enqueueFixture(invocation: fixture.request(round))
        try await scheduler.finish(scope: .batch(round), source: .endpoint(fixture.owner))
        try await scheduler.finishBatchDelivery(round, owner: fixture.owner)
    }
    #expect(!(await scheduler.resultSnapshot()).contains { $0.executionID == "closed" })
    for _ in 0..<2 {
        await #expect(
            throws: ActionSchedulingError.resultDeliveryFailed(
                executionID: "closed", path: lifecyclePath.description, state: "closed")
        ) {
            try await scheduler.finishBatchDelivery("A", owner: fixture.owner)
        }
    }
    await scheduler.shutdown()
}

@Test(arguments: [ActionFeedback.none, .terminal]) func failedEndIsVisibleDuringSettlement(
    _ feedback: ActionFeedback
)
    async throws
{
    let fixture = RoundSettlementFixture(failEnd: true)
    let scheduler = fixture.scheduler
    try await scheduler.enqueueFixture(invocation: fixture.request("C", phase: .start, feedback: feedback))
    try await scheduler.enqueueFixture(invocation: fixture.request("C", phase: .end, feedback: feedback))
    try await scheduler.enqueueFixture(invocation: fixture.request("C", id: "sibling", feedback: feedback))
    await #expect(throws: NativeCleanupFailure.self) {
        try await scheduler.finish(scope: .batch("C"), source: .endpoint(fixture.owner))
    }
    await #expect(throws: NativeCleanupFailure.self) {
        try await scheduler.finishBatchDelivery("C", owner: fixture.owner)
    }
    #expect(await scheduler.executionSnapshot().records.first { $0.id == "sibling" }?.phase == .succeeded)
    await scheduler.shutdown()
}

@Test func conflictingExecutionIdentityIsRejectedAcrossScopes() async throws {
    let fixture = RoundSettlementFixture()
    let scheduler = fixture.scheduler
    let first = try fixture.request("D", id: "reused")
    try await scheduler.enqueueFixture(invocation: first)
    try await scheduler.enqueueFixture(invocation: first)
    let conflict = try fixture.request("E", id: first.executionID)
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await scheduler.enqueueFixture(invocation: conflict)
    }
    try await scheduler.finish(scope: .batch("D"), source: .endpoint(fixture.owner))
    try await scheduler.finishBatchDelivery("D", owner: fixture.owner)
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await scheduler.enqueueFixture(invocation: conflict)
    }
    #expect(await scheduler.executionSnapshot().records.map(\.inputID) == ["D"])
    await scheduler.shutdown()
}

@Test(arguments: ["endpoint", "operation", "lifecycle"])
func scopedResourceClosePreservesStopFailure(_ mode: String) async throws {
    let owner = lifecycleOwner()
    let calls = LifecycleCounter()
    let resources = try lifecycleResources(stop: {
        await calls.increment()
        if await calls.value > 1 { throw ActionExecutionError.invalidInvocation }
    })
    _ = try await resources.acquire(resources: [armResource], owner: owner, duration: .seconds(60), revoke: { _ in })
    await #expect(throws: NativeCleanupFailure.self) {
        switch mode {
        case "operation": try await resources.close(owners: [owner])
        case "lifecycle": try await resources.closeLifecycle(permanently: true)
        default: try await resources.close(endpoint: owner.endpoint, incarnation: owner.incarnation)
        }
    }
    let failure = await resources.cleanupFailure
    #expect(failure?.errors.first as? ActionExecutionError == .invalidInvocation)
    #expect(await resources.snapshot()[armResource] == .unlocked)
}

@Test func emptyRoundsAndExpiredSettlementHaveDistinctOutcomes() async throws {
    let fixture = RoundSettlementFixture()
    let scheduler = fixture.scheduler
    try await scheduler.enqueueFixture(invocation: fixture.request("A", id: "closed"))
    try await scheduler.finish(scope: .batch("A"), source: .endpoint(fixture.owner))
    await #expect(
        throws: ActionSchedulingError.resultDeliveryFailed(
            executionID: "closed", path: lifecyclePath.description, state: "closed")
    ) {
        try await scheduler.finishBatchDelivery("A", owner: fixture.owner)
    }
    for index in 0..<256 {
        let id = "empty-\(index)"
        try await scheduler.openBatch(id, owner: fixture.owner)
        try await scheduler.finish(scope: .batch(id), source: .endpoint(fixture.owner))
        try await scheduler.finishBatchDelivery(id, owner: fixture.owner)
    }
    try await scheduler.finish(scope: .batch("A"), source: .endpoint(fixture.owner))
    await scheduler.cancel(scope: .batch("A"), source: .endpoint(fixture.owner))
    await #expect(throws: ActionSchedulingError.invalidSchedule) {
        try await scheduler.finishBatchDelivery("A", owner: fixture.owner)
    }
    await scheduler.shutdown()
}

@Test func operationRoutesRejectLateReceiptsAfterRetirementAndReuseCapacity() async throws {
    let manager = AgentManager()
    let agent = try ReceiptAgent()
    try await manager.register(agent)
    try await manager.start(.assistant)
    let identity = try await manager.identity(.assistant)
    let delivery = AgentExecutionFeedbackDelivery(manager: manager)
    func route(_ session: String) async throws -> ExecutionOwner {
        try await manager.executionOwner(.assistant, incarnation: identity, sessionID: session)
    }
    func result(_ owner: ExecutionOwner) -> ActionResult {
        ActionResult(
            executionID: "same-execution", owner: owner, path: lifecyclePath, causality: .root(id: "same-input"),
            status: .succeeded, effect: .contractCompleted, completion: .completed, roundID: "same-round")
    }
    let first = try await route("first")
    let sibling = try await route("peer")
    #expect(first != sibling)
    #expect(try await route("first") == first)
    await #expect(throws: CommunicationError.scopeClosed) {
        try await manager.validate(first, sessionID: "peer")
    }
    for n in 2..<AgentManager.maximumExecutionRoutes { _ = try await route(String(n)) }
    await #expect(throws: CommunicationError.capacityExceeded) { try await route("overflow") }
    #expect(await manager.retireExecution(sessionID: "first") == [first])
    let reopened = try await route("first")
    #expect(reopened != first)
    #expect(await delivery.deliverActionResult(result(first)) == .closed)
    #expect(await delivery.deliverActionResult(result(sibling)) == .accepted)
    #expect(await agent.lastInput?.sessionID == "peer")
    #expect(await delivery.deliverActionResult(result(reopened)) == .accepted)
    #expect(await agent.lastInput?.sessionID == "first")
    try await manager.stop(.assistant)
    #expect(await delivery.deliverActionResult(result(reopened)) == .closed)
}

@Test func executionBatchCancellationAndSettlementAreIsolatedByOwner() async throws {
    let fixture = RoundSettlementFixture()
    let engine = try ActionExecutionCoordinator(executor: fixture.port, resources: [])
    engine.open()
    let id = "same-caller-token"
    let first = fixture.owner
    let restarted = ExecutionOwner(endpoint: first.endpoint, incarnation: "replacement")
    let otherSession = ExecutionOwner(endpoint: first.endpoint, incarnation: first.incarnation)
    let opening = ExecutionBoundary(batchID: id, scope: .start)
    let closing = ExecutionBoundary(batchID: id, scope: .end)
    _ = try await engine.scopeBoundary(opening, owner: first)
    await #expect(throws: ActionSchedulingError.invalidSchedule) {
        try await engine.finishBatchDelivery(id, owner: restarted)
    }
    for owner in [restarted, otherSession] {
        _ = try await engine.scopeBoundary(opening, owner: owner)
    }
    await engine.cancel(scope: .batch(id), source: .endpoint(first))
    await #expect(throws: ActionSchedulingError.invalidSchedule) {
        _ = try await engine.scopeBoundary(closing, owner: first)
    }
    for owner in [restarted, otherSession] {
        let settlement = try #require(try await engine.scopeBoundary(closing, owner: owner))
        try await settlement.wait()
    }
    try await engine.shutdown()
}

@Test func competingAdmissionsKeepOneExecutionIdentity() async throws {
    let fixture = RoundSettlementFixture()
    let scheduler = fixture.scheduler
    let requests = try ["A", "B"].map { try fixture.request($0, id: "shared") }
    let admitted = try await withThrowingTaskGroup(of: Bool.self) { group in
        for request in requests {
            group.addTask {
                do {
                    _ = try await scheduler.enqueueFixture(invocation: request)
                    return true
                } catch ActionExecutionError.invalidInvocation { return false }
            }
        }
        var count = 0
        for try await accepted in group where accepted { count += 1 }
        return count
    }
    #expect(admitted == 1)
    let records = await scheduler.executionSnapshot().records
    #expect(records.count == 1)
    let winner = try #require(records.first?.inputID)
    try await scheduler.finish(scope: .batch(winner), source: .endpoint(fixture.owner))
    try await scheduler.finishBatchDelivery(winner, owner: fixture.owner)
    await scheduler.shutdown()
}

@Test func scopedResourceCloseJoinsEveryStopBeforeReportingErrors() async throws {
    let owner = lifecycleOwner()
    let entered = LifecycleGate()
    let stopping = LifecycleGate()
    let resume = LifecycleGate()
    let resources = try ResourceCoordinator(definitions: [
        ResourceDefinition(id: armResource, allowedOwners: [owner.endpoint]) {
            throw ActionExecutionError.invalidInvocation
        },
        ResourceDefinition(id: secondResource, allowedOwners: [owner.endpoint]) {
            await stopping.release()
            await resume.wait()
            throw ResourceError.staleUse
        },
    ])
    let use = Task {
        try await resources.run(resources: [armResource, secondResource], owner: owner, lease: nil) {
            await entered.release()
            try await Task.sleep(for: .seconds(60))
        }
    }
    await entered.wait()
    let closing = Task { try await resources.close(owners: [owner]) }
    await stopping.wait()
    #expect(await resources.snapshot()[secondResource] == .locked(owner))
    await resume.release()
    do {
        try await closing.value
        Issue.record("Both stop failures must reach the operation owner")
    } catch let failure as NativeCleanupFailure {
        #expect(failure.errors.count == 2)
        #expect(failure.errors.contains { ($0 as? ResourceError) == .staleUse })
        #expect(failure.errors.contains { ($0 as? ActionExecutionError) == .invalidInvocation })
    }
    _ = await use.result
    #expect(await resources.snapshot().values.allSatisfy { $0 == .unlocked })
}

@Test func sealedRoundReplaysBothEndAndDeliveryFailures() async throws {
    let fixture = RoundSettlementFixture(failEnd: true)
    let engine = try ActionExecutionCoordinator(executor: fixture.port, resources: [])
    engine.open()
    let id = UUID().uuidString
    _ = try await engine.scopeBoundary(.init(batchID: id, scope: .start), owner: fixture.owner)
    _ = try await engine.enqueueFixture(invocation: fixture.request(id, id: "closed", phase: .start))
    _ = try await engine.enqueueFixture(invocation: fixture.request(id, phase: .end))
    for _ in 0..<2 {
        let seal = try await engine.scopeBoundary(.init(batchID: id, scope: .end), owner: fixture.owner)
        let settlement = try #require(seal)
        do {
            try await settlement.wait()
            Issue.record("A failed end and a closed result receiver must fail the seal")
        } catch let failure as NativeCleanupFailure {
            #expect(failure.errors.count == 2)
            #expect(failure.errors.contains { ($0 as? ActionReportedError)?.actionReport.cleanupConfirmed == false })
            #expect(
                failure.errors.contains {
                    ($0 as? ActionSchedulingError)
                        == .resultDeliveryFailed(
                            executionID: "closed", path: lifecyclePath.description, state: "closed")
                })
        }
    }
    try await engine.shutdown()
}
