import Foundation

public enum SpeechActions {}

extension SpeechActions {

    public struct ListeningPolicy: Encodable, Sendable {
        public let enabled: Bool
        public let paused: Bool
        public let revision: UInt64
        public init(enabled: Bool, paused: Bool, revision: UInt64) {
            self.enabled = enabled
            self.paused = paused
            self.revision = revision
        }
    }

    public struct ListeningFeedback: Sendable, Equatable {
        public let cue: UIActions.CueRequest
        public let haptic: UIActions.HapticRequest
        public init(cue: UIActions.CueRequest, haptic: UIActions.HapticRequest) {
            self.cue = cue
            self.haptic = haptic
        }
    }
}

public enum SpeechActionError: Error { case missingAudio, listeningUnavailable }

public struct SpeakingPolicySnapshot: Codable, Sendable {
    public let enabled: Bool
    public let wakeCondition: String?

    public init(enabled: Bool, wakeCondition: String?) {
        self.enabled = enabled
        self.wakeCondition = wakeCondition
    }
}

public protocol SpeakingPolicyAccess: Sendable {
    var speakingPolicyChanges: ActionStateChanges? { get }
    func speakingPolicy() async throws -> SpeakingPolicySnapshot
    func setSpeaking(enabled: Bool, wakeCondition: String?, input: any FunctionInput) async throws
}

extension SpeakingPolicyAccess {
    public var speakingPolicyChanges: ActionStateChanges? { nil }
}
