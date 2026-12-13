import Foundation
import FunctionContracts
import ModelKit

/// Hysteresis over PCM windows after confirmed onset. Initial calibration thresholds are in dBFS.
package struct SpeechEnergyBands {
    // The segmentation path supplies 16 kHz PCM, with 16 samples per millisecond.
    private static let duckReleaseSamples = 600 * 16
    private static let pauseReleaseSamples = 1_000 * 16

    package private(set) var energy: SpeechActivity.Energy = .low
    private var candidate: SpeechActivity.Energy = .low
    private var windows = 0
    private var loudWindows = 0
    private var releaseSamples = 0
    package var isQuiet: Bool { energy == .low && candidate == .low }

    package mutating func observe(_ samples: [Float]) -> SpeechActivity.Energy? {
        guard !samples.isEmpty else { return nil }
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)
        let level = 10 * log10(max(power, 1e-12))
        loudWindows = level >= -20 ? min(6, loudWindows + 1) : 0
        let high = loudWindows == 6 || (energy == .high && level > -25)
        let medium = level >= -34 || (energy != .low && level > -39)
        let next: SpeechActivity.Energy = high ? .high : medium ? .medium : .low
        if candidate != next {
            candidate = next
            windows = 0
        }
        guard next != energy else {
            releaseSamples = 0
            return nil
        }
        if next == .high || energy == .low {
            windows += 1
            guard next == .high || windows >= 2 else { return nil }
        } else {
            // Any level below the current band counts toward its release.
            releaseSamples += samples.count
            let required = energy == .high ? Self.pauseReleaseSamples : Self.duckReleaseSamples
            guard releaseSamples >= required else { return nil }
        }
        energy = next
        windows = 0
        releaseSamples = 0
        return next
    }
}
