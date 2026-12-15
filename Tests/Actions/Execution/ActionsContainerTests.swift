import AgentCore
import AppStorage
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Testing

@testable import Actions

private actor ContainerCounter {
    private(set) var values: [Int] = []
    func record(_ value: Int) { values.append(value) }
}
private actor ContainerGate {
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async { if !opened { await withCheckedContinuation { waiter = $0 } } }
    func release() {
        opened = true
        waiter?.resume()
        waiter = nil
    }
}
@Node(path: "Fixture.Container", doc: "Fixture")
private final class ContainerFunctions: Sendable {
    private let effect: @Sendable (Int) async -> Void
    init(effect: @escaping @Sendable (Int) async -> Void) { self.effect = effect }

    @Action(
        name: "perform",
        doc: .init(
            name: "Fixture",
            strings: [
                "en": [
                    "Container.perform.title": "Perform", "Container.perform.doc": "Perform",
                    "Container.perform.parameters.value.doc": "A value from zero through nine",
                ]
            ]),
        parameters: [
            .init("value", type: .integer)
        ])
    func perform(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        let value = try arguments.requiredInt("value", range: 0...9)
        await effect(value)
    }
}
private struct ContainerModule: CapabilityModule { let definitions: [ActionFunction] }
private let containerPath = ActionIdentifier(domain: "Fixture", module: "Container", function: "perform")
private enum ContainerTestError: Error { case first, second }

private final class ContainerLifetimeProbe: Sendable {}

@Test(.actionCatalog, arguments: [false, true]) @MainActor
func actionsStopReleasesCapturedServicesEvenAfterCleanupFailure(fails: Bool) async throws {
    let host = ActionsContainer()
    weak var retained: ContainerLifetimeProbe?
    do {
        let probe = ContainerLifetimeProbe()
        retained = probe
        try host.configure(
            BehaviorAssembly(capabilityModules: []),
            cleanup: [
                {
                    _ = probe
                    if fails { throw ContainerTestError.first }
                }
            ],
            workers: [{ _ = probe }],
            invalidateNative: { _ = probe },
            nativeForeground: { _ in _ = probe })
        try host.start()
    }
    #expect(retained != nil)
    for _ in 0..<2 {
        if fails {
            await #expect(throws: ActionsFailure.self) { try await host.stop() }
            #expect(host.state == .failed)
        } else {
            try await host.stop()
            #expect(host.state == .stopped)
        }
        #expect(retained == nil)
    }
}

private final class ChannelPolicyProbe: AgentDependencies, SpeakingPolicyAccess {
    var speaking: (any SpeakingPolicyAccess & AnyObject)? { self }
    let speakingPolicyChanges: ActionStateChanges?
    @MainActor init() { speakingPolicyChanges = ActionStateChanges() }
    func speakingPolicy() async throws -> SpeakingPolicySnapshot { .init(enabled: true, wakeCondition: nil) }
    func setSpeaking(enabled: Bool, wakeCondition: String?, input: any FunctionInput) async throws {
        await speakingPolicyChanges?.publish()
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func actionsChannelCancellationPreservesPrivateSubscriptionsUntilClose() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [SpeechActionApp()]))
    try host.configureExecution(resources: [])
    try host.start()
    let shell = try host.shell
    let owner = ExecutionOwner(endpoint: "fixture", incarnation: "one", sessionID: "test")
    let policy = ChannelPolicyProbe()
    let channel = try await shell.register(owner: owner, dependencies: .init(agent: policy))
    let observation = try channel.observeState(paths: [Speech.States.speaking.path])
    var events = try channel.listen(Speech.Events.speakingChanged).makeAsyncIterator()
    _ = try await channel.start(roundID: "cancel")
    try await channel.cancel()
    #expect(!observation.isCancelled)
    let reused = try await shell.register(owner: owner, dependencies: .init(agent: policy))
    #expect(reused === channel)
    let round = try await reused.start(roundID: "next")
    try await round.push(Speech.setSpeaking(enabled: true)).wait()
    #expect(try await round.end().results().status == .succeeded)
    #expect(observation.revision == 1)
    #expect(try await events.next()?.enabled == true)
    try await channel.close()
    #expect(observation.isCancelled)
    #expect(try await events.next() == nil)
    try await host.stop()
}
private func containerInput(_ parameters: [String: String] = [:], path: ActionIdentifier = containerPath)
    -> FunctionInvocation
{
    .init(
        call: .init(actionPath: path, parameters: parameters),
        context: .init(source: "opaque-endpoint", sessionID: "session", inputID: UUID().uuidString),
        executionID: UUID().uuidString, results: ActionReportStore())
}
@MainActor private func containerRoot(
    _ functions: [ActionFunction], cleanup: [@MainActor @Sendable () async throws -> Void] = []
) throws -> ActionsContainer {
    let root = ActionsContainer()
    let bindings = try FixtureCatalog(
        definitions: functions.map {
            ActionBinding(function: $0, protocols: [.action, .tool], executionPolicy: .direct)
        })
    try root.configure(
        BehaviorAssembly(
            actionModules: [bindings.actions], toolModules: [bindings.tools],
            functions: FunctionRegistry(definitions: functions)), cleanup: cleanup)
    try root.start()
    return root
}

