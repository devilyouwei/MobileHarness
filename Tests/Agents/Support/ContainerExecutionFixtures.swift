import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import StorageTasks
import Testing

@testable import Actions
@testable import Agents
@testable import ExecutionRuntime
@testable import FunctionContracts
@testable import Gateway

extension ActionCall {
    static let waitPath = ActionIdentifier(domain: "", module: "", function: "wait")
    var isWait: Bool { actionPath == Self.waitPath }
}

extension ActionRegistration {
    static let fixtureWait = Self(
        alias: "wait", path: ActionCall.waitPath, optionalParameters: ["time"], tagForm: .both)
}

private struct FixtureActionModule: FixtureRoutes { let definitions: [ActionBinding] }
private struct FixtureToolModule: FixtureRoutes { let definitions: [ActionBinding] }

func fixtureDescriptor(_ binding: ActionBinding) -> ActionExecutionDescriptor {
    .init(
        path: binding.path, declaration: binding.function.declaration, displayName: binding.displayName,
        kind: binding.kind, protocols: binding.protocols, executionPolicy: binding.executionPolicy,
        directResultPolicy: binding.directResultPolicy)
}

/// Legacy scenario fixtures use the actual module container; production has no registry-based Gateway API.
func fixtureExecutionPort(actions: [ActionBinding], tools: [ActionBinding] = []) -> ActionsExecutionPort {
    let actions =
        actions
        + SystemActionApp.functions.filter { function in
            !actions.contains { $0.path == function.path }
        }.map { ActionBinding(function: $0) }
    let instance = Task { @MainActor () throws -> ActionsContainer in
        var definitions: [ActionIdentifier: ActionFunction] = [:]
        for binding in actions + tools where definitions[binding.path] == nil {
            definitions[binding.path] = binding.function
        }
        let assembly = try BehaviorAssembly(
            actionModules: [FixtureActionModule(definitions: actions)],
            toolModules: [FixtureToolModule(definitions: tools)],
            functions: FunctionRegistry(definitions: Array(definitions.values)),
            appStates: AgentTaskActionApp().appStates + SpeechActionApp().appStates)
        let root = ActionsContainer()
        try root.configure(assembly)
        try root.configureExecution(resources: [])
        try root.start()
        return root
    }
    return ActionsExecutionPort(
        catalog: {
            let root = try await instance.value
            return try await root.catalog()
        },
        prepare: { input, callProtocol in
            let root = try await instance.value
            let port = await root.execution
            // These role fixtures author a synthetic prompt separately from their recording handlers.
            // Cross that test-only boundary by wire address. Real installed references are covered by
            // the container integration tests, including rejection across generations.
            var local = input
            if input.call.member != nil {
                let wire = FunctionRequest(
                    actionPath: input.call.actionPath, scalarArguments: input.call.scalarArguments)
                local = FunctionInvocation(
                    call: wire, context: input.context, executionID: input.executionID,
                    results: input.results, attachment: input.attachment, executionOwner: input.executionOwner,
                    roundID: input.roundID)
                local.channelLease = input.channelLease
                local.directBindings = input.directBindings
                local.directCredential = input.directCredential
            }
            return try await port.prepare(local, callProtocol)
        },
        execute: { ticket in
            let root = try await instance.value
            let port = await root.execution
            return try await port.execute(ticket)
        },
        discard: { ticket in
            guard let root = try? await instance.value else { return }
            let port = await root.execution
            await port.discard(ticket)
        })
}

extension ChannelScheduler {
    init(
        registry: ScheduledFixture, fixedHostSources: Set<String> = ["assistant", "writer", "fixture"],
        capacityPerChannel: Int? = nil, maximumTrackedScopes: Int = 64,
        maximumChannels: Int = 16, diagnosticCapacity: Int = 256, resources: ResourceCoordinator? = nil,
        resultCapacity: Int = 1024, resultDeliveryTimeout: Duration = .seconds(60), admission: ActionsAdmission? = nil,
        deliverResult: @escaping @Sendable (ActionResult) async -> ActionResultDelivery = { _ in .closed },
        onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)? = nil,
        deliverStart: @escaping @Sendable (ExecutionStart) async -> ActionResultDelivery = { _ in .accepted }
    ) {
        self.init(
            fixedHostSources: fixedHostSources,
            executor: fixtureExecutionPort(actions: registry.bindings), capacityPerChannel: capacityPerChannel,
            maximumTrackedScopes: maximumTrackedScopes, maximumChannels: maximumChannels,
            diagnosticCapacity: diagnosticCapacity, resources: resources, resultCapacity: resultCapacity,
            resultDeliveryTimeout: resultDeliveryTimeout,
            admission: admission, deliverResult: { await deliverResult($0.agentValue) },
            onExecutionSnapshot: onExecutionSnapshot, deliverStart: deliverStart)
    }
}

