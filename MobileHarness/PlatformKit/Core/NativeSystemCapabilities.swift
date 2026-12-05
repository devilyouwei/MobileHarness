import Foundation

#if os(iOS)
    import UIKit
#endif

/// Narrow native device operations. No context tree, source selector or serialization is exposed.
@MainActor public protocol NativeDeviceCapabilities: Sendable {
    func readClock() throws -> NativeClockReading
    func readBattery() throws -> NativeBatteryReading
    func readThermalPressure() throws -> String
    func readLocale() throws -> NativeLocaleReading
    func readNetworkPath() throws -> NativeNetworkPath
    func readPermissions() throws -> NativePermissionReading
    func readAudioRoute() throws -> NativeAudioRoute
    func readAccessibility() throws -> NativeAccessibilityReading
}

public enum NativeClockError: Error, Equatable, Sendable { case invalidTimestamp }

public struct NativeClockReading: Sendable {
    public let date: Date
    public let timeZone: TimeZone
    public init(date: Date, timeZone: TimeZone) {
        self.date = date
        self.timeZone = timeZone
    }
}

public struct NativeBatteryReading: Sendable {
    public let level: Double?
    public let condition: String
    public let lowPowerMode: Bool
    public init(level: Double?, condition: String, lowPowerMode: Bool) {
        self.level = level
        self.condition = condition
        self.lowPowerMode = lowPowerMode
    }
}

public struct NativeLocaleReading: Sendable {
    public let identifier: String
    public let preferredLanguages: [String]
    public let region: String?
    public init(identifier: String, preferredLanguages: [String], region: String?) {
        self.identifier = identifier
        self.preferredLanguages = preferredLanguages
        self.region = region
    }
}

public struct NativeNetworkPath: Sendable {
    public let status: String
    public let interfaces: [String]
    public let expensive: Bool?
    public let constrained: Bool?
    public let observedAt: Date?
    public init(status: String, interfaces: [String], expensive: Bool?, constrained: Bool?, observedAt: Date?) {
        self.status = status
        self.interfaces = interfaces
        self.expensive = expensive
        self.constrained = constrained
        self.observedAt = observedAt
    }
}

public struct NativePermissionReading: Sendable {
    public let camera: String
    public let photosAddOnly: String
    public let photosReadWrite: String
    public let microphone: String
    public let bluetooth: String
    public init(camera: String, photosAddOnly: String, photosReadWrite: String, microphone: String, bluetooth: String) {
        self.camera = camera
        self.photosAddOnly = photosAddOnly
        self.photosReadWrite = photosReadWrite
        self.microphone = microphone
        self.bluetooth = bluetooth
    }
}

public struct NativeAudioRoute: Sendable {
    public let inputs: [String]
    public let outputs: [String]
    public let inputMuted: Bool?
    public let interrupted: Bool?
    public init(inputs: [String], outputs: [String], inputMuted: Bool?, interrupted: Bool?) {
        self.inputs = inputs
        self.outputs = outputs
        self.inputMuted = inputMuted
        self.interrupted = interrupted
    }
}

public struct NativeAccessibilityReading: Sendable {
    public let voiceOver: Bool?
    public let reduceMotion: Bool?
    public let closedCaptions: Bool?
    public let monoAudio: Bool?
    public init(voiceOver: Bool?, reduceMotion: Bool?, closedCaptions: Bool?, monoAudio: Bool?) {
        self.voiceOver = voiceOver
        self.reduceMotion = reduceMotion
        self.closedCaptions = closedCaptions
        self.monoAudio = monoAudio
    }
}

@MainActor final class NativeSystemCapabilities {
    private let now: @Sendable () -> Date
    private let timeZone: @Sendable () -> TimeZone
    #if os(iOS)
        private var previousBatteryMonitoring: Bool?
    #endif
    init(now: @escaping @Sendable () -> Date, timeZone: @escaping @Sendable () -> TimeZone) {
        self.now = now
        self.timeZone = timeZone
    }
    func start() {
        #if os(iOS)
            guard previousBatteryMonitoring == nil else { return }
            previousBatteryMonitoring = UIDevice.current.isBatteryMonitoringEnabled
            UIDevice.current.isBatteryMonitoringEnabled = true
        #endif
    }
    func stop() {
        #if os(iOS)
            if let previousBatteryMonitoring {
                UIDevice.current.isBatteryMonitoringEnabled = previousBatteryMonitoring
                self.previousBatteryMonitoring = nil
            }
        #endif
    }
    func clock() throws -> NativeClockReading {
        let date = now()
        guard date.timeIntervalSince1970.isFinite else { throw NativeClockError.invalidTimestamp }
        return .init(date: date, timeZone: timeZone())
    }
    func battery() -> NativeBatteryReading {
        #if os(iOS)
            let device = UIDevice.current
            let native = device.batteryLevel
            let level = native.isFinite && (0...1).contains(native) ? Double(native) : nil
            let condition: String
            switch device.batteryState {
            case .unknown: condition = "unknown"
            case .unplugged: condition = "unplugged"
            case .charging: condition = "charging"
            case .full: condition = "full"
            @unknown default: condition = "unknown"
            }
        #else
            let level: Double? = nil
            let condition = "unknown"
        #endif
        return .init(level: level, condition: condition, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    func thermalPressure() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
    func locale() -> NativeLocaleReading {
        .init(
            identifier: Locale.current.identifier, preferredLanguages: Locale.preferredLanguages,
            region: Locale.current.region?.identifier)
    }
    func accessibility() -> NativeAccessibilityReading {
        #if os(iOS)
            return .init(
                voiceOver: UIAccessibility.isVoiceOverRunning,
                reduceMotion: UIAccessibility.isReduceMotionEnabled,
                closedCaptions: UIAccessibility.isClosedCaptioningEnabled,
                monoAudio: UIAccessibility.isMonoAudioEnabled)
        #else
            return .init(voiceOver: nil, reduceMotion: nil, closedCaptions: nil, monoAudio: nil)
        #endif
    }
}
