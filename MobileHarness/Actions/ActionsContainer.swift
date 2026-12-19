import CallRuntime
import ExecutionRuntime
import Foundation
@_exported import FunctionContracts
import Synchronization

/// The single module root. Domains, modules and functions are composable library values.
@MainActor public final class ActionsContainer {
    public enum State: String, CaseIterable, Sendable {
        case cold, configured, running, suspended, stopping, stopped, failed
    }
    public private(set) var state: State = .cold

    public func statistics() -> (phase: String, prepared: Int, executing: Int, workers: Int) {
        (state.rawValue, prepared.count, active.count, runningWorkers.count)
    }
    public var isShutdownRequested: Bool { shutdown != nil }
    private struct Preparation {
        let invocation: FunctionInvocation
        let definition: ActionFunction
        let closing: Bool
        let resources: Set<ResourceID>
    }
    #if os(iOS)
        private var prepareBusiness: (@MainActor (ActionsBusinessRequest) throws -> ActionsBusinessBindings)?
    #endif
    package let vision = VisionSession()
    private var definitions: [ActionIdentifier: [ActionBinding]] = [:]
    private var tree: CapabilityTree?
    private var installedShell: ActionShell?
    private var installedOwners: OwnerRegistry?
    package var owners: OwnerRegistry {
        get throws {
            guard let installedOwners, state == .configured || state == .running || state == .suspended else {
                throw ActionsContainerError.unavailable
            }
            return installedOwners
        }
    }

    public func registerOwner<Owner: AnyObject>(_ owner: Owner) throws -> OwnerCredential {
        try owners.register(owner)
    }

    public func unregisterOwner(_ credential: OwnerCredential) async throws {
        try owners.revoke(credential)
        try await installedShell?.unregister(credential: credential)
    }

    public var root: Node<System> { get throws { try installedTree().node(System.self) } }
    public var shell: ActionShell {
        get throws {
            guard let installedShell, state == .configured || state == .running || state == .suspended else {
                throw ActionsContainerError.unavailable
            }
            return installedShell
        }
    }
    /// Direct execution and owner access require no scheduling lease.
    package var executionPorts: (owners: OwnerRegistry, direct: any DirectNodeExecuting & ActionExecutionManagement) {
        get throws { (try owners, try engine()) }
    }
    private let stateObservations = ActionStateObservationRegistry()
    private var snapshot: ActionCatalogSnapshot?
    private var prepared: [UUID: Preparation] = [:]
    private var active: [UUID: Task<ActionCompletion, any Error>] = [:]
    private var closingExecutions: Set<UUID> = []
    private var cleanup: [@MainActor @Sendable () async throws -> Void] = []
    private var startup: [@MainActor @Sendable (OwnerRegistry) throws -> Void] = []
    private var workers: [@Sendable () async -> Void] = []
    private var runningWorkers: [Task<Void, Never>] = []
    private var invalidateNative: @MainActor @Sendable () -> Void = {}
    private var nativeForeground: @MainActor @Sendable (Bool) async throws -> Void = { _ in }
    private var shutdown: Task<Void, any Error>?
    private var suspension: Task<Void, any Error>?
    private var revision: UInt64 = 0
    private let onFailure: @Sendable (ActionsFailure) -> Void
    package private(set) var executionEngine: ActionExecutionCoordinator?
    private var executionBindings: [@MainActor @Sendable (ActionExecutionCoordinator) -> Void] = []
    public init(onFailure: @escaping @Sendable (ActionsFailure) -> Void = { _ in }) { self.onFailure = onFailure }

    #if os(iOS)
        func bindBusiness(
            prepare: @escaping @MainActor (ActionsBusinessRequest) throws -> ActionsBusinessBindings,
            cleanup: [@MainActor @Sendable () async throws -> Void]
        ) {
            self.prepareBusiness = prepare
            self.cleanup = cleanup
        }

        @available(iOS 27, *)
        public func configureBusiness(request: ActionsBusinessRequest) throws -> ActionsBusinessBindings {
            guard state == .cold else { throw ActionsContainerError.alreadyConfigured }
            guard let prepareBusiness else { throw ActionsContainerError.missingBinding }
            defer { self.prepareBusiness = nil }
            do {
                return try prepareBusiness(request)
            } catch {
                // configure() already recorded any failure in the underlying catalog.
                if state == .failed { throw error }
                state = .failed
                throw failure("configureBusiness", error)
            }
        }
    #endif