@Test(.actionCatalog) @MainActor func actionsRootIsInertAndRequiresConfiguration() async throws {
    let root = ActionsContainer()
    #expect(root.state == .cold)
    #expect(throws: ActionsContainerError.unavailable) { try root.start() }
    await #expect(throws: ActionsContainerError.unavailable) {
        try await root.execution.prepare(containerInput(), .action)
    }
    try await root.stop()
    #expect(root.state == .stopped)
    #expect(throws: ActionsContainerError.unavailable) { try root.start() }
}

@Test(.actionCatalog) @MainActor func actionsPreparationIsInertAndInstanceMethodValidatesBeforeEffects() async throws {
    let counter = ContainerCounter()
    let node = ContainerFunctions(effect: { await counter.record($0) })
    let function = try #require(node.nodeFunctions.first)
    let root = try containerRoot([function])
    for arguments in [[:], ["value": "10"]] {
        let invalid = try await root.execution.prepare(containerInput(arguments), .action)
        await #expect(throws: ActionArguments.ValidationError.self) {
            try await root.execution.execute(invalid)
        }
    }
    #expect(await counter.values.isEmpty)
    let ticket = try await root.execution.prepare(containerInput(["value": "7", "unused": "ignored"]), .action)
    #expect(await counter.values.isEmpty)
    #expect(try await root.execution.execute(ticket) == .completed)
    #expect(await counter.values == [7])
    await #expect(throws: ActionsContainerError.invalidPreparation) { try await root.execution.execute(ticket) }
    try await root.stop()
}

@Test(.actionCatalog) @MainActor func actionsPreparationIsBoundToItsContainerAndCatalogRevision() async throws {
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.", handler: { _ in })
    let first = try containerRoot([function])
    let second = try containerRoot([function])
    let ticket = try await first.execution.prepare(containerInput(), .action)
    await #expect(throws: ActionsContainerError.invalidPreparation) { try await second.execution.execute(ticket) }
    #expect(try await first.execution.execute(ticket) == .completed)
    let stale = try await second.execution.prepare(containerInput(), .action)
    second.invalidate()
    try await second.setForeground(true)
    await #expect(throws: ActionsContainerError.invalidPreparation) { try await second.execution.execute(stale) }
    try await first.stop()
    try await second.stop()
}

@Test(.actionCatalog) @MainActor func actionsCatalogExposesCanonicalDescriptionsAndBothProtocols() async throws {
    let function = ContainerFunctions.performDefinition(handler: { _ in })
    let root = try containerRoot([function])
    let catalog = try await root.execution.catalog()
    #expect(catalog.entries.allSatisfy { $0.path == containerPath && $0.declaration == function.declaration })
    #expect(catalog.entries.contains { $0.protocols.contains(.action) })
    #expect(catalog.entries.contains { $0.protocols.contains(.tool) })
    let action = try await root.execution.prepare(containerInput(["value": "1"]), .action)
    let tool = try await root.execution.prepare(containerInput(["value": "1"]), .tool)
    #expect(try await root.execution.execute(action) == .completed)
    #expect(try await root.execution.execute(tool) == .completed)
    try await root.stop()
}

