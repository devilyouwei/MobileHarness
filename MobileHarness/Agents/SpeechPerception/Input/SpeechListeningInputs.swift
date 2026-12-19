import AgentCore
import Foundation

/// User intent only; Speech resolves the shared listening intent without a model request.
public struct ListeningIntent: Codable, Sendable {
    public static let contract = "speech.listening"
    public let enabled: Bool?
    public init(enabled: Bool? = nil) { self.enabled = enabled }
    public func input(sessionID: String) throws -> AgentInput {
        let payload = InputPayload.observation(
            AgentMessage(
                contract: Self.contract, content: self, maximumBytes: 128, validate: { _ in }))
        return ProcessingContext(sessionID: sessionID, source: "user").input(payload)
    }
}