    /// Domains register engine-dependent wiring (for example resource runs) before the engine is built.
    public func addExecutionBinding(
        _ binding: @escaping @MainActor @Sendable (ActionExecutionCoordinator) -> Void
    ) throws {
        guard executionEngine == nil, state == .cold || state == .configured else {
            throw ActionsContainerError.alreadyConfigured
        }
        executionBindings.append(binding)
    }

    /// Builds the execution engine over this container's own preparation and execution. Admission opens at start.
    @discardableResult public func configureExecution(
        resources: [ResourceDefinition], fixedHostSources: Set<String> = [],
        resultDeliveryTimeout: Duration = ExecutionLimits.defaultResultDeliveryTimeout,
        onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)? = nil
    ) throws -> ActionExecutionCoordinator {
        guard state == .configured, executionEngine == nil else { throw ActionsContainerError.alreadyConfigured }
        do {
            let engine = try ActionExecutionCoordinator(
                executor: execution, resources: resources, fixedHostSources: fixedHostSources,
                resultDeliveryTimeout: resultDeliveryTimeout,
                onExecutionSnapshot: onExecutionSnapshot)
            let installation = try installedTree()
            installedShell = ActionShell(
                engine: engine, revision: installation.directory.generation, owners: try owners,
                installation: installation.directory, dispatchContext: SystemActionApp.apply,
                lifetime: { [weak installation] in
                    guard let installation else { throw NodeError.staleReference }
                    return try installation.validator()
                },
                release: { [scheduler = engine.scheduler] owner, id in scheduler.releaseRootChannel(owner, id: id) })
            executionEngine = engine
            for binding in executionBindings { binding(engine) }
            executionBindings.removeAll()
            return engine
        } catch { throw failure("configureExecution", error) }
    }

    package var execution: ActionsExecutionPort {
        ActionsExecutionPort(
            catalog: { [weak self] in
                guard let self else { throw ActionsContainerError.stopped }
                return try await self.catalog()
            },
            prepare: { [weak self] input, callProtocol in
                guard let self else { throw ActionsContainerError.stopped }
                return try await self.prepare(input, callProtocol: callProtocol)
            },
            execute: { [weak self] ticket in
                guard let self else { throw ActionsContainerError.stopped }
                return try await self.execute(ticket)
            },
            discard: { [weak self] ticket in await self?.discard(ticket) })
    }
    public func configure(
        _ assembly: BehaviorAssembly,
        cleanup: [@MainActor @Sendable () async throws -> Void] = [],
        workers: [@Sendable () async -> Void] = [], invalidateNative: @escaping @MainActor @Sendable () -> Void = {},
        nativeForeground: @escaping @MainActor @Sendable (Bool) async throws -> Void = { _ in }
    ) throws {
        guard state == .cold else { throw ActionsContainerError.alreadyConfigured }
        do {
            let workers = workers + assembly.appLifetimes.compactMap(\.worker)
            let cleanup = cleanup + assembly.appLifetimes.map(\.shutdown)
            guard workers.count <= ActionsContainerLimits.maximumWorkers,
                cleanup.count <= ActionsContainerLimits.maximumCleanupCallbacks - self.cleanup.count
            else {
                throw ActionsContainerError.capacityExceeded
            }
            self.cleanup.append(contentsOf: cleanup)
            startup = assembly.appLifetimes.compactMap(\.startup)
            self.workers = workers
            self.nativeForeground = nativeForeground
            self.invalidateNative = invalidateNative
            let grouped = try ActionBinding.grouped(assembly.bindings)
            guard grouped.count <= FunctionContractLimits.catalogFunctions else {
                throw ActionsContainerError.capacityExceeded
            }
            let installed = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))
            tree = CapabilityTree(
                directory: installed,
                invoke: { [weak self] request, output, dependencies, credential in
                    guard let self else { throw NodeError.staleReference }
                    return try await self.engine().direct.invokeNative(
                        request, output: output, dependencies: dependencies, credential: credential)
                },
                attach: { [weak self] path in
                    guard let self, self.state == .running else { throw ActionsContainerError.unavailable }
                    return try self.observeState(paths: [path])
                })
            installedOwners = OwnerRegistry(installation: installed) { [weak tree] in
                guard let tree else { throw NodeError.staleReference }
                return try tree.validator()
            }
            definitions = grouped
            snapshot = ActionCatalogSnapshot(
                revision: installed.generation, entries: grouped.values.flatMap { $0.map(\.descriptor) })
            state = .configured
        } catch {
            state = .failed
            throw failure("configure", error)
        }
    }
    package func installedTree() throws -> CapabilityTree {
        guard state == .configured || state == .running || state == .suspended, let tree else {
            throw ActionsContainerError.unavailable
        }
        return tree
    }

    package func observeState(paths: Set<ActionIdentifier>) throws -> ActionStateObservation {
        try stateObservations.observe(paths, in: installedTree().directory)
    }

    private func engine() throws -> ActionExecutionCoordinator {
        guard let executionEngine else { throw ActionsContainerError.unavailable }
        return executionEngine
    }

    public func bindFeedback(_ feedback: ActionExecutionFeedback) throws {
        try engine().bindFeedback(feedback)
    }

    public func catalog() throws -> ActionCatalogSnapshot {
        guard state == .configured || state == .running || state == .suspended, let snapshot else {
            throw ActionsContainerError.unavailable
        }
        return snapshot
    }
    public func start() throws {
        try Task.checkCancellation()
        guard state == .configured || state == .running else { throw ActionsContainerError.unavailable }
        if state == .running { return }
        for prepare in startup { try prepare(owners) }
        startup.removeAll()
        state = .running
        tree?.activate()
        executionEngine?.open()
        runningWorkers = workers.map { work in Task { await work() } }
        workers.removeAll()
    }
    public func addCleanup(_ operation: @escaping @MainActor @Sendable () async throws -> Void) throws {
        guard state == .configured || state == .running else { throw ActionsContainerError.unavailable }
        guard cleanup.count < ActionsContainerLimits.maximumCleanupCallbacks else {
            throw ActionsContainerError.capacityExceeded
        }
        cleanup.append(operation)
    }
    private func prepare(_ invocation: FunctionInvocation, callProtocol: ActionExecutionDescriptor.CallProtocol) throws
        -> PreparedAction
    {
        try Task.checkCancellation()
        guard state == .running, let snapshot else { throw ActionsContainerError.unavailable }
        if let member = invocation.call.member {
            guard let directory = tree?.directory, try directory.action(member).path == invocation.call.actionPath
            else {
                throw NodeError.staleReference
            }
        }
        guard prepared.count < ActionsContainerLimits.maximumPreparedInvocations else {
            throw ActionsContainerError.capacityExceeded
        }
        guard
            let binding = definitions[invocation.call.actionPath]?.first(where: { $0.protocols.contains(callProtocol) })
        else {
            throw ActionExecutionError.missingHandler(invocation.call.actionPath)
        }
        try binding.function.validateInput(invocation)
        let resources = Set(
            try binding.requiredResources(for: invocation.call).map { ResourceID(rawValue: $0.rawValue) })
        let budget = try binding.function.executionBudget(for: invocation.call)
        let id = UUID()
        prepared[id] = Preparation(
            invocation: invocation, definition: binding.function, closing: ActionTagRuntime.current.boundary == .end,
            resources: resources)
        var ticket = PreparedAction(
            id: id, revision: snapshot.revision, descriptor: binding.descriptor, resources: resources,
            budget: budget)
        ticket.dependencies = binding.function.dependencies
        return ticket
    }
    private func discard(_ ticket: PreparedAction) {
        guard ticket.revision == snapshot?.revision else { return }
        prepared[ticket.id] = nil
    }
    private func execute(_ ticket: PreparedAction) async throws -> ActionCompletion {
        try Task.checkCancellation()
        guard state == .running || prepared[ticket.id]?.closing == true else { throw ActionsContainerError.unavailable }
        guard ticket.revision == snapshot?.revision, let pending = prepared.removeValue(forKey: ticket.id) else {
            throw ActionsContainerError.invalidPreparation
        }
        guard active.count < ActionsContainerLimits.maximumActiveExecutions else {
            throw ActionsContainerError.capacityExceeded
        }
        let task = Task {
            if !pending.resources.isEmpty {
                guard let permit = ResourceExecutionContext.permit else { throw ActionsContainerError.missingBinding }
                try await permit.validate(pending.resources)
            }
            try Task.checkCancellation()
            guard self.state == .running || pending.closing else { throw ActionsContainerError.unavailable }
            var invocation = pending.invocation
            invocation.stateDirectory = self.tree?.directory
            let context = ActionStateContext(invocation)
            invocation.stateContext = context
            defer { context.close() }
            return try await FunctionExecutor.perform(invocation, definition: pending.definition)
        }
        active[ticket.id] = task
        if pending.closing { closingExecutions.insert(ticket.id) }
        defer {
            active[ticket.id] = nil
            closingExecutions.remove(ticket.id)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
    // Closing phases must still run to release already admitted paired work.
    private func fenceExecution() -> [Task<ActionCompletion, any Error>] {
        tree?.suspend()
        stateObservations.cancelAll()
        executionEngine?.closeAdmission()
        revision &+= 1
        prepared = prepared.filter { $0.value.closing }
        let selected = active.filter { !closingExecutions.contains($0.key) }.map(\.value)
        for task in selected { task.cancel() }
        invalidateNative()
        return selected
    }

    public func invalidate() {
        guard state == .running || state == .suspended else { return }
        state = .suspended
        let selected = fenceExecution()
        if suspension == nil {
            let nativeForeground = nativeForeground
            let engine = executionEngine
            let shell = installedShell
            suspension = Task {
                await shell?.suspendObservers()
                var failure: (any Error)?
                do { try await engine?.suspend() } catch { failure = error }
                for task in selected { _ = await task.result }
                do {
                    try await nativeForeground(false)
                } catch {
                    guard let failure else { throw error }
                    throw ActionsFailure(
                        operation: "suspend", underlying: failure, cleanupErrors: [error], code: .cleanupFailed)
                }
                if let failure { throw failure }
            }
        }
    }
    /// Scene visibility gates native visual/device services without cancelling ongoing voice/business work.
    public func setSceneActive(_ active: Bool) async throws {
        guard state == .running else { throw ActionsContainerError.unavailable }
        if !active { invalidateNative() }
        try await nativeForeground(active)
    }
    public func setForeground(_ active: Bool) async throws {
        guard state == .running || state == .suspended else { throw ActionsContainerError.stopped }
        if !active { invalidate() }
        revision &+= 1
        let current = revision
        try await suspension?.value
        guard current == revision, state != .stopping, state != .stopped, state != .failed else { return }
        if active {
            try await nativeForeground(true)
            guard current == revision, state != .stopping, state != .stopped, state != .failed else { return }
            suspension = nil
            if state == .suspended { tree?.activate() }
            state = .running
            executionEngine?.open()
        }
    }
    public func stop() async throws {
        if let shutdown {
            try await shutdown.value
            return
        }
        state = .stopping
        tree?.invalidate()
        startup.removeAll()
        installedOwners?.shutdown()
        tree?.directory.root.visit { node in for event in node.events { event.close() } }
        let selected = fenceExecution()
        let vision = self.vision
        vision.invalidate()
        let nativeWorkers = runningWorkers
        for worker in nativeWorkers { worker.cancel() }
        let cleanup = self.cleanup
        let suspension = suspension
        let engine = executionEngine
        let task = Task {
            var errors: [any Error] = []
            do { try await suspension?.value } catch { errors.append(error) }
            do { try await vision.stop() } catch { errors.append(error) }
            do { try await self.installedShell?.shutdown() } catch { errors.append(error) }
            do { try await engine?.shutdown() } catch { errors.append(error) }
            for task in selected { _ = await task.result }
            for close in cleanup.reversed() { do { try await close() } catch { errors.append(error) } }
            for worker in nativeWorkers { await worker.value }
            if let first = errors.first {
                throw ActionsFailure(
                    operation: "stop", underlying: first, cleanupErrors: Array(errors.dropFirst()), code: .cleanupFailed
                )
            }
        }
        shutdown = task
        defer { releaseInstallation() }
        do {
            try await task.value
            state = .stopped
        } catch {
            state = .failed
            throw failure("stop", error)
        }
    }

    /// stop() replays its task result, so neither success nor failure needs the live installation.
    private func releaseInstallation() {
        tree?.directory.discardState()
        definitions.removeAll()
        snapshot = nil
        tree = nil
        installedShell = nil
        installedOwners = nil
        prepared.removeAll()
        cleanup.removeAll()
        workers.removeAll()
        runningWorkers.removeAll()
        invalidateNative = {}
        nativeForeground = { _ in }
        suspension = nil
        executionEngine = nil
        executionBindings.removeAll()
        #if os(iOS)
            prepareBusiness = nil
        #endif
    }

    private func failure(_ operation: String, _ error: any Error) -> ActionsFailure {
        let value = (error as? ActionsFailure) ?? ActionsFailure(operation: operation, underlying: error)
        onFailure(value)
        return value
    }
}