@Test(.actionCatalog) @MainActor func actionsRejectUnknownFunctionsAndInvalidBudgetsBeforeEffects() async throws {
    let counter = ContainerCounter()
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.",
        dynamicTimeout: { _ in try ActionExecutionBudget(expected: .seconds(2), timeout: .seconds(1)) },
        handler: { _ in await counter.record(1) })
    let root = try containerRoot([function])
    await #expect(throws: Error.self) { try await root.execution.prepare(containerInput(), .action) }
    await #expect(throws: ActionExecutionError.self) {
        try await root.execution.prepare(
            containerInput(path: .init(domain: "Unknown", module: "Unknown", function: "unknown")), .action)
    }
    #expect(await counter.values.isEmpty)
    try await root.stop()
}

@Test(.actionCatalog, arguments: [false, true]) @MainActor func actionsValidateCompletionKindWithoutAnOutputByteCeiling(
    oversized: Bool
) async throws {
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: oversized ? .finite : .state,
        completion: "Joined.", completing: { _ in .value(String(repeating: "x", count: oversized ? 65_537 : 1)) })
    let root = try containerRoot([function])
    let ticket = try await root.execution.prepare(containerInput(), .action)
    if oversized {
        #expect(try await root.execution.execute(ticket) == .value(String(repeating: "x", count: 65_537)))
    } else {
        await #expect(throws: ActionExecutionError.invalidCompletion) { try await root.execution.execute(ticket) }
    }
    try await root.stop()
}

@Test(.actionCatalog) @MainActor func actionsDoNotExecuteResourceEffectsWithoutALivePermit() async throws {
    let counter = ContainerCounter()
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.",
        resources: [.init(rawValue: "fixture.writer")], handler: { _ in await counter.record(1) })
    let root = try containerRoot([function])
    let ticket = try await root.execution.prepare(containerInput(), .action)
    await #expect(throws: ActionsContainerError.missingBinding) { try await root.execution.execute(ticket) }
    #expect(await counter.values.isEmpty)
    try await root.stop()
}

@Test(.actionCatalog) @MainActor func actionsPreparationCapacityRejectsOverflowAndDiscardReleasesIt() async throws {
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.", handler: { _ in })
    let root = try containerRoot([function])
    var tickets: [PreparedAction] = []
    for _ in 0..<ActionsContainerLimits.maximumPreparedInvocations {
        tickets.append(try await root.execution.prepare(containerInput(), .action))
    }
    await #expect(throws: ActionsContainerError.capacityExceeded) {
        try await root.execution.prepare(containerInput(), .action)
    }
    await root.execution.discard(tickets[0])
    _ = try await root.execution.prepare(containerInput(), .action)
    try await root.stop()
    await #expect(throws: ActionsContainerError.unavailable) { try await root.execution.execute(tickets[1]) }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor func actionsStopJoinsActualHandlerCleanup() async throws {
    let started = ContainerGate()
    let cleaning = ContainerGate()
    let release = ContainerGate()
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.",
        handler: { _ in
            await started.release()
            do { try await Task.sleep(for: .seconds(30)) } catch {
                await cleaning.release()
                await release.wait()
                throw error
            }
        })
    let root = try containerRoot([function])
    let ticket = try await root.execution.prepare(containerInput(), .action)
    let executing = Task { try await root.execution.execute(ticket) }
    await started.wait()
    let stopping = Task { try await root.stop() }
    await cleaning.wait()
    #expect(root.state == .stopping)
    await release.release()
    try await stopping.value
    _ = await executing.result
    #expect(root.state == .stopped)
}