extension AgentPeerTransport {
    init(
        manager: AgentManager, policy: CommunicationPolicy? = nil,
        signalAggregation: @escaping @Sendable (AgentInput) -> Bool = {
            [.audio, .image].contains($0.payload.kind)
        },
        signalSummary: @escaping @Sendable (AgentInput) -> String = { _ in "" },
        publicationFailure: @escaping @Sendable (AgentInput, AgentID?, String) async -> Void = { _, _, _ in },
        admission: GatewayAdmission? = nil
    ) {
        self.init(
            manager: manager, policy: policy, signals: SignalTransport(admission: admission),
            signalAggregation: signalAggregation, signalSummary: signalSummary,
            publicationFailure: publicationFailure, admission: admission)
    }
}

/// Scenario engine over a test-owned scheduler, mirroring the production `ActionExecutionCoordinator` forwarding.
struct FixtureRoundHooks: Sendable {
    var beforeAdmission: @Sendable () async throws -> Void = {}
    var afterLeaseAcquisition: @Sendable () async throws -> Void = {}
    var boundary: @Sendable (ExecutionBoundary) async throws -> Void = { _ in }
}

private struct FixtureExecutionEngine: ActionExecutionEngine {
    let hooks: FixtureRoundHooks
    func acquireRootChannel(for owner: ExecutionOwner) throws -> UUID { try scheduler.acquireRootChannel(for: owner) }
    let scheduler: ChannelScheduler
    let direct: DirectExecutionDispatcher
    let resources: ResourceCoordinator
    func scopeBoundary(_ boundary: ExecutionBoundary, owner: ExecutionOwner) async throws
        -> ExecutionSettlement?
    {
        try await hooks.boundary(boundary)
        if boundary.scope == .start {
            try await scheduler.openBatch(boundary.batchID, owner: owner)
            return nil
        }
        return .init(task: Task { try await settleBatch(boundary.batchID, owner: owner) })
    }
    func enqueue(invocation: ScheduledAction) async throws -> String {
        try await hooks.beforeAdmission()
        return try await scheduler.enqueue(invocation: invocation)
    }
    func finish(scope: ExecutionScope, source: ExecutionSource) async throws {
        try await scheduler.finish(scope: scope, source: source)
    }
    func cancel(scope: ExecutionScope, source: ExecutionSource) async {
        await scheduler.cancel(scope: scope, source: source)
    }
    func retire(owners: Set<ExecutionOwner>) async { await scheduler.retire(owners: owners) }
    func cancel(owner: ExecutionOwner) async -> Bool { await scheduler.cancel(owner: owner) }
    func cancel(endpoint: String, incarnation: String) async -> Bool {
        await scheduler.cancel(endpoint: endpoint, incarnation: incarnation)
    }
    func execute(_ input: FunctionInvocation, owner: ExecutionOwner) async throws -> ActionCompletion {
        try await direct.execute(input, owner: owner)
    }
    func finishBatchDelivery(_ batchID: String, owner: ExecutionOwner) async throws {
        try await scheduler.finishBatchDelivery(batchID, owner: owner)
    }
    func executionSnapshot() async -> ActionExecutionSnapshot { await scheduler.executionSnapshot() }
    func lease(for owner: ExecutionOwner, resources requested: Set<ResourceID>) async -> ResourceLease? {
        await resources.lease(for: owner, resources: requested)
    }
    func acquireLease(resources requested: Set<ResourceID>, owner: ExecutionOwner, duration: Duration) async throws
        -> ResourceLease
    {
        let lease = try await resources.acquire(
            resources: requested, owner: owner, duration: duration, cancelling: scheduler)
        try await hooks.afterLeaseAcquisition()
        return lease
    }
    func renewLease(_ lease: ResourceLease, owner: ExecutionOwner, duration: Duration) async throws -> ResourceLease {
        try await resources.renew(lease, owner: owner, duration: duration)
    }
    func releaseLease(_ lease: ResourceLease, owner: ExecutionOwner) async throws {
        try await resources.release(lease, owner: owner)
    }
    func closeResources(endpoint: String, incarnation: String) async throws {
        try await resources.close(endpoint: endpoint, incarnation: incarnation)
    }
    func closeResources(owners: Set<ExecutionOwner>) async throws { try await resources.close(owners: owners) }
    func bindFeedback(_ binding: ActionExecutionFeedback) throws {}
}

