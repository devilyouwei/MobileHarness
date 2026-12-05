import AgentCore
import Foundation

/// Role-private admitted environment observations, independent of execution results.
struct ApplicationEnvironmentSnapshot: Codable, Sendable, Equatable {
    public let scene: String
    public let modelPreparation: String
    public let sceneSequence: UInt64?
    public let modelPreparationSequence: UInt64?
}

public struct AppEnvironmentFact: Codable, Sendable, Equatable {
    public enum Category: String, Codable, Sendable { case scene, devices, capabilities, modelPreparation }
    public static let contract = "app.environment"
    public static let source = "app.environment"
    public let category: Category
    public let sequence: UInt64
    public let value: String
    public let modelName: String?
    public init(category: Category, sequence: UInt64, value: String, modelName: String? = nil) {
        self.modelName = modelName
        self.category = category
        self.sequence = sequence
        self.value = value
    }
    public func validate() throws {
        guard sequence > 0, value.utf8.count <= 16_384 else { throw CommunicationError.invalidPayload }
        if let modelName {
            guard category == .modelPreparation, value == "loading", !modelName.isEmpty, modelName.utf8.count <= 16_384
            else { throw CommunicationError.invalidPayload }
        }
    }
    public func input(sessionID: String) throws -> AgentInput {
        let payload = InputPayload.observation(
            AgentMessage(contract: Self.contract, content: self, maximumBytes: 65_536, validate: { try $0.validate() }))
        return ProcessingContext(sessionID: sessionID, source: Self.source, sequence: self.sequence).input(payload)
    }
}
extension AgentMessage { public var appEnvironment: AppEnvironmentFact? { content(as: AppEnvironmentFact.self) } }

public struct AppInteractionIntent: Codable, Sendable, Equatable {
    public static let contract = "app.interaction"
    public enum Kind: String, Codable, Sendable { case device }
    public let kind: Kind
    public let parameters: [String: String]
    public init(kind: Kind, parameters: [String: String]) {
        self.kind = kind
        self.parameters = parameters
    }
    public func input(sessionID: String) throws -> AgentInput {
        let payload = InputPayload.observation(
            AgentMessage(contract: Self.contract, content: self, maximumBytes: 2048, validate: { try $0.validate() }))
        return ProcessingContext(sessionID: sessionID, source: "user").input(payload)
    }
    var operation: DeviceControlRequest.Operation? {
        parameters["operation"].flatMap(DeviceControlRequest.Operation.init(rawValue:))
    }
    public func validate() throws {
        let keys: Set<String> = ["operation", "id", "value", "action", "fence"]
        guard operation != nil, Set(parameters.keys).isSubset(of: keys), parameters.count <= 5,
            parameters.values.allSatisfy({ $0.utf8.count <= 128 })
        else { throw CommunicationError.invalidPayload }
    }
}
extension AgentMessage { public var appInteraction: AppInteractionIntent? { content(as: AppInteractionIntent.self) } }

/// Only this role interprets its own fixed-task payloads; shared admission never switches role types.
enum ApplicationControlTaskInput {
    static func message(_ signal: AgentTaskSignal) throws -> AgentMessage {
        guard let contract = signal.businessContract else { throw CommunicationError.unsupportedContract }
        switch contract {
        case AppInteractionIntent.contract:
            let value = try JSONDecoder().decode(AppInteractionIntent.self, from: signal.data)
            guard value.operation?.isConnectionOperation == true else { throw CommunicationError.unsupportedContract }
            return AgentMessage(
                contract: contract, content: value, maximumBytes: 2048, validate: { try $0.validate() })
        default: throw CommunicationError.unsupportedContract
        }
    }
}