@Test(.actionCatalog) @MainActor func actionsRetainPrimaryAndAdditionalCleanupFailures() async throws {
    let root = try containerRoot(
        [], cleanup: [{ throw ContainerTestError.first }, { throw ContainerTestError.second }])
    do {
        try await root.stop()
        Issue.record("Expected cleanup failure")
    } catch let failure as ActionsFailure {
        #expect(failure.code == .cleanupFailed)
        #expect(failure.cleanupErrors.count == 1)
        #expect(!failure.isCancellation)
    }
    await #expect(throws: ActionsFailure.self) { try await root.stop() }
    #expect(root.state == .failed)
}

@Test(.actionCatalog) @MainActor func actionsUseTheCanonicalStoreForBothCallProtocols() async throws {
    let counter = ContainerCounter()
    let canonical = ActionFunction(
        path: containerPath, displayName: "Canonical", kind: .finite,
        completion: "Joined.",
        completing: { _ in
            await counter.record(1)
            return .value("canonical")
        })
    let alternate = ActionFunction(
        path: containerPath, displayName: "Alternate", kind: .finite,
        completion: "Joined.",
        completing: { _ in
            await counter.record(2)
            return .value("alternate")
        })
    struct Calls: FixtureRoutes { let definitions: [ActionBinding] }
    struct Tools: FixtureRoutes { let definitions: [ActionBinding] }
    let assembly = try BehaviorAssembly(
        actionModules: [Calls(definitions: [.init(function: alternate)])],
        toolModules: [Tools(definitions: [.init(function: alternate, protocols: [.tool], executionPolicy: .direct)])],
        functions: FunctionRegistry(definitions: [canonical]))
    let root = ActionsContainer()
    try root.configure(assembly)
    try root.start()
    for syntax in [ActionExecutionDescriptor.CallProtocol.action, .tool] {
        let ticket = try await root.execution.prepare(containerInput(), syntax)
        #expect(ticket.descriptor.displayName == "Canonical")
        #expect(try await root.execution.execute(ticket) == .value("canonical"))
    }
    #expect(await counter.values == [1, 1])
    try await root.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor func actionsCancellationRetainsIndependentCleanupFailure()
    async throws
{
    let started = ContainerGate()
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.",
        completing: { _ in
            await started.release()
            do {
                try await Task.sleep(for: .seconds(30))
                return .completed
            } catch {
                return .report(
                    try ActionReport(entries: [
                        .init(path: "committed", status: .succeeded),
                        .init(path: "cleanup", status: .failed, code: .handlerFailed),
                    ]))
            }
        })
    let root = try containerRoot([function])
    let ticket = try await root.execution.prepare(containerInput(), .tool)
    let execution = Task { try await root.execution.execute(ticket) }
    await started.wait()
    execution.cancel()
    guard case .report(let report) = try await execution.value else {
        Issue.record("Cancellation discarded independent cleanup evidence")
        try await root.stop()
        return
    }
    #expect(report.status == .partialFailure && report.entries.count == 2)
    try await root.stop()
}

@Test @MainActor func nativeSuspensionCompletesBeforeActionsResume() async throws {
    let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    var events: [String] = []
    let root = ActionsContainer()
    try root.configure(
        BehaviorAssembly(capabilityModules: []),
        nativeForeground: { active in
            if active {
                events.append("resume")
            } else {
                events.append("suspend")
                entered.continuation.yield(())
                for await _ in release.stream { break }
                events.append("joined")
            }
        })
    try root.start()
    root.invalidate()
    for await _ in entered.stream { break }
    let resume = Task { try await root.setForeground(true) }
    #expect(root.state == .suspended)
    #expect(events == ["suspend"])
    release.continuation.yield(())
    try await resume.value
    #expect(events == ["suspend", "joined", "resume"])
    #expect(root.state == .running)
    try await root.stop()
}

