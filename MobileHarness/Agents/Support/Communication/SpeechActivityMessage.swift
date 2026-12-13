import AgentCore
import Foundation
import FunctionContracts

public typealias SpeechActivity = FunctionContracts.SpeechActivity
typealias SpeechSignalClock = FunctionContracts.SpeechSignalClock

extension SpeechActivity {
    public static let contract = "perception.speech.activity.v1"
    func validate() throws {
        guard (1...128).contains(generation.utf8.count),
            utterance.map({ (1...128).contains($0.utf8.count) }) ?? true,
            (kind == .onsetConfirmed || kind == .energyChanged) == (utterance != nil),
            (kind == .energyChanged) == (energy != nil),
            lastRecognitionWindow.map({ kind == .vadProgress && $0 <= (sequence ?? 0) }) ?? true,
            (sequence == nil && oldestWindow == nil) || kind == .vadProgress,
            oldestWindowBeforeOnset == nil || kind == .onsetStarted || kind == .onsetConfirmed
        else { throw CommunicationError.invalidPayload }
    }

    public func message() -> AgentMessage {
        .init(
            contract: Self.contract, content: self, maximumBytes: 1024, event: kind.rawValue,
            validate: { try $0.validate() })
    }
}
