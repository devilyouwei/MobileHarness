import Foundation
import Synchronization

/// Shared by cached ports. Closing admission does not assert native completion.
public final class GatewayAdmission: Sendable {
    private let available = Mutex(false)
    private let parent: GatewayAdmission?
    public init() { parent = nil }
    init(parent: GatewayAdmission) { self.parent = parent }
    public var isOpen: Bool { available.withLock { $0 } && parent?.isOpen != false }
    func setOpen(_ value: Bool) { available.withLock { $0 = value } }
    public func check() throws { guard isOpen else { throw GatewayContainerError.unavailable } }
}

public struct GatewayCapabilities: Sendable {
    public let admission: GatewayAdmission
    public let signals: SignalTransport
}
public struct GatewayObservationSession: Sendable {
    fileprivate let id: UUID
    public let capabilities: GatewayCapabilities
}
public struct GatewayObservationAccess: Sendable {
    fileprivate weak var root: GatewayContainer?
    @MainActor public func open() throws -> GatewayObservationSession {
        guard let root else { throw GatewayContainerError.stopped }
        return try root.openObservationSession()
    }
    @MainActor public func close(_ session: GatewayObservationSession) async throws {
        guard let root else { throw GatewayContainerError.stopped }
        try await root.closeObservationSession(session)
    }
}

/// App-scoped root. Configuration exposes transport ports; only start opens admission.
@MainActor public final class GatewayContainer {
    public enum State: String, CaseIterable, Sendable {
        case cold, configured, running, suspended, stopping, stopped, failed
    }
    public private(set) var state: State = .cold

