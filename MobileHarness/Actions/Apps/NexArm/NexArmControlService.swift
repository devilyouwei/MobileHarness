import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import OSLog
import PlatformKit
import StorageCore
import StorageDevices

/// Execution provenance belongs to App; never supplied to the Bluetooth SDK.
public struct NexArmControlOrigin: Sendable, Equatable {
    public let source: String
    public let sessionID: String
    public let inputID: String
    public let callID: String
    public init(source: String, sessionID: String, inputID: String, callID: String) {
        self.source = String(source.prefix(64))
        self.sessionID = sessionID
        self.inputID = inputID
        self.callID = callID
    }
}
public struct NexArmControlFailure: Sendable {
    public let workerID: String
    public let origin: NexArmControlOrigin?
    public let code: String
    public let message: String
    public var report: ActionReport? = nil
}

struct NexArmScanOwner: Equatable, Sendable {
    let session: String
    let source: String
    let fence: String?
}

@MainActor
public final class NexArmControlService {
    public private(set) var lastManualFailure: NexArmControlFailure?
    public var manualOrigin: NexArmControlOrigin?
    private let connectionFacts = NativeInputBroadcast<NexArmConnectionFacts>()
    private var lastConnectionFacts: NexArmConnectionFacts?
    public func observeConnectionFacts() throws -> PlatformKit.StateSignalListener<NexArmConnectionFacts> {
        let stream = try connectionFacts.listen(.latest, producer: "actions.nexarm.connection")
        publishConnectionFacts(force: true)
        return stream
    }
    private func publishConnectionFacts(force: Bool = false) {
        let value = NexArmConnectionFacts(
            availability: state.availability, phase: state.phase, recovery: state.recoveryStage)
        guard force || value != lastConnectionFacts else { return }
        lastConnectionFacts = value
        connectionFacts.send(value)
    }

    public var manualFailureReporter: (@Sendable (NexArmControlFailure) async -> Void)?
    private func reportManualFailure(
        _ error: any Error, workerID: String, origin: NexArmControlOrigin?,
        reporter: (@Sendable (NexArmControlFailure) async -> Void)?
    ) async {
        let report = (error as? any ActionReportProviding)?.actionReport ?? ActionReport.empty.recordingFailure(error)
        let failure = NexArmControlFailure(
            workerID: workerID, origin: origin, code: ActionReport.code(for: error).rawValue,
            message: Self.message(error), report: report)
        lastManualFailure = failure
        if let reporter { await reporter(failure) }
    }
    public let state: NexArmConnectionState
    private let link: any NexArmBluetoothLink
    private let makeDeviceRepository: @Sendable () throws -> any DeviceRepository
    private var records: (any DeviceRepository)?
    private var controller: NexArmActionController? { didSet { publishConnectionFacts() } }
    private var operation: Task<Void, Never>? { didSet { publishConnectionFacts() } }
    private var cleanup: Task<Void, Never>? { didSet { publishConnectionFacts() } }
    private var motion: Task<Void, any Error>? { didSet { publishConnectionFacts() } }
    private var liveTask: Task<Void, Never>?
    private var jog = NexArmJogSession()
    private var tracking = NexArmTrackingSession()
    var personTrackingFailure: @Sendable (NexArmControlFailure) async -> Void = { _ in }
    private var personFollowRevision: String?
    private var personTrackingEnabled = false
    private var poseSession: String?
    private var poseSequence: UInt64?
    private var poseTimestamp: TimeInterval?
    private var poseValidAfter = ProcessInfo.processInfo.systemUptime
    private var lastPersonAt: TimeInterval?
    private var personPolicy = PoseTrackingPolicy()
    private let personOwnerIncarnation = UUID().uuidString

    private func discardPersonTarget() {
        poseValidAfter = ProcessInfo.processInfo.systemUptime
        lastPersonAt = nil
        personPolicy.reset()
    }

    private func stopPersonFollow() async {
        discardPersonTarget()
        guard personFollowRevision == controlRevision else { return }
        tracking.goal = nil
        guard let worker = liveTask else { return }
        worker.cancel()
        await worker.value
    }

    func setTracking(enabled: Bool, target: String) async throws {
        // Face and hand tracking need model outputs with a labeled box or hand landmarks.
        guard target == "person" else { throw NexArmTrackingTargetError.unsupported(target) }
        guard personTrackingEnabled != enabled else { return }
        personTrackingEnabled = enabled
        if enabled { discardPersonTarget() } else { await stopPersonFollow() }
    }

    public func receivePersonPose(_ input: PersonPoseInput) async throws {
        switch input {
        case .opened(let session):
            if poseSession == session { return }
            guard poseSession == nil else { throw NexArmExecutionError.busy }
            poseSession = session
            poseSequence = nil
            poseTimestamp = nil
            discardPersonTarget()
        case .closed(let session):
            guard poseSession == session else { return }
            poseSession = nil
            await stopPersonFollow()
        case .observation(let pose, let session, let capturedAt):
            let now = ProcessInfo.processInfo.systemUptime
            guard personTrackingEnabled, session == poseSession, capturedAt >= poseValidAfter,
                capturedAt <= now, now - capturedAt < 1, poseSequence.map({ pose.sequence > $0 }) ?? true,
                poseTimestamp.map({ pose.timestamp >= $0 }) ?? true
            else { return }
            try pose.validate()
            poseSequence = pose.sequence
            poseTimestamp = pose.timestamp
            guard trackingAvailable, let person = pose.people.first,
                PoseTrackingPolicy.aimPoint(person, width: pose.width, height: pose.height) != nil
            else {
                await stopPersonFollow()
                return
            }
            if let lastPersonAt, now - lastPersonAt >= 1 { personPolicy.reset() }
            lastPersonAt = capturedAt
            guard let target = personPolicy.nextAim(pose) else { return }
            let fence = poseValidAfter
            let owner = ExecutionOwner(
                endpoint: NexArmRegistration.trackingOwner, incarnation: personOwnerIncarnation, sessionID: session)
            do {
                try await ResourceExecutionContext.$owner.withValue(owner) {
                    try await aim(
                        base: target.base, pitch: target.pitch,
                        origin: .init(
                            source: owner.endpoint, sessionID: session, inputID: String(pose.sequence),
                            callID: UUID().uuidString),
                        failed: personTrackingFailure)
                }
            } catch ResourceError.busy {
                discardPersonTarget()
                return
            } catch NexArmExecutionError.busy {
                discardPersonTarget()
                return
            }
            if poseSession == session, poseSequence == pose.sequence, poseValidAfter == fence {
                personPolicy.commit(base: target.base, pitch: target.pitch, timestamp: pose.timestamp)
            }
        }
    }

