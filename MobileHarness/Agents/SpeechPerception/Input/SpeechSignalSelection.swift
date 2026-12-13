import AgentCore
import Foundation

public struct SpeechPerceptionSignalPreprocessor: SignalPreprocessor {
    public static let evidenceCapacity = 256
    public static let outputCapacity = 32

    public init() {}
    public func classify(_ input: AgentInput, state: SpeechPerceptionContextState) throws -> SignalDisposition {
        guard !input.metadata.expired else { throw CommunicationError.expired }
        switch input.payload {
        case .observation(let message)
        where [
            ListeningIntent.contract, SpeechCaptureEnded.contract,
        ]
        .contains(message.contract):
            return .control
        default: throw HarnessError.unsupportedInput
        }
    }
}