extension AgentOutputRouter {
    init(
        manager: AgentManager, requests: AgentPeerTransport, tools: DirectFixture,
        actions: ChannelScheduler? = nil, policy: CommunicationPolicy? = nil,
        observedContracts: Set<String> = [],
        observeEvent: (@Sendable (AgentInput) async throws -> Void)? = nil,
        admission: GatewayAdmission? = nil, hooks: FixtureRoundHooks = .init(), sink: @escaping Sink
    ) async {
        let toolBindings = await tools.bindings()
        let executor = fixtureExecutionPort(actions: [], tools: toolBindings)
        let fence = ActionsAdmission()
        fence.setOpen(true)
        let coordinator: ResourceCoordinator
        if let supplied = actions?.resourceCoordinator {
            coordinator = supplied
        } else {
            // Empty definitions are a valid fixture, independent of business/device availability.
            do { coordinator = try ResourceCoordinator(definitions: [], admission: fence) } catch {
                preconditionFailure("Invalid empty fixture resources: \(error)")
            }
        }
        let scheduler =
            actions
            ?? ChannelScheduler(
                fixedHostSources: ["assistant", "writer", "fixture"], executor: fixtureExecutionPort(actions: []),
                admission: fence)
        let engine = FixtureExecutionEngine(
            hooks: hooks, scheduler: scheduler,
            direct: DirectExecutionDispatcher(executor: executor, resources: coordinator, admission: fence),
            resources: coordinator)
        let catalog = ActionCatalogSnapshot(revision: UUID(), entries: toolBindings.map(fixtureDescriptor))
        let owners = OwnerRegistry()
        self.init(
            manager: manager, requests: requests,
            actions: .init(
                catalog: catalog, owners: owners,
                shell: ActionShell(
                    engine: engine, revision: catalog.revision, owners: owners, dispatchContext: SystemActionApp.apply),
                direct: engine),
            policy: policy, observedContracts: observedContracts,
            observeEvent: observeEvent, admission: admission, sink: sink)
    }
}

extension CapabilityCoverage {
    static func validate(actions: ScheduledFixture, toolPaths: Set<String>, capabilities: [CapabilityRegistry]) throws {
        var entries = actions.bindings.map(fixtureDescriptor)
        for path in toolPaths {
            guard let identifier = ActionIdentifier(path: path) else { throw HarnessError.forbiddenTool }
            entries.append(
                .init(
                    path: identifier, declaration: nil,
                    displayName: path, kind: .finite, protocols: [.tool], executionPolicy: .direct,
                    directResultPolicy: .returning))
        }
        try validate(
            catalog: .init(revision: UUID(), entries: entries), capabilities: capabilities)
    }
}

func == (lhs: String, rhs: AgentID) -> Bool { lhs == rhs.rawValue }
func == (lhs: AgentID, rhs: String) -> Bool { lhs.rawValue == rhs }

extension ScheduledFixture {
    func validate(capabilities: CapabilityRegistry) throws {
        for path in capabilities.actions.map(\.path) + capabilities.internalActions.map(\.path) {
            _ = try definition(for: path)
        }
    }
}
extension ExecutionResult {
    var report: ActionReport? { if case .report(let value) = completion { value } else { nil } }
}

/// Bounded receipt history for fixture agents.
struct FixtureActionReceipts: Sendable {
    private var values: [ActionResult] = []
    private let capacity: Int
    private(set) var evictedCount: UInt64 = 0

    init(capacity: Int = 128) {
        precondition((1...512).contains(capacity))
        self.capacity = capacity
    }

    @discardableResult
    mutating func accept(_ result: ActionResult) -> Bool {
        let duplicate = values.contains { existing in
            if let executionID = result.executionID { return existing.executionID == executionID }
            return existing.executionID == nil && result.callID != nil && existing.callID == result.callID
                && existing.roundID == result.roundID && existing.owner == result.owner
        }
        guard !duplicate else { return false }
        if values.count == capacity {
            values.removeFirst()
            evictedCount &+= 1
        }
        values.append(result)
        return true
    }

    var results: [ActionResult] { values }
}

/// Some fixtures transfer just the handlers into a recording scheduler. Start the same Node explicitly there.
@MainActor func fixtureTaskNode(_ records: any AgentTaskRepository) throws -> AgentTaskActionApp {
    let node = try AgentTaskActionApp(repository: records, assistant: AssistantAgent.self, writer: WriterAgent.self)
    try node.appLifetime?.startup?(OwnerRegistry())
    return node
}

extension AssistantChatWorker where State == AssistantContextState {
    enum FixtureTask {
        case update(String)
        case finish(String)
    }

    func performFixtureTask(_ task: FixtureTask, on node: AgentTaskActionApp, sessionID: String, inputID: String)
        async throws
    {
        if stateCredential == nil { bindStateCredential(try OwnerRegistry().register(self)) }
        let credential = try #require(stateCredential)
        let path: String
        switch task {
        case .update: path = "AgentTask.update"
        case .finish: path = "AgentTask.finish"
        }
        var invocation = FunctionInvocation(
            call: .init(actionPath: try #require(ActionIdentifier(path: path))),
            context: .init(source: "assistant", sessionID: sessionID, inputID: inputID),
            executionID: UUID().uuidString,
            executionOwner: .init(endpoint: "assistant", incarnation: "fixture"))
        invocation.directCredential = credential
        invocation.stateDirectory = try ActionCapabilityDirectory(
            root: CapabilityModules.tree(for: BehaviorAssembly(capabilityModules: [node])))
        let state = ActionStateContext(invocation)
        defer { state.close() }
        switch task {
        case .update(let text): try await node.update(state, text: text)
        case .finish(let summary): try await node.finish(state, summary: summary)
        }
    }
}
