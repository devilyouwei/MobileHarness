import Foundation

/// Input bands already have fast attack and slow release. Keep absolute level across utterances.
struct VoiceSignal: Equatable {
    let level: Float
    let shimmer: Float

    init(bands: @autoclosure () -> [Float], reduceMotion: Bool = false) {
        var power: Float = 0
        var peak: Float = 0
        var treble: Float = 0
        if !reduceMotion {
            for (index, band) in bands().prefix(32).enumerated() where band.isFinite {
                let value = min(1, max(0, band))
                peak = max(peak, value)
                power += value * value
                if index >= 20 { treble += value * value }
            }
        }
        let energy = 0.55 * peak + 0.45 * sqrt(power / 32)
        level = min(1, max(0, (energy - 0.04) / 0.62))
        shimmer = min(1, sqrt(treble / 12) * 2) * level
    }
}

#if os(iOS)
    import SwiftUI

    struct VoiceFeedback: View {
        let signal: VoiceSignal
        let reduceMotion: Bool

        var body: some View {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { _ in
                let elapsed = ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 200 * .pi)
                Surface(time: reduceMotion ? 0 : Float(elapsed), level: signal.level, shimmer: signal.shimmer)
                    .animation(reduceMotion ? nil : .linear(duration: 0.09), value: signal)
            }
            .frame(width: 176, height: 76)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        private nonisolated struct Surface: View, Animatable {
            let time: Float
            var level: Float
            var shimmer: Float

            var animatableData: AnimatablePair<Float, Float> {
                get { .init(level, shimmer) }
                set { (level, shimmer) = (newValue.first, newValue.second) }
            }

            var body: some View {
                Rectangle().fill(.white)
                    .colorEffect(
                        ShaderLibrary.bundle(.module).voiceFeedback(
                            .boundingRect, .float(time), .float2(level, shimmer)))
            }
        }
    }
#endif