    public var observationScopeCount: Int { observationScopes.count }
    public var isAvailable: Bool { admission.isOpen }
    public var observations: GatewayObservationAccess { GatewayObservationAccess(root: self) }
    private let admission: GatewayAdmission
    public nonisolated let signals: SignalTransport
    public var admissionPort: GatewayAdmission { admission }
    private var configured: GatewayCapabilities?
    private struct ObservationScope {
        let capabilities: GatewayCapabilities
        let admission: GatewayAdmission
        var closing: Task<Void, any Error>?
    }
    private var observationScopes: [UUID: ObservationScope] = [:]
    private var suspension: Task<Void, any Error>?
    private var shutdown: Task<Void, any Error>?
    private var suspensionFailure: (any Error)?
    private var desiredForeground = true
    private var revision: UInt64 = 0
    private let eventConfiguration: SignalEventConfiguration
    private let onFailure: @Sendable (GatewayFailure) -> Void
    public init(
        eventConfiguration: SignalEventConfiguration = .standard,
        onFailure: @escaping @Sendable (GatewayFailure) -> Void = { _ in }
    ) {
        let admission = GatewayAdmission()
        self.admission = admission
        self.eventConfiguration = eventConfiguration
        self.signals = SignalTransport(admission: admission, eventConfiguration: eventConfiguration)
        self.onFailure = onFailure
    }
    public var capabilities: GatewayCapabilities {
        get throws(GatewayFailure) {
            guard state != .stopped, state != .stopping, state != .failed, let configured else {
                throw failure("capabilities", GatewayContainerError.unavailable, code: .unavailable)
            }
            return configured
        }
    }
    @discardableResult public func configure() throws(GatewayFailure) -> GatewayCapabilities {
        guard state == .cold else {
            throw failure("configure", GatewayContainerError.alreadyConfigured, code: .conflict)
        }
        let capabilities = GatewayCapabilities(admission: admission, signals: signals)
        configured = capabilities
        state = .configured
        return capabilities
    }
    fileprivate func openObservationSession() throws -> GatewayObservationSession {
        try admission.check()
        guard observationScopes.isEmpty else { throw SignalTransportError.capacityExceeded }
        let scopeAdmission = GatewayAdmission(parent: admission)
        let ports = GatewayCapabilities(
            admission: scopeAdmission,
            signals: SignalTransport(admission: scopeAdmission, eventConfiguration: eventConfiguration))
        let id = UUID()
        scopeAdmission.setOpen(true)
        observationScopes[id] = ObservationScope(capabilities: ports, admission: scopeAdmission)
        return GatewayObservationSession(id: id, capabilities: ports)
    }
    fileprivate func closeObservationSession(_ session: GatewayObservationSession) async throws {
        if state == .stopping || state == .stopped || state == .failed {
            try await shutdown?.value
            return
        }
        guard var scope = observationScopes[session.id] else { return }
        scope.admission.setOpen(false)
        let task: Task<Void, any Error>
        if let closing = scope.closing {
            task = closing
        } else {
            let capabilities = scope.capabilities
            task = Task { try await Self.finish(capabilities) }
            scope.closing = task
            observationScopes[session.id] = scope
        }
        do {
            try await task.value
            observationScopes[session.id] = nil
        } catch { throw failure("closeObservationSession", error) }
    }
    public func start() async throws(GatewayFailure) {
        do {
            try Task.checkCancellation()
            guard state == .configured || state == .running else {
                throw state == .cold ? GatewayContainerError.unavailable : GatewayContainerError.stopped
            }
            state = .running
            desiredForeground = true
            admission.setOpen(true)
        } catch {
            if error is CancellationError {
                var cleanup: [any Error] = []
                do { try await stop() } catch { cleanup.append(error) }
                throw failure("start", GatewayFailure(operation: "start", underlying: error, cleanupErrors: cleanup))
            }
            throw failure("start", error)
        }
    }
    public func invalidate() {
        guard state == .running || state == .suspended else { return }
        admission.setOpen(false)
        desiredForeground = false
        revision &+= 1
        state = .suspended
        guard suspension == nil, let configured else { return }
        let scopes = observationScopes.values.map(\.capabilities)
        suspension = Task {
            var errors: [any Error] = []
            for ports in [configured] + scopes {
                do { try await Self.pause(ports) } catch { errors.append(error) }
            }
            if let primary = errors.first {
                throw GatewayFailure(
                    operation: "suspend", underlying: primary,
                    cleanupErrors: Array(errors.dropFirst()), code: .cleanupFailed)
            }
        }
    }
    public func setForeground(_ active: Bool) async throws(GatewayFailure) {
        do {
            guard state == .running || state == .suspended else { throw GatewayContainerError.stopped }
            if !active { invalidate() }
            desiredForeground = active
            revision &+= 1
            let current = revision
            do { try await suspension?.value } catch {
                suspensionFailure = error
                throw error
            }
            if let suspensionFailure { throw suspensionFailure }
            guard state != .stopping, state != .stopped, current == revision else { return }
            if active, desiredForeground {
                suspension = nil
                state = .running
                admission.setOpen(true)
            }
        } catch { throw failure("setForeground", error) }
    }
    public func stop() async throws(GatewayFailure) {
        admission.setOpen(false)
        if shutdown != nil {
            do { try await shutdown?.value } catch { throw failure("stop", error) }
            return
        }
        state = .stopping
        revision &+= 1
        desiredForeground = false
        let configured = configured
        let suspension = suspension
        let scopes = Array(observationScopes.values)
        let task = Task {
            var errors: [any Error] = []
            do { try await suspension?.value } catch { errors.append(error) }
            for scope in scopes {
                do {
                    if let closing = scope.closing {
                        try await closing.value
                    } else {
                        try await Self.finish(scope.capabilities)
                    }
                } catch { errors.append(error) }
            }
            if let configured {
                do { try await Self.finish(configured) } catch { errors.append(error) }
            }
            if let primary = errors.first {
                throw GatewayFailure(
                    operation: "stop", underlying: primary, cleanupErrors: Array(errors.dropFirst()),
                    code: .cleanupFailed)
            }
        }
        shutdown = task
        do {
            try await task.value
            observationScopes.removeAll()
            self.configured = nil
            state = .stopped
        } catch {
            observationScopes.removeAll()
            self.configured = nil
            state = .failed
            throw failure("stop", error)
        }
    }
    private nonisolated static func finish(_ ports: GatewayCapabilities) async throws {
        await ports.signals.shutdown()
    }
    private nonisolated static func pause(_ capabilities: GatewayCapabilities) async throws {
        await capabilities.signals.suspend()
    }
    private func failure(_ operation: String, _ error: any Error, code: GatewayFailure.Code? = nil) -> GatewayFailure {
        let value: GatewayFailure
        if let original = error as? GatewayFailure {
            value = original
        } else {
            let classified: GatewayFailure.Code? =
                switch error as? GatewayContainerError {
                case .unavailable: .unavailable
                case .stopped: .stopped
                case .alreadyConfigured: .conflict
                case nil: code
                }
            value = GatewayFailure(operation: operation, underlying: error, code: classified)
        }
        onFailure(value)
        return value
    }
}

/// Module-local, explicitly projected facts. This type never inspects private storage.
