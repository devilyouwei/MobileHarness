import CallRuntime
import ExecutionRuntime
import Foundation
@_exported import FunctionContracts

/// The single module root. Domains, modules and functions are composable library values.
@MainActor public final class ActionsContainer {
    public enum State: String, CaseIterable, Sendable {
        case cold, configured, running, suspended, stopping, stopped, failed
    }
    public private(set) var state: State = .cold
    public func stateSnapshot() async throws -> ActionsStateSnapshot {
        try Task.checkCancellation()
        var children: [ActionsStateSnapshot.Reference] = []
        if executionEngine != nil {
            children += ["actions.scheduler", "actions.direct", "actions.resources"].map { .init(path: $0) }
        }
        #if os(iOS)
            if #available(iOS 27, *), businessOwner is ActionsBusinessAssembly {
                children += [.init(path: "actions.camera"), .init(path: "actions.robot"), .init(path: "actions.web")]
            }
        #endif
        return ActionsStateSnapshot(
            path: "actions",
            runtime: [
                "prepared": .count(prepared.count), "executing": .count(active.count), "phase": .text(state.rawValue),
                "workers": .count(runningWorkers.count),
            ],
            health: state == .failed ? .fault : .unknown,
            issues: state == .failed ? [.init(code: "lifecycleFailed", impact: "executionUnavailable")] : [],
            children: children, stateValues: ["runtime.phase": State.allCases.map(\.rawValue)])
    }
    public func stateReaders() async throws -> [String: ActionsStateSnapshot.Reader] {
        var readers: [String: ActionsStateSnapshot.Reader] = [
            "actions": ActionsStateSnapshot.reader(of: self) { try await $0.stateSnapshot() }
        ]
        if let engine = executionEngine {
            readers["actions.scheduler"] = ActionsStateSnapshot.reader(of: engine.scheduler) {
                Self.snapshot(try await $0.stateSnapshot())
            }
            readers["actions.direct"] = ActionsStateSnapshot.reader(of: engine.direct) {
                Self.snapshot(try await $0.stateSnapshot())
            }
            readers["actions.resources"] = ActionsStateSnapshot.reader(of: engine.resources) {
                Self.snapshot(try await $0.stateSnapshot())
            }
        }
        #if os(iOS)
            if #available(iOS 27, *), let owner = businessOwner as? ActionsBusinessAssembly {
                readers.merge(try await owner.stateReaders()) { _, new in new }
            }
        #endif
        return readers
    }
    public var isShutdownRequested: Bool { shutdown != nil }
    private nonisolated static func snapshot(_ facts: ExecutionRuntimeFacts) -> ActionsStateSnapshot {
        ActionsStateSnapshot(
            path: facts.path,
            runtime: facts.runtime.mapValues {
                switch $0 {
                case .count(let value): .count(value)
                case .flag(let value): .flag(value)
                }
            }, health: facts.cleanupFailed ? .fault : .unknown,
            issues: facts.cleanupFailed ? [.init(code: "cleanupFailed", impact: "resourceReleaseUnconfirmed")] : [])
    }
    private struct Preparation {
        let invocation: FunctionInvocation
        let definition: ActionFunction
        let closing: Bool
        let resources: Set<ResourceID>
    }
    var businessOwner: AnyObject?
    private var definitions: [ActionIdentifier: [ActionBinding]] = [:]
    private var snapshot: ActionCatalogSnapshot?
    private var prepared: [UUID: Preparation] = [:]
    private var active: [UUID: Task<ActionCompletion, any Error>] = [:]
    private var closingExecutions: Set<UUID> = []
    private var cleanup: [@MainActor @Sendable () async throws -> Void] = []
    private var workers: [@Sendable () async -> Void] = []
    private var runningWorkers: [Task<Void, Never>] = []
    private var invalidateNative: @MainActor @Sendable () -> Void = {}
    private var nativeForeground: @MainActor @Sendable (Bool) async throws -> Void = { _ in }
    private var shutdown: Task<Void, any Error>?
    private var suspension: Task<Void, any Error>?
    private var revision: UInt64 = 0
    private let onFailure: @Sendable (ActionsFailure) -> Void
    public private(set) var executionEngine: ActionExecutionCoordinator?
    private var executionBindings: [@MainActor @Sendable (ActionExecutionCoordinator) -> Void] = []
    public init(onFailure: @escaping @Sendable (ActionsFailure) -> Void = { _ in }) { self.onFailure = onFailure }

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
        resources: [ResourceDefinition], resultDeliveryTimeout: Duration = ExecutionLimits.defaultResultDeliveryTimeout,
        onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)? = nil
    ) throws -> ActionExecutionCoordinator {
        guard state == .configured, executionEngine == nil else { throw ActionsContainerError.alreadyConfigured }
        do {
            let engine = try ActionExecutionCoordinator(
                executor: execution, resources: resources, resultDeliveryTimeout: resultDeliveryTimeout,
                onExecutionSnapshot: onExecutionSnapshot)
            executionEngine = engine
            for binding in executionBindings { binding(engine) }
            return engine
        } catch { throw failure("configureExecution", error) }
    }

    public var execution: ActionsExecutionPort {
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
        _ assembly: BehaviorAssembly, cleanup: [@MainActor @Sendable () async throws -> Void] = [],
        workers: [@Sendable () async -> Void] = [], invalidateNative: @escaping @MainActor @Sendable () -> Void = {},
        nativeForeground: @escaping @MainActor @Sendable (Bool) async throws -> Void = { _ in }
    ) throws {
        guard state == .cold else { throw ActionsContainerError.alreadyConfigured }
        do {
            guard workers.count <= ActionsContainerLimits.maximumWorkers,
                cleanup.count <= ActionsContainerLimits.maximumCleanupCallbacks - self.cleanup.count
            else {
                throw ActionsContainerError.capacityExceeded
            }
            self.cleanup.append(contentsOf: cleanup)
            self.workers = workers
            self.nativeForeground = nativeForeground
            self.invalidateNative = invalidateNative
            var grouped: [ActionIdentifier: [ActionBinding]] = [:]
            for binding in assembly.bindings {
                try binding.validate()
                let existing = grouped[binding.path, default: []]
                guard existing.allSatisfy({ $0.protocols.isDisjoint(with: binding.protocols) }) else {
                    throw ActionExecutionError.duplicateDefinition(binding.path)
                }
                grouped[binding.path, default: []].append(binding)
            }
            guard grouped.count <= FunctionContractLimits.catalogFunctions else {
                throw ActionsContainerError.capacityExceeded
            }
            definitions = grouped
            snapshot = ActionCatalogSnapshot(
                revision: UUID(), entries: grouped.values.flatMap { $0.map(Self.descriptor) })
            state = .configured
        } catch {
            state = .failed
            throw failure("configure", error)
        }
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
        state = .running
        executionEngine?.open()
        runningWorkers = workers.map { work in Task { await work() } }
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
        return PreparedAction(
            id: id, revision: snapshot.revision, descriptor: Self.descriptor(binding), resources: resources,
            budget: budget)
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
            return try await FunctionExecutor.perform(pending.invocation, definition: pending.definition)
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
    public func invalidate() {
        guard state == .running || state == .suspended else { return }
        state = .suspended
        executionEngine?.closeAdmission()
        invalidateNative()
        revision &+= 1
        prepared = prepared.filter { $0.value.closing }
        let selected = active.filter { !closingExecutions.contains($0.key) }.map(\.value)
        for task in selected { task.cancel() }
        if suspension == nil {
            let nativeForeground = nativeForeground
            let engine = executionEngine
            suspension = Task {
                var failure: (any Error)?
                do { try await engine?.suspend() } catch { failure = error }
                for task in selected { _ = await task.result }
                try await nativeForeground(false)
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
        revision &+= 1
        executionEngine?.closeAdmission()
        prepared = prepared.filter { $0.value.closing }
        let selected = active.filter { !closingExecutions.contains($0.key) }.map(\.value)
        for task in selected { task.cancel() }
        invalidateNative()
        let nativeWorkers = runningWorkers
        for worker in nativeWorkers { worker.cancel() }
        let cleanup = self.cleanup
        let suspension = suspension
        let engine = executionEngine
        let task = Task {
            var errors: [any Error] = []
            do { try await suspension?.value } catch { errors.append(error) }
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
        do {
            try await task.value
            definitions.removeAll()
            snapshot = nil
            self.cleanup.removeAll()
            executionEngine = nil
            executionBindings.removeAll()
            businessOwner = nil
            state = .stopped
        } catch {
            state = .failed
            throw failure("stop", error)
        }
    }
    private nonisolated static func descriptor(_ binding: ActionBinding) -> ActionExecutionDescriptor {
        ActionExecutionDescriptor(
            path: binding.path, declaration: binding.function.declaration,
            displayName: binding.displayName, kind: binding.kind, protocols: binding.protocols,
            executionPolicy: binding.executionPolicy, directResultPolicy: binding.directResultPolicy,
            controlCapabilities: binding.function.controlCapabilities)
    }
    private func failure(_ operation: String, _ error: any Error) -> ActionsFailure {
        let value = (error as? ActionsFailure) ?? ActionsFailure(operation: operation, underlying: error)
        onFailure(value)
        return value
    }
}

/// Module-local, explicitly projected facts. This type never inspects private storage.
public struct ActionsStateSnapshot: Codable, Sendable {
    public struct Reference: Codable, Sendable, Hashable {
        public let path: String
        public init(path: String) { self.path = path }
    }
    public enum ReadError: Error, Sendable { case ownerReleased }
    public typealias Reader = @Sendable () async throws -> ActionsStateSnapshot
    /// Runtime capability only. Serialization carries Reference indices, never owner objects.
    public static func reader<Owner: AnyObject & Sendable>(
        of owner: Owner, read: @escaping @Sendable (Owner) async throws -> ActionsStateSnapshot
    ) -> Reader {
        { [weak owner] in
            try Task.checkCancellation()
            guard let owner else { throw ReadError.ownerReleased }
            return try await read(owner)
        }
    }
    public indirect enum Value: Codable, Sendable, Equatable {
        case text(String)
        case flag(Bool)
        case count(Int)
        case unsigned(UInt64)
        case number(Double)
        case integers([Int])
        case texts([String])
        case object([String: Value])
        case array([Value])
        case unknown
        public init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if value.decodeNil() {
                self = .unknown
            } else if let flag = try? value.decode(Bool.self) {
                self = .flag(flag)
            } else if let count = try? value.decode(Int.self) {
                self = .count(count)
            } else if let unsigned = try? value.decode(UInt64.self) {
                self = .unsigned(unsigned)
            } else if let number = try? value.decode(Double.self) {
                self = .number(number)
            } else if let integers = try? value.decode([Int].self) {
                self = .integers(integers)
            } else if let texts = try? value.decode([String].self) {
                self = .texts(texts)
            } else if let object = try? value.decode([String: Value].self) {
                self = .object(object)
            } else if let array = try? value.decode([Value].self) {
                self = .array(array)
            } else {
                self = .text(try value.decode(String.self))
            }
        }
        public func encode(to encoder: any Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .text(let item): try value.encode(item)
            case .flag(let item): try value.encode(item)
            case .count(let item): try value.encode(item)
            case .unsigned(let item): try value.encode(item)
            case .number(let item): try value.encode(item)
            case .integers(let item): try value.encode(item)
            case .texts(let item): try value.encode(item)
            case .object(let item): try value.encode(item)
            case .array(let item): try value.encode(item)
            case .unknown: try value.encodeNil()
            }
        }
    }
    public enum Health: String, Codable, Sendable { case healthy, limited, fault, unknown }
    public struct Issue: Codable, Sendable {
        public let code: String
        public let impact: String
        public init(code: String, impact: String) {
            self.code = code
            self.impact = impact
        }
    }
    public struct Descriptor: Codable, Sendable {
        public let path: String
        public let business: [String]
        public let runtime: [String]
        public let children: [Reference]
        public let meanings: [String: String]
        public let units: [String: String]
        public let stateValues: [String: [String]]
    }
    public let path: String
    public let business: [String: Value]
    public let runtime: [String: Value]
    public let health: Health
    public let issues: [Issue]
    public let children: [Reference]
    /// Collection time only; measurement age belongs to the owning business fact.
    public let collectedAt: Date
    public let meanings: [String: String]
    public let units: [String: String]
    public let stateValues: [String: [String]]
    public var stateDescriptor: Descriptor {
        Descriptor(
            path: path, business: business.keys.sorted(), runtime: runtime.keys.sorted(),
            children: children, meanings: meanings, units: units,
            stateValues: stateValues.merging(["health": ["healthy", "limited", "fault", "unknown"]]) { current, _ in
                current
            })
    }
    public init(
        path: String, business: [String: Value] = [:], runtime: [String: Value] = [:],
        health: Health = .unknown, issues: [Issue] = [], children: [Reference] = [],
        meanings: [String: String] = [:], units: [String: String] = [:], stateValues: [String: [String]] = [:]
    ) {
        self.path = path
        self.meanings = meanings
        self.units = units
        self.stateValues = stateValues
        self.business = business
        self.runtime = runtime
        self.health = health
        self.issues = issues
        self.children = children
        collectedAt = Date()
    }
}

#if os(iOS)
    @available(iOS 27, *)
    extension ActionsContainer {
        public static func makeBusiness(
            dependencies: ActionsDependencies,
            onFailure: @escaping @Sendable (ActionsFailure) -> Void = { _ in }
        ) -> (container: ActionsContainer, capabilities: ActionsHostCapabilities) {
            let root = ActionsContainer(onFailure: onFailure)
            let bluetooth = BluetoothWorkflow(
                state: dependencies.ui.devices.presentation,
                link: dependencies.platform.connectivity.bluetooth, makeDeviceRepository: dependencies.devices)
            let photos = CameraStorageFactory.make(
                repository: dependencies.media,
                files: { try dependencies.files.file(dependencies.files.photos) })
            let assembly = ActionsBusinessAssembly(
                actions: root, files: dependencies.files, cache: dependencies.cache,
                workspaces: dependencies.workspaces,
                model: dependencies.model, platform: dependencies.platform, ui: dependencies.ui,
                photos: photos, bluetooth: bluetooth, presentationLanguage: dependencies.presentationLanguage,
                connectVision: dependencies.connectVision)
            root.businessOwner = assembly
            root.cleanup = [
                { try await assembly.camera.previews.close() },
                { try await assembly.camera.shutdown() },
                { try await assembly.bluetooth.shutdown() }, { await assembly.stopInteractions() },
            ]
            return (
                root,
                ActionsHostCapabilities(
                    camera: ActionsCameraHost(assembly.camera),
                    device: ActionsDeviceHost(bluetooth: bluetooth, device: assembly.device), facades: assembly.facades)
            )
        }
    }
#endif