private enum NativePauseFailure: Error { case failed }
@Test @MainActor func failedNativeSuspensionPreventsActionsResume() async throws {
    var resumed = false
    let root = ActionsContainer()
    try root.configure(
        BehaviorAssembly(capabilityModules: []),
        nativeForeground: { active in
            if active { resumed = true } else { throw NativePauseFailure.failed }
        })
    try root.start()
    root.invalidate()
    await #expect(throws: NativePauseFailure.self) { try await root.setForeground(true) }
    #expect(!resumed)
    #expect(root.state == .suspended)
    await #expect(throws: ActionsFailure.self) { try await root.stop() }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func sceneBackgroundPreservesRunningActionsAndPreparedTickets() async throws {
    let entered = ContainerGate()
    let release = ContainerGate()
    var sceneEvents: [Bool] = []
    var invalidations = 0
    let function = ActionFunction(
        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.",
        handler: { _ in
            await entered.release()
            await release.wait()
            try Task.checkCancellation()
        })
    let root = ActionsContainer()
    try root.configure(
        BehaviorAssembly(capabilityModules: [ContainerModule(definitions: [function])]),
        invalidateNative: { invalidations += 1 },
        nativeForeground: { sceneEvents.append($0) })
    try root.start()
    let first = try await root.execution.prepare(containerInput(), .action)
    let prepared = try await root.execution.prepare(containerInput(), .action)
    let execution = Task { try await root.execution.execute(first) }
    await entered.wait()
    try await root.setSceneActive(false)
    #expect(root.state == .running && invalidations == 1)
    await release.release()
    #expect(try await execution.value == .completed)
    #expect(try await root.execution.execute(prepared) == .completed)
    let background = try await root.execution.prepare(containerInput(), .action)
    #expect(try await root.execution.execute(background) == .completed)
    try await root.setSceneActive(true)
    #expect(sceneEvents == [false, true])
    root.invalidate()
    await #expect(throws: ActionsContainerError.unavailable) {
        try await root.execution.prepare(containerInput(), .action)
    }
    try await root.stop()
}

private enum EngineTestError: Error { case cleanup }
private let engineResource = ResourceID(rawValue: "fixture.writer")

@MainActor private struct EngineHarness {
    let root: ActionsContainer
    let engine: ActionExecutionCoordinator
    init(
        resources: [ResourceDefinition] = [],
        failNativeSuspension: Bool = false,
        handler: @escaping ActionHandler = { _ in }
    ) throws {
        let root = ActionsContainer()
        try root.configure(
            BehaviorAssembly(capabilityModules: [
                ContainerModule(definitions: [
                    .init(
                        path: containerPath, displayName: "Fixture", kind: .finite, completion: "Joined.",
                        handler: handler)
                ])
            ]),
            nativeForeground: { active in
                if !active && failNativeSuspension { throw NativePauseFailure.failed }
            })
        self.engine = try root.configureExecution(resources: resources)
        try root.start()
        self.root = root
    }
}
private func engineJob(id: String = UUID().uuidString, parameters: [String: String] = [:]) throws -> ScheduledAction {
    let context = ActionExecutionContext(source: "producer", sessionID: "session", inputID: id)
    return try ScheduledAction(
        envelope: .init(
            schedulingScope: .input(id), context: context),
        call: .init(actionPath: containerPath, parameters: parameters),
        owner: .init(endpoint: "producer", incarnation: "generation", sessionID: "session"))
}

@Test(.actionCatalog) @MainActor func retainedRoundReplaysAfterReleasingItsInstallation() async throws {
    let harness = try EngineHarness { input in
        let invocation = try #require(input as? FunctionInvocation)
        #expect(invocation.roundID == "business-round")
        #expect(invocation.context.inputID == "incoming")
    }
    let shell = try harness.root.shell
    weak let directory: ActionCapabilityDirectory? = try harness.root.installedTree().directory
    let job = try engineJob(id: "incoming")
    let owner = try #require(job.owner)
    let channel = try await shell.register(owner: owner)
    let round = try await channel.start(
        roundID: "business-round", context: job.envelope.context, batchID: UUID().uuidString)
    let request = try ScheduledAction(
        envelope: .init(schedulingScope: .batch(round.batchID), context: job.envelope.context),
        call: job.call, owner: owner)
    try await round.push(request)
    let settled = try await round.end()
    let first = try await settled.results()
    #expect(first.status == .succeeded)
    #expect(first.executions.map(\.executionID) == [request.executionID])
    #expect(directory != nil)
    try await harness.root.stop()
    #expect(directory == nil)
    #expect(try await settled.results().executions.map(\.executionID) == [request.executionID])
    await #expect(throws: NodeError.self) { try await channel.start(roundID: "after-stop") }
    await #expect(throws: NodeError.self) { try await shell.register(owner: owner) }
}

