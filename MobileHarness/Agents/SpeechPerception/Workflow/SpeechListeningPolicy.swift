import Actions
import Foundation

typealias SpeechPhase = Actions.SpeechPhase
typealias WakeNameCapture = Actions.WakeNameCapture

/// Capture consent and the current native route capability.
struct SpeechListeningPolicy {
    var enabled = false
    var revision: UInt64 = 0
    var fullDuplex = false
}