    private func followInputAvailable() -> Bool {
        if ResourceExecutionContext.owner?.endpoint == NexArmRegistration.trackingOwner {
            return personTrackingEnabled && poseSession != nil
                && lastPersonAt.map { ProcessInfo.processInfo.systemUptime - $0 < 1 } == true
        }
        return true
    }
    private var controlRevision = UUID().uuidString
    private var manualRevision = UUID().uuidString
    private var pendingArmAction: NexArmManualAction? { didSet { publishConnectionFacts() } }
    private var settingsWorker: Task<Void, Never>? { didSet { publishConnectionFacts() } }
    private var settingsPlayback: Task<Void, any Error>?
    public var withMotorResources:
        (@Sendable (Set<Int>, @escaping @Sendable () async throws -> Void) async throws -> Void)?
    public var trackingAvailable: Bool {
        foreground && suspension == nil && state.controlReady && settingsWorker == nil && pendingArmAction == nil
            && !state.jogging
            && motion == nil && operation == nil && cleanup == nil
    }
    private var motionID: String?
    private var generation = UUID().uuidString
    private var foreground = true { didSet { publishConnectionFacts() } }
    private var observing = false
    private var scanRequests: [UUID: NexArmScanOwner] = [:]
    var activeScanRequests: Int { scanRequests.count }
    private var captureDeadline: ContinuousClock.Instant?
    private var discoveryError: (any Error)?
    private var wantsDiscovery: Bool { foreground && !scanRequests.isEmpty }
    private var discoveryVisible = false
    private var discovery: Task<Void, Never>?
    private var forgetRequested = false
    private var reconnectEnabled = false
    private var manualDisconnectPending = false
    private var recovery: Task<Void, Never>?
    private var suspension: Task<Void, Never>? { didSet { publishConnectionFacts() } }
    private var recoveryID = UUID().uuidString
    private var recoveryPending = false
    private var recoveryNeedsUser = false
    private var recoveryAttempts = 0
    private var recoveryStarted: ContinuousClock.Instant?
    private var recoveryCause = BluetoothRecoveryCause.resume
    private var connectionError: (any Error)?
    private var latestLinkSnapshot = NexArmBluetoothSnapshot() {
        didSet {
            defer { publishConnectionFacts() }
            state.transportIssue = BluetoothPresentation.currentIssue(latestLinkSnapshot)
            switch latestLinkSnapshot.power {
            case .poweredOn: state.availability = .available
            case .poweredOff: state.availability = .poweredOff
            case .unauthorized: state.availability = .denied
            case .unsupported: state.availability = .unsupported
            case .unknown, .resetting: state.availability = .unknown
            }
        }
    }

    public init(
        state: NexArmConnectionState, link: any NexArmBluetoothLink,
        makeDeviceRepository: @escaping @Sendable () throws -> any DeviceRepository
    ) {
        self.state = state
        self.link = link
        self.makeDeviceRepository = makeDeviceRepository
        state.onFactsChanged = { [weak self] in self?.publishConnectionFacts() }
    }

    func observation() async throws -> ArmConnectionFacts {
        try Task.checkCancellation()
        let value = latestLinkSnapshot
        let connected = value.phase == .connected
        let seconds = value.feedbackReceivedAt.map { instant in
            let age = instant.duration(to: .now).components
            return max(0, Double(age.seconds) + Double(age.attoseconds) / 1e18)
        }
        let positions = connected ? value.feedbackPacket?.observedMotorPositions : nil
        return .init(
            connected: connected,
            controlAvailable: connected && trackingAvailable && controller != nil && !value.queriesQuarantined
                && value.feedbackHealthy,
            phase: state.phase.rawValue, nativePhase: value.phase.rawValue, power: value.power.rawValue,
            scanning: value.scanning, revision: value.revision, nativeFault: value.failure != nil,
            positionsCounts: positions, feedbackAgeSeconds: seconds,
            feedbackFresh: connected && positions != nil && seconds.map { $0 <= 2 } == true,
            trackingTargetCounts: tracking.goal.map { [$0.base, $0.pitch] }, jogging: state.jogging,
            tracking: tracking.isFollowing, foreground: foreground, cleanupPending: cleanup != nil,
            recovery: state.recoveryStage.rawValue, connectionID: value.connectionID,
            feedbackHealthy: value.feedbackReceivedAt == nil ? nil : value.feedbackHealthy,
            queriesQuarantined: value.queriesQuarantined,
            problem: state.recoveryStage == .failed
                ? "robotControlRequiresValidation"
                : connected && (positions == nil || seconds.map { $0 > 2 } == true)
                    ? "positionFeedbackUnavailable" : nil,
            motion: await controller?.observation())
    }
    public func shutdown() async throws {
        connectionFacts.finish()
        setForeground(false)
        disconnect(preserveReconnect: true)
        await waitUntilIdle()
        guard await link.status().phase == .disconnected else { throw NexArmShutdownFailure.disconnectUnconfirmed }
    }
    public func run() async {
        guard !observing else { return }
        observing = true
        defer { observing = false }
        do { try await restore() } catch {
            state.error = "Could not load device records: \(error.localizedDescription)"
        }
        scheduleReconnect()
        var listener: PlatformKit.StateSignalListener<NexArmBluetoothSnapshot>?
        do {
            let updates = try link.listenUpdates()
            listener = updates
            if let current = link.currentTelemetry { await apply(current) }
            for try await value in updates {
                if Task.isCancelled { break }
                await apply(value)
            }
        } catch {
            if !Task.isCancelled { state.error = "Bluetooth observation failed: \(error.localizedDescription)" }
        }
        await listener?.cancel()
        await listener?.join()
        disconnect(preserveReconnect: true)
        await waitUntilIdle()
    }
    private func restore() async throws {
        if records != nil { return }
        let records = try makeDeviceRepository()
        if let record = try await records.selectedDevice() {
            state.remembered = .init(id: record.id, name: record.name)
            reconnectEnabled = record.reconnect
        }
        self.records = records
    }
    private func remember(_ device: NexArmDeviceReference?) async throws {
        try await restore()
        guard let records else { throw RecordStorageError.missingRecord }
        try await records.selectDevice(device?.id, reconnect: device != nil && reconnectEnabled)
        state.remembered = device
    }
    private func apply(_ value: NexArmBluetoothSnapshot) async {

        let mappingGeneration = generation
        if value.revision != 0, value.revision <= latestLinkSnapshot.revision { return }
        let previousPower = latestLinkSnapshot.power
        let feedbackChanged =
            value.feedbackPacket != latestLinkSnapshot.feedbackPacket
            || value.feedbackReceivedAt != latestLinkSnapshot.feedbackReceivedAt
        latestLinkSnapshot = value
        if feedbackChanged, let packet = value.feedbackPacket, let controller {
            let token = generation
            Task { @MainActor in
                do {
                    let sample = try await controller.receivePassiveFeedback(packet)
                    guard token == generation else { return }
                    updateTelemetry(sample, receivedAt: value.feedbackReceivedAt)
                } catch {
                    guard token == generation else { return }
                    // Native packet faults are diagnosed by the SDK; conversion failure is not a link fault.
                    return
                }
            }
        }
        state.scanning = false
        do {
            if discoveryVisible && (state.phase == .idle || state.phase == .failed) {
                state.scanning = value.scanning
                let nearby = try await mapDevices(value)
                guard mappingGeneration == generation, latestLinkSnapshot.revision == value.revision else { return }
                state.nearby = nearby
            } else {
                state.nearby = []
            }
            if let selected = value.selected {
                let id = try await makeDeviceRepository().device(nativeID: selected.id, name: selected.name)
                guard mappingGeneration == generation, latestLinkSnapshot.revision == value.revision else { return }
                if state.selected?.id == id {
                    state.selected = .init(
                        id: id, name: BluetoothPresentation.deviceName(selected.name) ?? "Unnamed device")
                }
            }
        } catch {
            guard mappingGeneration == generation else { return }
            state.error = error.localizedDescription
            state.nearby = []
        }
        if discoveryVisible && value.discoveryLimitReached { state.notice = "Move closer to the arm and scan again." }
        if controller != nil, operation == nil, cleanup == nil {
            if value.phase == .disconnecting || value.phase == .disconnected || value.queriesQuarantined {
                requestRecovery(cause(for: value), snapshot: value)
            }
        }
        if value.power != .poweredOn, previousPower == .poweredOn, reconnectEnabled,
            recovery == nil, cleanup == nil
        {
            requestRecovery(.power, snapshot: value)
        }
        if value.power == .poweredOn, previousPower != .poweredOn, recoveryPending,
            foreground, reconnectEnabled, recovery == nil, cleanup == nil
        {
            requestRecovery(recoveryCause, snapshot: value)
        }
    }
    /// Mirror native admission before a callable endpoint reports acceptance; UI protocol methods remain unchanged.
    public func validateControlAdmission(_ request: DeviceControlRequest) throws {
        switch request.operation {
        case .scan:
            guard foreground else { throw NexArmExecutionError.background }
            guard !state.recoveryStage.busy, operation == nil, cleanup == nil, state.phase != .connected else {
                throw NexArmExecutionError.busy
            }
        case .connect, .reconnect:
            guard foreground else { throw NexArmExecutionError.background }
            guard recovery == nil, cleanup == nil, operation == nil, controller == nil else {
                throw NexArmExecutionError.busy
            }
            guard let id = request.id, BusinessRecordID(rawValue: id)?.kind == .device,
                state.nearby.contains(where: { $0.id == id }) || state.remembered?.id == id || state.selected?.id == id
            else { throw DeviceControlError.unavailable }
        case .preset:
            guard foreground else { throw NexArmExecutionError.background }
            guard suspension == nil, state.canControl else { throw NexArmExecutionError.controlNotReady }
        case .motorVelocity:
            if request.value != 0 {
                guard foreground else { throw NexArmExecutionError.background }
                guard suspension == nil, state.canControl else { throw NexArmExecutionError.controlNotReady }
            }
        default: break
        }
    }
    private func mapDevices(_ value: NexArmBluetoothSnapshot) async throws -> [NexArmDeviceReference] {
        var nearby: [NexArmDeviceReference] = []
        for device in value.devices.sorted(by: BluetoothPresentation.discoveryOrder).prefix(32) {
            guard let name = BluetoothPresentation.deviceName(device.name) else { continue }
            let id = try await makeDeviceRepository().device(nativeID: device.id, name: name)
            nearby.append(.init(id: id, name: name))
        }
        return nearby
    }

