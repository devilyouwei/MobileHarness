import AgentCore
import Foundation
import StorageCore

public enum ModelResourceIntent: Codable, Sendable, Equatable {
    case refreshResources
    case restoreSource
    case saveSource(
        endpoint: String, allowsCellular: Bool, recognition: Bool, synthesis: Bool, decision: Bool = false,
        vadOnsetWindows: Int = 8, vadThreshold: Double = 0.65, enhancement: Bool = false,
        keywordInterrupt: Bool = false, speechModels: [String: String]? = nil, synthesisVoice: String? = nil,
        keywordThreshold: Double? = nil
    )
    case configureSpeech(recognition: Bool, synthesis: Bool)
    case retire(String)
    case download(id: String, endpoint: String, allowsCellular: Bool)
    case cancel(String)
    case remove(String)
    public static let contract = "model.resource.intent"
    public func validate() throws {
        let id: String
        switch self {
        case .retire, .configureSpeech, .restoreSource, .refreshResources: return
        case .saveSource(
            let endpoint, _, _, _, _, let windows, let threshold, _, _, let models, let voice, let keywordThreshold):
            guard (1...16).contains(windows), threshold.isFinite, (0.05...0.95).contains(threshold),
                !endpoint.isEmpty, endpoint.utf8.count <= 1024,
                (voice?.utf8.count ?? 0) <= 64,
                (0.10...0.60).contains(keywordThreshold ?? 0.25),
                models?.allSatisfy({ $0.key.utf8.count <= 32 && $0.value.utf8.count <= 64 }) ?? true,
                try models.map({ try JSONEncoder().encode($0).count <= 1024 }) ?? true
            else { throw CommunicationError.invalidPayload }
            return
        case .download(let value, let endpoint, _):
            id = value
            guard !endpoint.isEmpty, endpoint.utf8.count <= 1024
            else { throw CommunicationError.invalidPayload }
        case .cancel(let value), .remove(let value): id = value
        }
        guard !id.isEmpty, id.utf8.count <= 64,
            id.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)
            })
        else { throw CommunicationError.invalidPayload }
    }
    public func input(sessionID: String) throws -> AgentInput {
        let id: String?
        let source: String
        if case .retire(let requestID) = self {
            id = requestID
            source = "runtime"
        } else {
            id = nil
            source = "user"
        }
        let message = AgentMessage(
            contract: Self.contract, content: self, maximumBytes: 2048, validate: { try $0.validate() })
        let payload = InputPayload.observation(message)
        return ProcessingContext(requestID: id, sessionID: sessionID, source: source, rootID: id).input(payload)
    }
}
extension AgentMessage {
    public var resourceIntent: ModelResourceIntent? { content(as: ModelResourceIntent.self) }
}