@Test(.actionCatalog) @MainActor func directDispatcherChecksOwnerBeforePreparing() async throws {
    let harness = try EngineHarness { _ in Issue.record("Mismatched owner reached its handler") }
    let job = try engineJob()
    let owner = try #require(job.owner)
    let foreign = ExecutionOwner(endpoint: owner.endpoint, incarnation: "other", sessionID: owner.sessionID)
    let wrongSession = ExecutionOwner(endpoint: owner.endpoint, incarnation: owner.incarnation, sessionID: "other")
    for candidate in [foreign, wrongSession] {
        await #expect(throws: ActionExecutionError.invalidInvocation) {
            try await harness.engine.direct.execute(job.execution, owner: candidate)
        }
    }
    let unbound = FunctionInvocation(call: job.call, context: job.envelope.context, executionID: job.executionID)
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await harness.engine.direct.execute(unbound, owner: wrongSession)
    }
    try await harness.root.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func scheduledNodeOrdersActionsWhileDirectToolsRunConcurrently() async throws {
    let firstActionStarted = ContainerGate()
    let firstToolStarted = ContainerGate()
    let releaseAction = ContainerGate()
    let releaseTool = ContainerGate()
    let calls = ContainerCounter()
    let harness = try EngineHarness { invocation in
        let value = try ActionArguments(invocation.call.parameters).requiredInt("value", range: 1...4)
        if value == 4 {
            #expect(ActionTagRuntime.current.boundary == nil && ActionTagRuntime.current.ancestors.isEmpty)
        }
        await calls.record(value)
        if value == 1 {
            await firstActionStarted.release()
            await releaseAction.wait()
        } else if value == 3 {
            await firstToolStarted.release()
            await releaseTool.wait()
        }
    }
    let watchdog = Task {
        try? await Task.sleep(for: .seconds(5))
        await releaseAction.release()
        await releaseTool.release()
        await firstActionStarted.release()
        await firstToolStarted.release()
    }
    defer { watchdog.cancel() }
    let input = "shared-input"
    let first = try engineJob(id: input, parameters: ["value": "1"])
    let owner = try #require(first.owner)
    _ = try await harness.engine.enqueueFixture(invocation: first)
    await firstActionStarted.wait()
    _ = try await harness.engine.enqueueFixture(invocation: engineJob(id: input, parameters: ["value": "2"]))

    func tool(_ value: String) -> FunctionInvocation {
        FunctionInvocation(
            tool: .init(id: UUID().uuidString, fixturePath: containerPath.description, arguments: ["value": value]),
            context: first.envelope.context)
    }
    let pending = Task { try await harness.engine.execute(tool("3"), owner: owner) }
    await firstToolStarted.wait()
    let fourth = try await ActionTagRuntime.$current.withValue(.init(boundary: .end, ancestors: ["outer"])) {
        try await harness.engine.execute(tool("4"), owner: owner)
    }
    #expect(fourth == .completed)
    #expect(await calls.values == [1, 3, 4])
    await releaseAction.release()
    await releaseTool.release()
    #expect(try await pending.value == .completed)
    try await harness.engine.finish(scope: .input(input), source: .endpoint(owner))
    #expect(await calls.values == [1, 3, 4, 2])
    try await harness.root.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func actionsPauseJoinsResourceCleanupBeforeResume() async throws {
    let started = ContainerGate()
    let stopping = ContainerGate()
    let release = ContainerGate()
    let harness = try EngineHarness(resources: [
        ResourceDefinition(id: engineResource, allowedOwners: Set<String>()) {
            await stopping.release()
            await release.wait()
        }
    ])
    let worker = Task {
        try await harness.engine.resources.run(resources: [engineResource], owner: nil, lease: nil) {
            await started.release()
            try await Task.sleep(for: .seconds(30))
        }
    }
    await started.wait()
    harness.root.invalidate()
    await stopping.wait()
    let resume = Task { try await harness.root.setForeground(true) }
    #expect(harness.root.state == .suspended)
    await release.release()
    try await resume.value
    _ = await worker.result
    #expect(harness.root.state == .running)
    #expect(await harness.engine.resources.snapshot()[engineResource] == .unlocked)
    try await harness.root.stop()
}

@Test(.actionCatalog, arguments: [false, true]) @MainActor
func actionsRetainResourceCleanupFailureAcrossRepeatedStop(nativeFails: Bool) async throws {
    let started = ContainerGate()
    let harness = try EngineHarness(
        resources: [
            ResourceDefinition(id: engineResource, allowedOwners: Set<String>()) { throw EngineTestError.cleanup }
        ],
        failNativeSuspension: nativeFails)
    let worker = Task {
        try await harness.engine.resources.run(resources: [engineResource], owner: nil, lease: nil) {
            await started.release()
            try await Task.sleep(for: .seconds(30))
        }
    }
    await started.wait()
    harness.root.invalidate()
    if nativeFails {
        do {
            try await harness.root.setForeground(true)
            Issue.record("Expected both suspension failures")
        } catch let failure as ActionsFailure {
            #expect(failure.code == .cleanupFailed)
            #expect(failure.operation == "suspend")
            #expect(failure.underlying is NativeCleanupFailure)
            #expect(failure.cleanupErrors.count == 1)
            #expect(failure.cleanupErrors.first is NativePauseFailure)
        }
    } else {
        await #expect(throws: NativeCleanupFailure.self) { try await harness.root.setForeground(true) }
    }
    #expect(harness.root.state == .suspended)
    await #expect(throws: ActionsContainerError.unavailable) {
        try await harness.root.execution.prepare(containerInput(), .action)
    }
    await #expect(throws: ActionsFailure.self) { try await harness.root.stop() }
    await #expect(throws: ActionsFailure.self) { try await harness.root.stop() }
    _ = await worker.result
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func actionsPauseJoinsAcceptedActionCleanup() async throws {
    let started = ContainerGate()
    let cleaning = ContainerGate()
    let release = ContainerGate()
    let harness = try EngineHarness { _ in
        await started.release()
        do { try await Task.sleep(for: .seconds(30)) } catch {
            await cleaning.release()
            await release.wait()
            throw error
        }
    }
    _ = try await harness.engine.enqueueFixture(invocation: engineJob())
    await started.wait()
    harness.root.invalidate()
    await cleaning.wait()
    let resume = Task { try await harness.root.setForeground(true) }
    #expect(harness.root.state == .suspended)
    await release.release()
    try await resume.value
    try await harness.root.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func actionsEngineShutdownJoinsInProgressPreparation() async throws {
    let harness = try EngineHarness()
    let live = harness.root.execution
    let started = ContainerGate()
    let release = ContainerGate()
    let prepared = ActionsExecutionPort(
        catalog: live.catalog,
        prepare: { input, syntax in
            await started.release()
            await release.wait()
            return try await live.prepare(input, syntax)
        }, execute: live.execute, discard: live.discard)
    let engine = try ActionExecutionCoordinator(executor: prepared, resources: [])
    engine.open()
    let admission = Task { try await engine.enqueueFixture(invocation: engineJob()) }
    await started.wait()
    let stopping = Task { try await engine.shutdown() }
    await release.release()
    try await stopping.value
    await #expect(throws: (any Error).self) { try await admission.value }
    try await harness.root.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func actionsEngineReservesChannelCapacityBeforePreparation() async throws {
    let harness = try EngineHarness()
    let live = harness.root.execution
    let started = ContainerGate()
    let release = ContainerGate()
    let calls = ContainerCounter()
    let port = ActionsExecutionPort(
        catalog: live.catalog,
        prepare: { input, syntax in
            await calls.record(1)
            await started.release()
            await release.wait()
            return try await live.prepare(input, syntax)
        }, execute: live.execute, discard: live.discard)
    let scheduler = ChannelScheduler(
        fixedHostSources: ["assistant", "writer", "fixture"], executor: port, capacityPerChannel: 1)
    let first = Task { try await scheduler.enqueueFixture(invocation: engineJob()) }
    await started.wait()
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("Fixture.Container")) {
        try await scheduler.enqueueFixture(invocation: engineJob())
    }
    #expect(await calls.values.count == 1)
    first.cancel()
    await release.release()
    _ = await first.result
    await scheduler.shutdown()
    try await harness.root.stop()
}

/// Execution never consults a caller's prompt selection; the directory projects only what callers request.
@Test(.actionCatalog) @MainActor func installedFunctionsRunIndependentlyOfPromptSelection() async throws {
    let path = ActionIdentifier(domain: "Expression", module: "", function: "setExpression")
    let root = ActionsContainer()
    try root.configure(
        BehaviorAssembly(capabilityModules: [
            ContainerModule(definitions: [
                .init(
                    path: path, declaration: .init(path: path, doc: "Fixture"), displayName: "Fixture", kind: .finite,
                    completion: "Joined.", handler: { _ in })
            ])
        ]))
    let engine = try root.configureExecution(resources: [], fixedHostSources: ["caller"])
    try root.start()
    let directory = try root.installedTree().directory
    #expect(try !directory.project(.init()).declarations.contains { $0.path == path })
    let scheduled = try ScheduledAction(
        envelope: .init(
            schedulingScope: .group("input"), context: .init(source: "caller", sessionID: "s", inputID: "input")),
        call: .init(actionPath: path, parameters: ["value": "1"]))
    _ = try await engine.enqueueFixture(invocation: scheduled)
    let owner = ExecutionOwner(endpoint: "caller", incarnation: "fixture", sessionID: "tool")
    let tool = FunctionInvocation(
        call: .init(actionPath: path, parameters: ["value": "1"]),
        context: .init(source: "caller", sessionID: "tool", inputID: "native"), executionID: UUID().uuidString,
        results: ActionReportStore(), executionOwner: owner)
    _ = try await engine.execute(tool, owner: owner)
    #expect(try directory.project(.init(["Expression"])).declarations.contains { $0.path == path })
    #expect(try !directory.project(.init()).declarations.contains { $0.path == path })
    try await root.stop()
}

@Test @MainActor func appLifetimeJoinsWorkerAndClosesBeforeHostDependencies() async throws {
    struct Owner: ActionAppLifetimeProviding {
        let definitions: [ActionFunction] = []
        let appLifetime: ActionAppLifetime?
    }
    let events = ContainerCounter()
    let owner = Owner(
        appLifetime: .init(
            worker: {
                await events.record(1)
                do { try await Task.sleep(for: .seconds(30)) } catch {}
                await events.record(2)
            },
            shutdown: { await events.record(3) }))
    let root = ActionsContainer()
    try root.configure(BehaviorAssembly(capabilityModules: [owner]), cleanup: [{ await events.record(4) }])
    #expect(await events.values.isEmpty)
    try root.start()
    let deadline = ContinuousClock.now + .seconds(3)
    while await events.values.isEmpty {
        guard ContinuousClock.now < deadline else { throw ContainerTestError.first }
        await Task.yield()
    }
    try await root.stop()
    try await root.stop()
    let values = await events.values
    #expect(values.sorted() == [1, 2, 3, 4])
    #expect(values.filter { $0 >= 3 } == [3, 4])
}