    func beginScan(owner: NexArmScanOwner) throws -> UUID {
        try Task.checkCancellation()
        try validateControlAdmission(.init(operation: .scan))
        guard scanRequests.count < 16 else { throw NexArmExecutionError.busy }
        let id = UUID()
        let alreadyScanning = wantsDiscovery
        scanRequests[id] = owner
        if !alreadyScanning { beginDiscovery() }
        return id
    }

    func scanDevices(owner: NexArmScanOwner) async throws -> [NexArmDeviceReference] {
        let id = try beginScan(owner: owner)
        do {
            let nearby = try await collectScan(id)
            await releaseScan(id)
            try Task.checkCancellation()
            return nearby
        } catch {
            await releaseScan(id)
            throw error
        }
    }

    private func releaseScan(_ id: UUID) async {
        if scanRequests.removeValue(forKey: id) != nil && !wantsDiscovery {
            applyDiscoveryIntent()
            await discovery?.value
        }
    }

    private func collectScan(_ id: UUID) async throws -> [NexArmDeviceReference] {
        await discovery?.value
        let clock = ContinuousClock()
        let readyDeadline = clock.now.advanced(by: .seconds(8))
        while true {
            try Task.checkCancellation()
            guard scanRequests[id] != nil else { throw CancellationError() }
            if let discoveryError { throw discoveryError }
            let value = await link.status()
            guard scanRequests[id] != nil else { throw CancellationError() }
            switch value.power {
            case .poweredOff, .unsupported, .unauthorized: throw NexArmBluetoothError.unavailable
            case .unknown, .resetting, .poweredOn: break
            }
            if value.scanning, captureDeadline == nil { captureDeadline = clock.now.advanced(by: .seconds(3)) }
            if let captureDeadline, !value.scanning || clock.now >= captureDeadline {
                guard value.power == .poweredOn, value.phase == .disconnected else {
                    throw NexArmBluetoothError.unavailable
                }
                let nearby = try await mapDevices(value)
                try Task.checkCancellation()
                guard scanRequests[id] != nil else { throw CancellationError() }
                state.nearby = nearby
                return nearby
            }
            if captureDeadline == nil && clock.now >= readyDeadline { throw NexArmError.timeout }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func stopScan(owner: NexArmScanOwner) {
        guard scanRequests.values.contains(owner) else { return }
        scanRequests = scanRequests.filter { $0.value != owner }
        if !wantsDiscovery { applyDiscoveryIntent() }
    }

    private func interruptDiscovery() {
        scanRequests.removeAll()
        applyDiscoveryIntent()
    }

    private func beginDiscovery() {
        captureDeadline = nil
        discoveryError = nil
        state.error = nil
        state.notice = nil
        discoveryVisible = true
        applyDiscoveryIntent()
    }
    private func applyDiscoveryIntent() {
        guard discovery == nil else { return }
        discovery = Task {
            defer { discovery = nil }
            while true {
                let wanted = wantsDiscovery
                do {
                    if wanted { try await link.scan() } else { await link.stopScan() }
                } catch {
                    discoveryError = error
                    state.error = Self.message(error)
                }
                if wanted == wantsDiscovery { return }
            }
        }
    }
    public func connect(_ id: String) {
        guard recovery == nil, cleanup == nil else {
            state.error = "Wait for recovery to finish or disconnect first."
            return
        }
        resetRecoveryBudget()
        recoveryCause = .manual
        state.recoveryStage = .idle
        connect(id, automatically: false)
    }
    private func connect(_ id: String, automatically: Bool) {
        guard foreground, operation == nil, cleanup == nil, controller == nil else {
            state.error = "A connection operation is already in progress."
            return
        }
        guard
            let device = state.nearby.first(where: { $0.id == id })
                ?? (state.remembered?.id == id ? state.remembered : nil)
                ?? (state.selected?.id == id ? state.selected : nil)
        else {
            state.error = "The device is no longer in the list. Scan again."
            return
        }
        interruptDiscovery()
        discoveryVisible = false
        discardPersonTarget()
        generation = UUID().uuidString
        let token = generation
        connectionError = nil
        if !automatically { reconnectEnabled = false }
        state.selected = device
        state.nearby = []
        state.scanning = false
        state.joints = []
        jog.planner = nil
        state.pose = []
        state.sampledAt = nil
        state.phase = .connecting
        state.error = nil
        state.notice = nil
        operation = Task {
            defer { operation = nil }
            do {
                await discovery?.value
                try Task.checkCancellation()
                try await restore()
                if !automatically { reconnectEnabled = false }
                try Task.checkCancellation()
                let nativeID = try await makeDeviceRepository().nativeDevice(id)
                try await link.connect(nativeID)
                await link.clearDiscovery()
                try Task.checkCancellation()
                guard foreground, token == generation else { throw CancellationError() }
                latestLinkSnapshot = await link.status()
                guard foreground, token == generation else { throw CancellationError() }
                let candidate = NexArmActionController(link: link, compatibilityPolicy: .passiveBLE)
                controller = candidate
                reconnectEnabled = true
                try await remember(device)
                try Task.checkCancellation()
                guard foreground, token == generation else { throw CancellationError() }
                state.phase = .connected
                state.notice = "Connected and listening for arm feedback"
                resetRecoveryBudget()
            } catch {
                guard token == generation else { return }
                let failed = await link.status()
                guard token == generation else { return }
                connectionError = error
                latestLinkSnapshot = failed
                state.error = failed.failure.map(BluetoothPresentation.failure) ?? state.error ?? Self.message(error)
                state.phase = failed.phase == .connected ? .connected : .failed
                if !automatically, !(error is CancellationError) {
                    // Explicit device selection authorizes bounded recovery; no motion is replayed.
                    reconnectEnabled = true
                    requestRecovery(
                        cause(for: failed, fallback: .transport), snapshot: failed,
                        retry: BluetoothRecoveryPolicy.canRetry(error, snapshot: failed))
                }
            }
        }
    }

    public func disconnect() { disconnect(preserveReconnect: false) }
    private func disconnect(preserveReconnect: Bool, cancelRecovery: Bool = true) {
        if cancelRecovery {
            recoveryID = UUID().uuidString
            recovery?.cancel()
            recovery = nil
            recoveryPending = preserveReconnect && reconnectEnabled
            if preserveReconnect && recoveryNeedsUser {
                state.recoveryStage = .failed
            } else {
                state.recoveryStage = preserveReconnect && !foreground ? .suspended : .idle
            }
        }
        stopMotorControl()
        pendingArmAction = nil
        settingsWorker?.cancel()
        liveTask?.cancel()
        controlRevision = UUID().uuidString
        if !preserveReconnect {
            recoveryPending = false
            reconnectEnabled = false
            manualDisconnectPending = true
        }
        interruptDiscovery()
        discoveryVisible = false
        guard cleanup == nil else { return }
        discardPersonTarget()
        generation = UUID().uuidString  // Immediately fence in-flight connection setup.
        controller = nil
        state.joints = []
        jog.planner = nil
        state.pose = []
        state.sampledAt = nil
        operation?.cancel()
        // Closing the native session fails its in-flight Action naturally; recovery does not cancel it.
        let pending = operation
        let streaming = liveTask
        let settings = settingsWorker
        state.phase = .disconnecting
        cleanup = Task {
            defer { cleanup = nil }
            await link.disconnect()
            await pending?.value
            await streaming?.value
            // A fenced aim owner intentionally avoids publishing state; release its completed task here.
            liveTask = nil
            await settings?.value
            await link.disconnect()
            await link.clearDiscovery()
            state.nearby = []
            state.scanning = false
            let closed = await link.status()
            latestLinkSnapshot = closed
            state.phase =
                state.recoveryStage == .failed ? .failed : (closed.phase == .disconnected ? .idle : .disconnecting)
            if let failure = closed.failure { state.error = BluetoothPresentation.failure(failure) }
            state.jogging = false
            tracking.isFollowing = false
            tracking.command.reset()
            if manualDisconnectPending {
                reconnectEnabled = false
                if !forgetRequested {
                    do { try await remember(state.remembered) } catch { state.error = error.localizedDescription }
                }
                manualDisconnectPending = false
            }
            if forgetRequested {
                forgetRequested = false
                do {
                    try await link.forgetDevice()
                    try await remember(nil)
                    state.selected = nil
                    state.nearby = []
                    state.scanning = false
                    state.error = nil
                    state.notice = nil
                    recoveryPending = false
                } catch { state.error = "Could not remove device records: \(error.localizedDescription)" }
            }
        }
    }
    public func forget() {
        forgetRequested = true
        state.nearby = []
        state.error = nil
        state.notice = nil
        disconnect()
    }
    public func setForeground(_ active: Bool) {
        guard foreground != active else { return }
        foreground = active
        if !active {
            // Stop software effects independently of healthy native connection ownership.
            motion?.cancel()
            if controller != nil, state.phase == .connected, operation == nil, cleanup == nil {
                suspendControl()
            } else {
                disconnect(preserveReconnect: true)
            }
        } else {
            resetRecoveryBudget()
            scheduleReconnect()
        }
    }
    private func suspendControl() {
        // A foreground verification waiter is not a failed native connection. Cancel it
        // without tearing down the healthy link when another background event arrives.
        recoveryID = UUID().uuidString
        recovery?.cancel()
        recovery = nil
        recoveryPending = false
        state.recoveryStage = .idle
        interruptDiscovery()
        discoveryVisible = false
        stopMotorControl()
        settingsWorker?.cancel()
        liveTask?.cancel()
        controlRevision = UUID().uuidString
        guard suspension == nil else { return }
        let token = generation
        let movement = motion
        let streaming = liveTask
        let settings = settingsWorker
        suspension = Task {
            defer { suspension = nil }
            if let movement { _ = await movement.result }
            await streaming?.value
            await settings?.value
            // The invocation owning motion must also retire its result/report scope.
            while motion != nil { await Task.yield() }
            guard token == generation else { return }
            liveTask = nil
            state.jogging = false
            tracking.isFollowing = false
            jog.planner = nil
            tracking.command.reset()
        }
    }
    private func scheduleReconnect() {
        guard foreground, !recoveryNeedsUser, recovery == nil else { return }
        let identity = recoveryID
        recovery = Task { [self] in
            do { try await restore() } catch {
                state.error = "Could not load device records: \(Self.message(error))"
            }
            await suspension?.value
            await cleanup?.value
            guard identity == recoveryID, !Task.isCancelled else { return }
            let native = await link.status()
            guard identity == recoveryID, !Task.isCancelled else { return }
            latestLinkSnapshot = native
            recovery = nil
            guard foreground, reconnectEnabled else { return }
            if controller != nil, state.phase == .connected, native.phase == .connected,
                native.power == .poweredOn, !native.queriesQuarantined
            {
                state.recoveryStage = .idle
                return
            }
            requestRecovery(.resume, snapshot: native)
        }
    }

    private func cause(
        for snapshot: NexArmBluetoothSnapshot, fallback: BluetoothRecoveryCause = .disconnected
    ) -> BluetoothRecoveryCause {
        if snapshot.failure == .sendBlocked { return .congestion }
        if case .requestInterrupted = snapshot.failure { return .interrupted }
        if case .protocolViolation = snapshot.failure { return .protocolFailure }
        if snapshot.queriesQuarantined { return .query }
        if case .responseTimeout = snapshot.failure { return .query }
        if snapshot.power != .poweredOn { return .power }
        return snapshot.failure == nil ? fallback : .transport
    }
    private func resetRecoveryBudget() {
        recoveryAttempts = 0
        recoveryNeedsUser = false
        recoveryPending = false
        recoveryStarted = nil
        state.recoveryAttempt = 0
    }
    public func reconnect(_ id: String) {
        guard foreground, recovery == nil else { return }
        guard
            let device = state.selected.flatMap({ $0.id == id ? $0 : nil })
                ?? state.remembered.flatMap({ $0.id == id ? $0 : nil })
                ?? state.nearby.first(where: { $0.id == id })
        else { return }
        state.selected = device
        reconnectEnabled = true
        resetRecoveryBudget()
        requestRecovery(.manual, snapshot: latestLinkSnapshot)
    }
    private func requestRecovery(
        _ cause: BluetoothRecoveryCause, snapshot: NexArmBluetoothSnapshot, retry: Bool = true
    ) {
        guard !manualDisconnectPending, !forgetRequested, !recoveryNeedsUser, reconnectEnabled,
            let device = state.selected ?? state.remembered
        else { return }
        latestLinkSnapshot = snapshot
        guard foreground else {
            recoveryPending = true
            return
        }
        if recovery != nil { return }
        recoveryStarted = recoveryStarted ?? .now
        recoveryCause = cause
        recoveryPending = false
        recoveryID = UUID().uuidString
        let identity = recoveryID
        state.recoveryDeviceID = device.id
        state.recoveryStage = .cleaning
        state.notice = cause.rawValue
        // Immediate fencing occurs before yielding to the cleanup task.
        disconnect(preserveReconnect: true, cancelRecovery: false)
        recovery = Task { [self] in
            let deadline = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: NexArmBluetoothRecoveryPolicy.episodeTimeout) } catch { return }
                guard let self, identity == self.recoveryID else { return }
                self.disconnect(preserveReconnect: true, cancelRecovery: false)
                self.recovery?.cancel()
                self.finishRecoveryFailure(NexArmBluetoothRecoveryError.episodeTimeout)
            }
            defer {
                deadline.cancel()
                if identity == recoveryID { recovery = nil }
            }
            await cleanup?.value
            guard identity == recoveryID, !Task.isCancelled else { return }
            let closed = await link.status()
            latestLinkSnapshot = closed
            guard closed.phase == .disconnected else {
                finishRecoveryFailure(NexArmBluetoothRecoveryError.disconnectUnconfirmed)
                return
            }
            guard retry else {
                finishRecoveryFailure(connectionError ?? NexArmBluetoothRecoveryError.notRetryable)
                return
            }
            while recoveryAttempts < NexArmBluetoothRecoveryPolicy.maximumAttempts {
                guard identity == recoveryID, !Task.isCancelled, foreground, reconnectEnabled else { return }
                var native = await link.status()
                if native.power == .unknown || native.power == .resetting {
                    do { try await link.scan() } catch {
                        state.error = Self.message(error)
                    }
                    for _ in 0..<20 {
                        if Task.isCancelled { return }
                        native = await link.status()
                        if native.power != .unknown && native.power != .resetting { break }
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    }
                    await link.stopScan()
                }
                guard identity == recoveryID, !Task.isCancelled else { return }
                if native.power == .unauthorized || native.power == .unsupported {
                    finishRecoveryFailure(NexArmBluetoothError.unavailable)
                    return
                }
                guard native.power == .poweredOn else {
                    recoveryPending = true
                    recoveryStarted = nil
                    state.recoveryStage = .waitingForBluetooth
                    state.notice = "Waiting for Bluetooth before reconnecting"
                    return
                }
                if let started = recoveryStarted,
                    ContinuousClock.now - started >= NexArmBluetoothRecoveryPolicy.episodeTimeout
                {
                    finishRecoveryFailure(NexArmBluetoothRecoveryError.episodeTimeout)
                    return
                }
                let attempt = recoveryAttempts + 1
                state.recoveryStage = .waiting
                state.notice = "Waiting to reconnect, attempt \(attempt)/3"
                do { try await Task.sleep(for: NexArmBluetoothRecoveryPolicy.delay(attempt: attempt)) } catch {
                    return
                }
                guard identity == recoveryID, !Task.isCancelled, foreground, reconnectEnabled else { return }
                recoveryAttempts = attempt
                state.recoveryAttempt = attempt
                state.recoveryStage = .connecting
                connect(device.id, automatically: true)
                await operation?.value
                guard identity == recoveryID, !Task.isCancelled else { return }
                native = await link.status()
                latestLinkSnapshot = native
                if controller != nil, state.phase == .connected, native.phase == .connected {
                    resetRecoveryBudget()
                    state.recoveryStage = .idle
                    state.error = nil
                    state.notice = "Bluetooth is connected again. Interrupted actions were not retried."
                    return
                }
                let failure = connectionError ?? NexArmError.disconnected
                let retry = BluetoothRecoveryPolicy.canRetry(failure, snapshot: native)
                state.recoveryStage = .cleaning
                state.notice = cause.rawValue
                disconnect(preserveReconnect: true, cancelRecovery: false)
                await cleanup?.value
                guard identity == recoveryID, !Task.isCancelled else { return }
                native = await link.status()
                latestLinkSnapshot = native
                guard native.phase == .disconnected else {
                    finishRecoveryFailure(NexArmBluetoothRecoveryError.disconnectUnconfirmed)
                    return
                }
                guard retry else {
                    finishRecoveryFailure(failure)
                    return
                }
            }
            finishRecoveryFailure(connectionError ?? NexArmError.disconnected)
        }
    }
    private func finishRecoveryFailure(_ error: any Error) {
        recoveryPending = false
        recoveryNeedsUser = true
        state.recoveryStage = .failed
        state.phase = .failed
        let description =
            error is NexArmBluetoothRecoveryError ? Self.message(error) : (state.error ?? Self.message(error))
        state.error = "Bluetooth recovery failed: \(description)"
        state.notice = "Check the device and reconnect."
    }
    public func waitUntilIdle() async {
        repeat {
            await discovery?.value
            await operation?.value
            await cleanup?.value
            await recovery?.value
            await suspension?.value
            await liveTask?.value
            await settingsWorker?.value
            await Task.yield()
        } while discovery != nil || operation != nil || cleanup != nil || recovery != nil
            || suspension != nil || liveTask != nil || settingsWorker != nil
    }
    private func updateTelemetry(_ sample: (joints: [Int], pose: [Int]), receivedAt: ContinuousClock.Instant? = nil) {
        state.joints = sample.joints
        if liveTask == nil { jog.planner = try? NexArmJogPlanner(positions: sample.joints) }
        state.pose = sample.pose
        let age = receivedAt.map { ContinuousClock.now - $0 } ?? .zero
        let seconds = Double(age.components.seconds) + Double(age.components.attoseconds) / 1e18
        state.sampledAt = Date(timeIntervalSinceNow: -seconds)
    }
    public func refreshDevice() async {
        guard foreground, state.phase == .connected, let controller else { return }
        let token = generation
        let snapshot = await link.status()
        guard token == generation else { return }
        guard let packet = snapshot.feedbackPacket else {
            state.notice = "Waiting for arm position feedback. Manual controls are available."
            return
        }
        do {
            let sample = try await controller.receivePassiveFeedback(packet)
            guard token == generation else { return }
            updateTelemetry(sample, receivedAt: snapshot.feedbackReceivedAt)
        } catch {
            guard token == generation else { return }
            // Read-only presentation refresh cannot initiate recovery or execution diagnostics.
            return
        }
    }
    public func tryAction(_ action: NexArmManualAction) {
        guard foreground, suspension == nil, state.canControl else {
            return
        }
        discardPersonTarget()
        manualRevision = UUID().uuidString
        jog.stop()
        tracking.clear()
        liveTask?.cancel()
        motion?.cancel()
        settingsPlayback?.cancel()
        pendingArmAction = action  // Capacity one; Settings explicitly replaces its previous request.
        guard settingsWorker == nil else { return }
        settingsWorker = Task {
            defer {
                discardPersonTarget()
                settingsWorker = nil
            }
            while let action = pendingArmAction {
                let intent = manualRevision
                pendingArmAction = nil
                await liveTask?.value
                await joinCancelledControl()
                if intent != manualRevision { continue }
                guard !Task.isCancelled, foreground, state.canControl, let controller else { return }
                let connectedGeneration = generation
                let origin = manualOrigin
                let reporter = manualFailureReporter
                let playback = Task {
                    let gesture: NexArmGesture?
                    switch action {
                    case .shakeBase: gesture = .baseSway
                    case .nod: gesture = .nod
                    case .shakeHead: gesture = .shakeHead
                    case .wave: gesture = .wave
                    case .tiltLeft: gesture = .tiltLeft
                    case .tiltRight: gesture = .tiltRight
                    case .lookAround: gesture = .lookAround
                    case .celebrate: gesture = .celebrate
                    case .dance: gesture = .dance
                    case .reset: gesture = nil
                    }
                    let plan = try await controller.manualPlan(gesture: gesture)
                    try Task.checkCancellation()
                    jog.planner = nil  // Jog takeover must seed from the executor's latest measured feedback.
                    try await controller.performPlan(plan, completion: NexArmFeedbackConfiguration())
                    let sample = await controller.latestState
                    try Task.checkCancellation()
                    guard foreground, generation == connectedGeneration, manualRevision == intent else {
                        throw CancellationError()
                    }
                    updateTelemetry(sample)
                    try jog.seed(sample.joints)
                }
                settingsPlayback = playback
                let result = await playback.result
                settingsPlayback = nil
                guard generation == connectedGeneration else { return }
                switch result {
                case .success: break
                case .failure(let error):
                    if pendingArmAction == nil, !Task.isCancelled, !(error is CancellationError) {
                        // Record this worker failure independently, then admit the next intent.
                        await reportManualFailure(error, workerID: intent, origin: origin, reporter: reporter)
                        continue
                    }
                }
            }
        }
    }
    /// Join cancelled software owners only, never wait for physical movement or fresh pose feedback.
    private func joinCancelledControl() async {
        if let query = operation {
            do {
                // Retire a pending read before cancelling its owner: cancelling an on-wire query
                // directly would force the native SDK to disconnect its ambiguous reply stream.
                let session = try await link.beginLiveControl()
                query.cancel()
                await query.value
                await link.endLiveControl(session)
            } catch {
                query.cancel()
                await query.value
                // Explicit takeover ignores prior owner's execution errors.
            }
        }
        if let movement = motion { _ = await movement.result }
        while motion != nil || operation != nil, !Task.isCancelled { await Task.yield() }
    }
    public func setMotorVelocity(id: Int, value: Double) {
        guard NexArmDeviceLimits.motorIDs.contains(id), value.isFinite else { return }
        if value == 0 {
            discardPersonTarget()
            jog.inputs[id - 1] = 0
            return
        }
        guard foreground, suspension == nil, state.canControl else {
            return
        }
        cancelTestSequence()
        pendingArmAction = nil
        tracking.goal = nil
        if tracking.isFollowing {
            liveTask?.cancel()
        } else {
            tracking.command.reset()
        }
        jog.inputs[id - 1] = min(1, max(-1, value))
        startLiveControl()
    }
    private func cancelTestSequence() {
        manualRevision = UUID().uuidString
        pendingArmAction = nil
        settingsPlayback?.cancel()
    }
    public func stopMotorControl() {
        discardPersonTarget()
        jog.stop()
        tracking.goal = nil
        cancelTestSequence()
    }
    private func startLiveControl() {
        guard liveTask == nil, let controller else { return }
        controlRevision = UUID().uuidString
        let revision = controlRevision
        let connectedGeneration = generation
        motion?.cancel()
        state.jogging = true
        let origin = manualOrigin
        let reporter = manualFailureReporter
        liveTask = Task {
            var failed = false
            let operation: @Sendable () async -> Void = { @MainActor [self] in
                var session: String?
                var nextMotorIndex = 0
                do {
                    if let playback = settingsPlayback { _ = await playback.result }
                    await joinCancelledControl()
                    try Task.checkCancellation()
                    let token = try await link.beginLiveControl()
                    session = token
                    if jog.planner == nil {
                        jog.planner = try NexArmJogPlanner(
                            positions: await controller.cachedJoints.count == 6
                                ? controller.cachedJoints : NexArmGesture.referenceHomeJoints)
                    }
                    var lastTick = ContinuousClock.now.advanced(by: .milliseconds(-30))
                    while true {
                        let tickStart = ContinuousClock.now
                        let duration = tickStart - lastTick
                        let elapsed =
                            Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
                        lastTick = tickStart
                        try Task.checkCancellation()
                        guard foreground, generation == connectedGeneration, state.canControl else {
                            throw CancellationError()
                        }
                        do {
                            let startIndex = nextMotorIndex
                            for offset in 0..<6 {
                                let index = (startIndex + offset) % 6
                                try Task.checkCancellation()
                                if abs(jog.inputs[index]) <= 0.04 {
                                    jog.planner?.stop(id: index + 1)
                                    continue
                                }
                                guard
                                    let proposed = try jog.planner?.proposal(
                                        id: index + 1,
                                        deflection: jog.inputs[index], elapsed: elapsed)
                                else { continue }
                                guard let packet = proposed.packet else {
                                    jog.planner?.accept(proposed)
                                    continue
                                }
                                if try await link.sendLive(packet, session: token) {
                                    jog.planner?.accept(proposed)
                                    nextMotorIndex = (index + 1) % 6
                                } else {
                                    nextMotorIndex = index
                                    break
                                }
                            }
                        }
                        for index in 0..<6 where abs(jog.inputs[index]) <= 0.04 {
                            jog.planner?.stop(id: index + 1)
                        }
                        if !jog.hasInput
                            && motion == nil
                        {
                            break
                        }
                        try await Task.sleep(
                            until: tickStart.advanced(by: NexArmDeviceLimits.minimumBLEWriteInterval),
                            clock: .continuous)
                    }
                } catch {
                    failed = !(error is CancellationError)
                    if failed {
                        await reportManualFailure(error, workerID: revision, origin: origin, reporter: reporter)
                    }
                }
                if let session { await link.endLiveControl(session) }
            }
            // Settings bypasses Agent resource arbitration; native admission remains shared.
            await operation()
            if revision == controlRevision {
                if failed {
                    jog.stop()
                    if pendingArmAction == nil { cancelTestSequence() }
                }
                state.jogging = false
                liveTask = nil
                if !failed && foreground && generation == connectedGeneration && state.controlReady
                    && jog.hasInput
                {
                    startLiveControl()
                }
            }
        }
    }
    /// Conversation/channel admission retains completion-based execution.
    public func shakeBase(cycles: Int, recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in })
        async throws
    {
        guard (1...3).contains(cycles) else { throw NexArmError.invalidMotion }
        try await runMotion(motors: Set(1...5), recordReport: recordReport) {
            try await $0.performGesture(.baseSway, repetitions: cycles)
        }
    }
    public func stopActions() async {
        pendingArmAction = nil
        settingsWorker?.cancel()
        settingsPlayback?.cancel()
        motion?.cancel()
        liveTask?.cancel()
        if let movement = motion { _ = await movement.result }
        await liveTask?.value
    }
    /// Agent execution cleanup joins its motion and aim while Settings playback and jog keep their own lifetime.
    public func stopAgentActions() async {
        discardPersonTarget()
        motion?.cancel()
        let aim = tracking.isFollowing ? liveTask : nil
        if aim != nil {
            tracking.goal = nil
            aim?.cancel()
        } else {
            tracking.command.reset()
        }
        if let movement = motion { _ = await movement.result }
        await aim?.value
    }
    public func resetArm(
        speed: Int = NexArmDeviceLimits.defaultSpeed, acceleration: Int = NexArmDeviceLimits.defaultAcceleration,
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in }
    ) async throws {
        try await runMotion(recordReport: recordReport) {
            try await $0.resetPosition(speed: speed, acceleration: acceleration)
        }
    }
    public func performGesture(
        _ gesture: NexArmGesture, repetitions: Int, speed: Int = NexArmDeviceLimits.defaultSpeed,
        acceleration: Int = NexArmDeviceLimits.defaultAcceleration,
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in }
    )
        async throws
    {
        try await runMotion(motors: gesture.lockedMotors, recordReport: recordReport) {
            try await $0.performGesture(gesture, repetitions: repetitions, speed: speed, acceleration: acceleration)
        }
    }
    /// Keeps only the latest aim. Tracking writes finite position goals and does not wait for arrival.
    public func aim(
        base: Double, pitch: Double, origin: NexArmControlOrigin? = nil,
        failed: @escaping @Sendable (NexArmControlFailure) async -> Void = { _ in }
    ) async throws {
        try Task.checkCancellation()
        guard foreground else { throw NexArmExecutionError.background }
        guard suspension == nil, motion == nil, operation == nil, cleanup == nil, settingsWorker == nil,
            pendingArmAction == nil
        else {
            throw NexArmExecutionError.busy
        }
        guard !jog.hasInput else { throw NexArmExecutionError.busy }
        guard state.phase == .connected, let controller else { throw NexArmExecutionError.disconnected }
        guard state.controlReady else {
            throw NexArmExecutionError.controlNotReady
        }
        guard liveTask == nil || tracking.isFollowing else { throw NexArmExecutionError.busy }
        if tracking.isFollowing,
            (personFollowRevision == controlRevision)
                != (ResourceExecutionContext.owner?.endpoint == NexArmRegistration.trackingOwner)
        {
            throw NexArmExecutionError.busy
        }
        let positions = try NexArmJointCommand.positions(base: base, pitch: pitch)
        tracking.goal = NexArmTrackingSession.Goal(base: positions[0], pitch: positions[3])
        guard !tracking.isFollowing else { return }
        let startup = startAimFollow(controller, origin: origin, failed: failed)
        let worker = liveTask
        try await withTaskCancellationHandler {
            var iterator = startup.makeAsyncIterator()
            guard try await iterator.next() != nil else { throw CancellationError() }
            try Task.checkCancellation()
        } onCancel: {
            worker?.cancel()
        }
    }
    /// Polls the latest finite pan/tilt position target. The first admitted command also levels motors 2/3.
    /// Later commands address only motors 1/4; quiet targets end the session without further motion writes.
    private func startAimFollow(
        _ controller: NexArmActionController, origin: NexArmControlOrigin?,
        failed reportFailure: @escaping @Sendable (NexArmControlFailure) async -> Void
    ) -> AsyncThrowingStream<Void, any Error> {
        let startup = AsyncThrowingStream<Void, any Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        guard liveTask == nil else {
            startup.continuation.finish(throwing: NexArmExecutionError.busy)
            return startup.stream
        }
        controlRevision = UUID().uuidString
        let revision = controlRevision
        let connectedGeneration = generation
        personFollowRevision =
            ResourceExecutionContext.owner?.endpoint == NexArmRegistration.trackingOwner ? revision : nil
        tracking.isFollowing = true
        liveTask = Task {
            var failed = false
            var settled: NexArmTrackingSession.Goal?
            var published = false
            defer { startup.continuation.finish() }
            let operation: @Sendable () async throws -> Void = { @MainActor [self] in
                var session: String?
                do {
                    if let movement = motion { _ = await movement.result }
                    try Task.checkCancellation()
                    guard followInputAvailable() else { throw CancellationError() }
                    try Task.checkCancellation()
                    try await validateAgentWriter(ResourceExecutionContext.held)
                    let token = try await link.beginLiveControl()
                    session = token
                    let joints = await controller.cachedJoints
                    if joints.count == 6 {
                        try tracking.command.seed(base: joints[0], pitch: joints[3])
                    } else {
                        try tracking.command.seed(
                            base: NexArmJointCommand.armHome[0], pitch: NexArmJointCommand.armHome[3])
                    }
                    try Task.checkCancellation()
                    guard foreground, generation == connectedGeneration, revision == controlRevision,
                        state.controlReady
                    else { throw CancellationError() }
                    startup.continuation.yield(())
                    startup.continuation.finish()
                    published = true
                    var idleSince: ContinuousClock.Instant?
                    var polled: NexArmTrackingSession.Goal?
                    while true {
                        let tickStart = ContinuousClock.now
                        try Task.checkCancellation()
                        guard followInputAvailable() else { throw CancellationError() }
                        try Task.checkCancellation()
                        guard foreground, generation == connectedGeneration, state.controlReady, tracking.goal != nil
                        else {
                            throw CancellationError()
                        }
                        guard let goal = tracking.goal else { break }
                        if goal != polled {
                            idleSince = nil
                            polled = goal
                        }
                        if let command = try tracking.command.command(
                            base: goal.base, pitch: goal.pitch, at: tickStart)
                        {
                            idleSince = nil
                            try await validateAgentWriter(ResourceExecutionContext.held)
                            if try await link.sendLive(command.packet, session: token) {
                                tracking.command.accept(command)
                            }
                        } else {
                            idleSince = idleSince ?? .now
                            if let idleSince, ContinuousClock.now - idleSince > .milliseconds(300) {
                                settled = tracking.goal
                                break
                            }
                        }
                        try await Task.sleep(
                            until: tickStart.advanced(by: NexArmDeviceLimits.positionUpdateInterval), clock: .continuous
                        )
                    }
                } catch {
                    failed = true
                    startup.continuation.finish(throwing: error)
                    if revision == controlRevision { tracking.isFollowing = false }
                    if published, !(error is CancellationError) {
                        await reportFailure(
                            .init(
                                workerID: revision, origin: origin,
                                code: ActionReport.code(for: error).rawValue, message: Self.message(error)))
                    }
                }
                if let session {
                    await link.endLiveControl(session)
                }
                tracking.command.reset()
            }
            do {
                if let withMotorResources {
                    try await withMotorResources([1, 2, 3, 4], operation)
                } else {
                    try await operation()
                }
            } catch {
                failed = true
                tracking.command.reset()
                startup.continuation.finish(throwing: error)
                if published, !(error is CancellationError) {
                    await reportFailure(
                        .init(
                            workerID: revision, origin: origin,
                            code: ActionReport.code(for: error).rawValue, message: Self.message(error)))
                }
            }
            // ResourceCoordinator.run has returned and released the old use before publishing idle/restarting.
            let restart =
                !failed && foreground && generation == connectedGeneration && revision == controlRevision
                && state.controlReady && tracking.goal != nil && tracking.goal != settled
            if revision == controlRevision {
                tracking.isFollowing = false
                liveTask = nil
                if failed { tracking.goal = nil }
                if restart {
                    _ = startAimFollow(controller, origin: origin, failed: reportFailure)
                } else if jog.hasInput {
                    startLiveControl()
                }
            }
        }
        return startup.stream
    }
    private func validateAgentWriter(_ resources: Set<ResourceID>) async throws {
        guard let permit = ResourceExecutionContext.permit else { return }
        do { try await permit.validate(resources) } catch {
            if error is CancellationError { throw error }
            throw NexArmExecutionError.resourceUnavailable(Self.message(error))
        }
    }
    private func runMotion(
        motors: Set<Int> = Set(1...5),
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void,
        perform: @escaping @Sendable (NexArmActionController) async throws -> Void
    ) async throws {
        let required = Set(motors.map { ResourceID(rawValue: "nexarm.motor.\($0)") })
        if required.isSubset(of: ResourceExecutionContext.held), ResourceExecutionContext.permit != nil {
            try await validateAgentWriter(required)
        } else if let withMotorResources {
            try await withMotorResources(motors) {
                try await self.runMotion(motors: motors, recordReport: recordReport, perform: perform)
            }
            return
        }
        try Task.checkCancellation()
        guard foreground else { throw NexArmExecutionError.background }
        guard suspension == nil, operation == nil, cleanup == nil, motion == nil, liveTask == nil,
            settingsWorker == nil,
            pendingArmAction == nil
        else {
            throw NexArmExecutionError.busy
        }
        tracking.command.reset()
        guard state.phase == .connected, let controller else { throw NexArmExecutionError.disconnected }
        guard state.controlReady else {
            throw NexArmExecutionError.controlNotReady
        }
        let token = UUID().uuidString
        let connectedGeneration = generation
        let revision = controlRevision
        discardPersonTarget()
        defer { discardPersonTarget() }
        motionID = token
        let task = Task {
            let resultRevision = await controller.motorResultRevision
            let outcome: Result<Void, any Error>
            do {
                try Task.checkCancellation()
                try await perform(controller)
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            // Each invocation owns its report sink; no shared "last result" can be overwritten.
            if await controller.motorResultRevision != resultRevision,
                let report = try Self.report(await controller.motorResults)
            {
                switch outcome {
                case .success: try await recordReport(report)
                case .failure(let error): try await recordReport(report.recordingFailure(error))
                }
            }
            try outcome.get()
        }
        motion = task
        defer {
            motion = nil
            motionID = nil
        }
        do {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { @MainActor [weak self] in
                    if self?.motionID == token { self?.motion?.cancel() }
                }
            }
            try Task.checkCancellation()
            guard connectedGeneration == generation, revision == controlRevision else { throw NexArmError.disconnected }
            let sample = await controller.latestState
            try Task.checkCancellation()
            guard connectedGeneration == generation, revision == controlRevision else { throw NexArmError.disconnected }
            updateTelemetry(sample)
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    private static func report(_ results: [NexArmMotorResult]) throws -> ActionReport? {
        guard !results.isEmpty else { return nil }
        return try ActionReport(
            entries: results.map { result in
                let code: ActionReport.Entry.Code?
                switch result.failure {
                case .targetNotReached: code = .targetNotReached
                case .timedOut: code = .timedOut
                case .feedbackLost: code = .feedbackLost
                case .disconnected: code = .disconnected
                case .sendingFailed: code = .sendingFailed
                case .admissionFailed: code = .admissionFailed
                case .feedbackFailed: code = .feedbackFailed
                case .cancelled: code = .cancelled
                case nil: code = nil
                }
                var details = ["motor": String(result.motor), "target": String(result.target)]
                if let observed = result.observed { details["observed"] = String(observed) }
                return .init(
                    path: "step.\(result.step).motor.\(result.motor)",
                    status: result.failure == .cancelled
                        ? (result.started ? .cancelled : .notStarted) : (result.failure == nil ? .succeeded : .failed),
                    code: code, details: details)
            })
    }
    public func moveMotor(
        id: Int, target: Int?, deltaDegrees: Double? = nil, speed: Int, acceleration: Int,
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in }
    ) async throws {
        guard target == nil || deltaDegrees == nil else { throw NexArmExecutionError.invalidArguments }
        let options = try NexArmMotorOptions(speed: speed, acceleration: acceleration)
        let completion = try NexArmFeedbackConfiguration()
        try await runMotion(motors: [id], recordReport: recordReport) { controller in
            if let deltaDegrees {
                try await controller.moveMotor(
                    id: id, deltaDegrees: deltaDegrees, options: options, completion: completion)
            } else if let target {
                try await controller.moveMotor(id: id, target: target, options: options, completion: completion)
            } else {
                try await controller.resetMotor(id: id, options: options, completion: completion)
            }
        }
    }
    private static func message(_ error: any Error) -> String {
        if let recovery = error as? NexArmBluetoothRecoveryError {
            return BluetoothRecoveryPresentation.message(recovery)
        }
        return ActionReport.description(for: error)
    }
}

public enum NexArmShutdownFailure: Error { case disconnectUnconfirmed }
