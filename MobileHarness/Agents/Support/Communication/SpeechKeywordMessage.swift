import AgentCore
import Foundation
import FunctionContracts

public typealias SpeechKeywordMatch = FunctionContracts.SpeechKeywordMatch

extension SpeechKeywordMatch {
    public static let contract = "perception.speech.keyword.v1"
    public static let event = "keywordMatched"
    func validate() throws {
        guard [generation, utterance, label, keyword].allSatisfy({ (1...128).contains($0.utf8.count) }),
            onset <= matchedAt
        else { throw CommunicationError.invalidPayload }
        if let detection {
            guard (1...128).contains(detection.modelID.utf8.count),
                detection.modelName.map({ (1...128).contains($0.utf8.count) }) ?? true,
                onset <= detection.completedAt, detection.inferenceDuration >= .zero
            else { throw CommunicationError.invalidPayload }
        }
    }

    public func message() -> AgentMessage {
        .init(
            contract: Self.contract, content: self, maximumBytes: 1024, event: Self.event,
            validate: { try $0.validate() })
    }
}
