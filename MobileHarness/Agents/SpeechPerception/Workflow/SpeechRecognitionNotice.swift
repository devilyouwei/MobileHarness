import AgentCore
import Foundation

/// A failure of one utterance's recognition that the user should hear as "say it again", not as an error.
/// Configuration, permission, cancellation and unknown failures stay errors.
enum SpeechRecognitionNotice: String, Sendable, Equatable {
    case unclear, unclearAudio, timeout

    /// Classifies the recognizer's error, following wrapped underlying errors.
    init?(_ error: any Error) {
        var current: NSError? = error as NSError
        var depth = 0
        while let value = current, depth < 4 {
            if let notice = Self.classify(domain: value.domain, code: value.code) {
                self = notice
                return
            }
            current = value.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return nil
    }

    private static func classify(domain: String, code: Int) -> Self? {
        switch (domain, code) {
        // Speech framework: internal service error, reported as RecogRejected when an utterance yields nothing usable.
        case ("SFSpeechErrorDomain", 1): .unclear
        case ("SFSpeechErrorDomain", 2): .unclearAudio
        case ("SFSpeechErrorDomain", 12): .timeout
        // Legacy recognizer service: no speech detected, or retry.
        case ("kAFAssistantErrorDomain", 1110), ("kAFAssistantErrorDomain", 203): .unclear
        default: nil
        }
    }

    /// The toast text in the app language.
    func text() throws -> String { try AgentPrompts.text("SpeechPerception/Notices", rawValue) }
}
