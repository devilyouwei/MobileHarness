import Foundation
import Synchronization

/// A synchronous fence shared by native owners; closing it never asserts physical completion.
public final class PlatformAdmission: Sendable {
    private let open = Mutex(false)
    private let failure: @Sendable (String, String, any Error) -> Void
    public init(onFailure: @escaping @Sendable (String, String, any Error) -> Void = { _, _, _ in }) {
        failure = onFailure
    }
    @discardableResult public func report(
        _ component: String, _ operation: String, _ error: any Error,
        fileID: String = #fileID, function: String = #function, line: UInt = #line
    ) -> PlatformFailure {
        let value = PlatformFailure(
            component: component, operation: operation, underlying: error,
            fileID: fileID, function: function, line: line)
        failure(value.component, value.operation, value)
        return value
    }
    public var isOpen: Bool { open.withLock { $0 } }
    public func check() throws { guard open.withLock({ $0 }) else { throw PlatformError.unavailable } }
    func setOpen(_ value: Bool) { open.withLock { $0 = value } }
}

/// App-owned native root. Construction/start have no permission or capture effects.
@MainActor
public final class PlatformContainer: NativeDeviceCapabilities {
    public let audio: AudioContainer
    public let vision: VisionContainer
    public let connectivity: ConnectivityContainer
    private let admission: PlatformAdmission
    private let systemState: NativeSystemCapabilities
    private let memoryWarnings: NativeMemoryWarnings
    private var rootFailure: PlatformFailure?
    private var started = false
    private var stopped = false
    private var cleanupJoined = false
    private var foregroundRevision = UUID()
    private var suspension: Task<Void, any Error>?
    private var shutdown: Task<Void, any Error>?
    public convenience init(
        makeConnectivity: @MainActor (PlatformAdmission) -> ConnectivityContainer = {
            ConnectivityContainer(admission: $0)
        },
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        onFailure: @escaping @Sendable (String, String, any Error) -> Void = { _, _, _ in }
    ) {
        self.init(
            makeConnectivity: makeConnectivity, now: now, timeZone: timeZone, memoryWarnings: NativeMemoryWarnings(),
            onFailure: onFailure)
    }
    init(
        makeConnectivity: @MainActor (PlatformAdmission) -> ConnectivityContainer,
        now: @escaping @Sendable () -> Date,
        timeZone: @escaping @Sendable () -> TimeZone,
        memoryWarnings: NativeMemoryWarnings,
        onFailure: @escaping @Sendable (String, String, any Error) -> Void
    ) {
        self.memoryWarnings = memoryWarnings
        let admission = PlatformAdmission(onFailure: onFailure)
        self.admission = admission
        systemState = NativeSystemCapabilities(now: now, timeZone: timeZone)
        audio = AudioContainer(admission: admission)
        vision = VisionContainer(admission: admission, audio: audio)
        connectivity = makeConnectivity(admission)
    }

    public var isAvailable: Bool { admission.isOpen }
    public func start() throws(PlatformFailure) {
        do {
            guard !stopped else { throw PlatformError.stopped }
            guard !started else { return }
            started = true
            memoryWarnings.start()
            startStateObservation()
            admission.setOpen(true)
        } catch {
            let failure = admission.report("root", "start", error)
            if failure.code == .cleanupFailed || failure.code == .executionFailed { rootFailure = failure }
            throw failure
        }
    }
    public func invalidate() {
        foregroundRevision = UUID()
        admission.setOpen(false)
        systemState.stop()
        audio.invalidateStateObservation()
        connectivity.invalidateStateObservation()
        guard suspension == nil else { return }
        suspension = Task { [audio, vision, connectivity] in
            var errors: [any Error] = []
            async let connections: Void = connectivity.stop()
            #if os(iOS)
                async let sound: Void = audio.stop()
                async let image: Void = vision.stop()
                do { try await sound } catch { errors.append(error) }
                await image
            #endif
            do { try await connections } catch { errors.append(error) }
            if let primary = errors.first {
                throw PlatformFailure(
                    component: "root", operation: "invalidate", underlying: primary,
                    cleanupErrors: Array(errors.dropFirst()), code: .cleanupFailed)
            }
        }
    }
    public func setForeground(_ active: Bool) async throws(PlatformFailure) {
        do {
            if !active { invalidate() }
            let revision = foregroundRevision
            try await suspension?.value
            if active {
                guard revision == foregroundRevision else { return }
                guard started, !stopped else { throw PlatformError.stopped }
                suspension = nil
                startStateObservation()
                admission.setOpen(true)
            }
        } catch {
            let failure = admission.report("root", "setForeground", error)
            if failure.code == .cleanupFailed || failure.code == .executionFailed { rootFailure = failure }
            throw failure
        }
    }
    public func stop() async throws(PlatformFailure) {
        do {
            if let shutdown { return try await shutdown.value }
            stopped = true
            memoryWarnings.stop()
            invalidate()
            let suspension = suspension
            let task = Task { if let suspension { try await suspension.value } }
            shutdown = task
            try await task.value
            cleanupJoined = true
        } catch {
            let failure = admission.report("root", "stop", error)
            if failure.code == .cleanupFailed || failure.code == .executionFailed { rootFailure = failure }
            throw failure
        }
    }
    private func startStateObservation() {
        systemState.start()
        audio.startStateObservation()
        connectivity.startStateObservation()
        audio.readMicrophoneAuthorization = { NativeAudioState.microphoneAuthorization }
        vision.readAuthorization = { NativeVisionAuthorization.snapshot() }
        connectivity.readBluetoothAuthorization = { NativeNetworkState.bluetoothAuthorization }
    }
    /// Observe system warnings for the root lifetime, including background execution.
    public func listenMemoryWarnings() throws -> StateSignalListener<MemoryWarning> {
        do {
            return try memoryWarnings.listen()
        } catch {
            admission.report("system", "listenMemoryWarnings", error)
            throw error
        }
    }

    public func readClock() throws -> NativeClockReading {
        try admission.check()
        return try systemState.clock()
    }
    public func readBattery() throws -> NativeBatteryReading {
        try admission.check()
        return systemState.battery()
    }
    public func readThermalPressure() throws -> String {
        try admission.check()
        return systemState.thermalPressure()
    }
    public func readLocale() throws -> NativeLocaleReading {
        try admission.check()
        return systemState.locale()
    }
    public func readNetworkPath() throws -> NativeNetworkPath {
        try admission.check()
        return connectivity.networkPath()
    }
    public func readAudioRoute() throws -> NativeAudioRoute {
        try admission.check()
        return audio.currentRoute()
    }
    public func readAccessibility() throws -> NativeAccessibilityReading {
        try admission.check()
        return systemState.accessibility()
    }
    public func readPermissions() throws -> NativePermissionReading {
        try admission.check()
        let vision = NativeVisionAuthorization.snapshot()
        return .init(
            camera: vision["camera"] ?? "unknown", photosAddOnly: vision["photosAddOnly"] ?? "unknown",
            photosReadWrite: vision["photosReadWrite"] ?? "unknown",
            microphone: NativeAudioState.microphoneAuthorization,
            bluetooth: NativeNetworkState.bluetoothAuthorization)
    }
    public var isStarted: Bool { started }
    public var isStopped: Bool { stopped }
    public var hasJoinedCleanup: Bool { cleanupJoined }
    public var lastFailure: PlatformFailure? { rootFailure }
}
