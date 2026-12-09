import AgentCore
import Foundation
import FunctionContracts
import StorageCore

/// Application Agent names; the framework only defines the identity value type.
extension AgentID {
    public static let speechPerception = AgentID(rawValue: "speechPerception")
    public static let visionPerception = AgentID(rawValue: "visionPerception")
    public static let writer = AgentID(rawValue: "writer")
    public static let memory = AgentID(rawValue: "memory")
    public static let applicationControl = AgentID(rawValue: "applicationControl")
    public static let assistant = AgentID(rawValue: "assistant")
}
struct UserTextInput: Encodable, Sendable {
    static let contract = "user.input.text.v1"
    let text: String

    func validate() throws {
        guard !text.isEmpty, text.utf8.count <= 16_384 else { throw CommunicationError.invalidPayload }
    }

    func message() -> AgentMessage {
        AgentMessage(contract: Self.contract, content: self, maximumBytes: 131072, validate: { try $0.validate() })
    }
}

struct NewConversationRequest: Encodable, Sendable {
    static let contract = "conversation.new.v1"

    func message() -> AgentMessage {
        AgentMessage(contract: Self.contract, content: self, operation: .submit, validate: { _ in })
    }
}

struct ListeningPolicyChange: Encodable, Sendable {
    static let contract = "speech.listening.policy.v1"
    static let clockOrigin = ContinuousClock.now
    let enabled: Bool
    let cancelsReply: Bool
    let elapsed: Duration
    var changedAt: ContinuousClock.Instant { Self.clockOrigin.advanced(by: elapsed) }

    func validate() throws {
        guard !enabled || !cancelsReply else { throw CommunicationError.invalidPayload }
    }

    func message() -> AgentMessage {
        AgentMessage(contract: Self.contract, content: self, maximumBytes: 1024, validate: { try $0.validate() })
    }
}

/// Business communication schemas and freshness policy, assembled into the generic registry.
public enum AgentContracts {
    /// Role-owned local implementations are assembled here, never discovered by shared loaders.
    public static var localTools: [AgentLocalTool] {
        (WriterLocalTools.declarations + [WriterLocalTools.generateInsert]).map {
            AgentLocalTool(owner: .writer, declaration: $0)
        }
    }
    public static var localToolPaths: Set<String> {
        Set(localTools.map { $0.declaration.path.description })
    }

    public static var communication: CommunicationContracts {
        get throws {
            try CommunicationContracts(
                additional: [
                    CommunicationContract(
                        name: UserTextInput.contract, kind: .observation, isPublication: true,
                        maximumBytes: 131072,
                        validateMessage: { message in
                            guard let value = message.content(as: UserTextInput.self), message.operation == nil else {
                                throw CommunicationError.invalidPayload
                            }
                            try value.validate()
                        }),
                    CommunicationContract(
                        name: ListeningPolicyChange.contract, kind: .observation, isPublication: true,
                        maximumBytes: 1024,
                        validateMessage: { message in
                            guard let value = message.content(as: ListeningPolicyChange.self),
                                message.operation == nil
                            else { throw CommunicationError.invalidPayload }
                            try value.validate()
                        }),
                    CommunicationContract(
                        name: NewConversationRequest.contract, kind: .observation, maximumBytes: 1024,
                        validateMessage: { message in
                            guard message.content(as: NewConversationRequest.self) != nil, message.operation == .submit
                            else { throw CommunicationError.invalidPayload }
                        }),
                    CommunicationContract(
                        name: AgentTaskQuestion.contract, kind: .observation, maximumBytes: 131072, startsNewWork: true,
                        validateMessage: { message in
                            guard let question = message.content(as: AgentTaskQuestion.self),
                                message.operation == .submit
                            else { throw CommunicationError.invalidPayload }
                            try question.validate()
                        }),
                    CommunicationContract(
                        name: MemoryHistoryIntent.requestContract, kind: .observation, maximumBytes: 2048,
                        validateMessage: { message in
                            guard let value = message.historyIntent, message.operation == .submit else {
                                throw CommunicationError.invalidPayload
                            }
                            if case .cancel = value { throw CommunicationError.unauthorized }
                            try value.validate()
                        }),
                    CommunicationContract(
                        name: AssistantInterrupt.contract, kind: .observation, isPublication: true,
                        maximumBytes: 1024,
                        validateMessage: { message in
                            guard message.content(as: AssistantInterrupt.self) != nil else {
                                throw CommunicationError.invalidPayload
                            }
                        }),
                    CommunicationContract(
                        name: AgentTaskRequest.contract, kind: .observation, maximumBytes: 32768, startsNewWork: true,
                        validateMessage: { message in
                            if let query = message.content(as: AgentTaskQuery.self) {
                                try query.message().validate()
                                return
                            }
                            if let value = message.content(as: AgentTaskRequest.self) {
                                try value.validate()
                                return
                            }
                            guard let value = message.content(as: AgentTaskSignal.self),
                                [.request, .input, .cancel].contains(value.kind)
                            else { throw CommunicationError.invalidPayload }
                            try value.validate()
                        }),
                    CommunicationContract(
                        name: AgentTaskResponse.contract, kind: .observation, isPublication: true,
                        maximumBytes: 131072, startsNewWork: true,
                        validateMessage: { message in
                            if let response = message.content(as: AgentTaskResponse.self) {
                                try response.validate()
                                guard message.eventScope == response.signal.scope.id else {
                                    throw CommunicationError.invalidPayload
                                }
                                return
                            }
                            guard let signal = message.content(as: AgentTaskSignal.self),
                                signal.kind == .progress || signal.kind == .result
                            else {
                                throw CommunicationError.invalidPayload
                            }
                            try signal.validate()
                            guard message.eventScope == signal.scope.id else { throw CommunicationError.invalidPayload }
                        }),
                    CommunicationContract(
                        name: SpeechRecognition.contract, kind: .observation, isPublication: true,
                        events: ["partial", "final"], maximumBytes: 16_384,
                        validateMessage: { message in
                            guard let value = message.content(as: SpeechRecognition.self),
                                message.event == value.kind.rawValue
                            else { throw CommunicationError.invalidPayload }
                            try value.validate()
                        }),
                    CommunicationContract(
                        name: SpeechActivity.contract, kind: .observation, isPublication: true,
                        events: Set(SpeechActivity.Kind.allCases.map(\.rawValue)), maximumBytes: 1024,
                        validateMessage: { message in
                            guard let value = message.content(as: SpeechActivity.self),
                                message.event == value.kind.rawValue
                            else { throw CommunicationError.invalidPayload }
                            try value.validate()
                        }),
                    CommunicationContract(
                        name: SpeechKeywordMatch.contract, kind: .observation, isPublication: true,
                        events: [SpeechKeywordMatch.event], maximumBytes: 1024,
                        validateMessage: { message in
                            guard let match = message.content(as: SpeechKeywordMatch.self),
                                message.event == SpeechKeywordMatch.event
                            else { throw CommunicationError.invalidPayload }
                            try match.validate()
                        }),
                    contract("perception.audio.source.v1"),
                    contract("perception.vision.pose.v1", maximumBytes: 262_144),
                ])
        }
    }
    private static func contract(
        _ name: String, events: Set<String> = [], maximumBytes: Int = 16_384,
        startsNewWork: Bool = false
    ) -> CommunicationContract {
        CommunicationContract(
            name: name, kind: .observation, isPublication: true, events: events, maximumBytes: maximumBytes,
            startsNewWork: startsNewWork,
            validateMessage: { message in
                guard let value = message.perception, value.contract == name else {
                    throw CommunicationError.invalidPayload
                }
                try value.validate()
            })
    }
}

extension AgentContracts {
    static func localFeedback(for role: AgentID) -> [String] {
        guard role == .assistant else { return [] }
        return [
            ExecutionFeedback.actionResultContract, ExecutionFeedback.toolResultContract,
            ExecutionFeedback.contract, ExecutionFeedback.controlResultContract,
        ]
    }

    public static var requestImplementations: [AgentID: [AgentRequestImplementation]] {
        let operations = Set(AgentRequestOperation.allCases)
        return [
            .assistant: [
                .init(
                    protocolID: AgentTaskQuestion.contract, role: AssistantAgent.self, operations: [.submit],
                    handler: { try await $0.receiveRequest($1) }),
                .init(
                    protocolID: NewConversationRequest.contract, role: AssistantAgent.self, operations: [.submit],
                    handler: { try await $0.receiveRequest($1) }),
            ],
            .writer: [
                .init(
                    protocolID: "agent.task.v1", role: WriterAgent.self, operations: operations,
                    acceptsTextSubmission: true,
                    handler: { try await $0.receiveRequest($1) })
            ],
            .memory: [
                .init(
                    protocolID: MemoryHistoryIntent.requestContract, role: MemoryAgent.self, operations: [.submit],
                    handler: { try await $0.receiveRequest($1) }),
                .init(
                    protocolID: "agent.task.v1", role: MemoryAgent.self, operations: operations,
                    handler: { try await $0.receiveRequest($1) }),
            ],
            .visionPerception: [
                .init(
                    protocolID: "agent.task.v1", role: VisionPerceptionAgent.self, operations: operations,
                    handler: { try await $0.receiveRequest($1) })
            ],
            .applicationControl: [
                .init(
                    protocolID: "agent.task.v1", role: ApplicationControlAgent.self, operations: operations,
                    handler: { try await $0.receiveRequest($1) })
            ],
        ]
    }
    public static func validateProtocols(
        _ configuration: AgentConfiguration,
        implementations: [AgentRequestImplementation]? = nil
    ) throws {
        let registrations = implementations ?? requestImplementations[configuration.agentID] ?? []
        for protocolID in configuration.communication.requests {
            let matches = registrations.filter { $0.protocolID == protocolID }
            guard matches.count == 1 else {
                throw AgentProtocolStartupError(
                    agentID: configuration.agentID, field: "channels." + protocolID,
                    protocolID: protocolID, reason: matches.isEmpty ? .missingHandler : .schemaMismatch)
            }
            let required: Set<AgentRequestOperation> =
                protocolID == AgentTaskRequest.contract
                ? Set(AgentRequestOperation.allCases) : [.submit]
            guard required.isSubset(of: matches[0].operations) else {
                throw AgentProtocolStartupError(
                    agentID: configuration.agentID, field: "channels." + protocolID,
                    protocolID: protocolID, reason: .missingRequiredOperation)
            }
        }
        try validateEventImplementations(configuration)
        let knownRoles: Set<AgentID> = [
            .assistant, .writer, .memory, .applicationControl, .speechPerception, .visionPerception,
        ]
        for protocolID in configuration.executionFeedback {
            guard ExecutionFeedback.protocols.contains(protocolID), knownRoles.contains(configuration.agentID),
                protocolID != ExecutionFeedback.contract || configuration.agentID == .assistant
            else {
                throw AgentProtocolStartupError(
                    agentID: configuration.agentID, field: "feedback", protocolID: protocolID,
                    reason: .missingHandler)
            }
        }
    }
}

extension AgentContracts {
    /// Low-rate, latency-sensitive facts that bypass ordinary input capacity limits.
    static func isControlContract(_ contract: String) -> Bool {
        [
            ListeningPolicyChange.contract, AssistantInterrupt.contract, SpeechActivity.contract,
            SpeechKeywordMatch.contract,
        ].contains(contract)
    }
    public static var eventImplementations: [AgentID: [AgentEventImplementation]] {
        [
            .assistant: [
                .init(
                    protocolID: UserTextInput.contract, role: AssistantAgent.self, handler: { try await $0.receive($1) }
                ),
                .init(
                    protocolID: ListeningPolicyChange.contract, role: AssistantAgent.self,
                    handler: { try await $0.receive($1) }),
                .init(
                    protocolID: "user.input.speech.v1", variants: ["final"],
                    role: AssistantAgent.self, handler: { try await $0.receive($1) }),
                .init(
                    protocolID: SpeechActivity.contract,
                    variants: Set(SpeechActivity.Kind.allCases.map(\.rawValue)), role: AssistantAgent.self,
                    handler: { try await $0.receive($1) }),
                .init(
                    protocolID: SpeechKeywordMatch.contract,
                    variants: [SpeechKeywordMatch.event], role: AssistantAgent.self,
                    handler: { try await $0.receive($1) }),
                .init(
                    protocolID: "agent.interruption.v1", role: AssistantAgent.self,
                    handler: { try await $0.receive($1) }),
                .init(
                    protocolID: "agent.task.events.v1", role: AssistantAgent.self,
                    handler: { try await $0.receive($1) }),
            ]
        ]
    }
    private static var publicationImplementations: [AgentID: Set<String>] {
        [
            .speechPerception: [
                ListeningPolicyChange.contract, SpeechRecognition.contract, SpeechActivity.contract,
                SpeechKeywordMatch.contract,
                "perception.audio.source.v1",
            ],
            .visionPerception: ["perception.vision.pose.v1", "agent.task.events.v1"],
            .applicationControl: [UserTextInput.contract, "agent.interruption.v1", "agent.task.events.v1"],
            .assistant: ["agent.task.events.v1"],
            .writer: ["agent.task.events.v1"],
            .memory: ["agent.task.events.v1"],
        ]
    }
    static func validateBundledPeerChannels(_ declaration: CommunicationDeclaration, role: AgentID) throws {
        let enabled = Set(declaration.publications.map(\.protocol))
        let subscriptions = Set(declaration.subscriptions.map(\.protocol))
        var missing = publicationImplementations[role, default: []].subtracting(enabled)
        let managedTaskRoles: Set<AgentID> = [.assistant, .writer, .memory, .visionPerception, .applicationControl]
        if managedTaskRoles.contains(role) {
            let senderRoutes = [AgentTaskRequest.contract]
            missing.formUnion(senderRoutes.filter { declaration.sendChannels[$0] == nil })
        }
        missing.formUnion(
            eventImplementations[role, default: []].map(\.protocolID).filter { !subscriptions.contains($0) })
        if (role == .assistant && !declaration.requests.contains(AgentTaskQuestion.contract))
            || (role == .writer && declaration.sendChannels[AgentTaskQuestion.contract] == nil)
        {
            missing.insert(AgentTaskQuestion.contract)
        }
        let taskProtocol = AgentTaskRequest.contract
        if declaration.requests.contains(taskProtocol)
            != (requestImplementations[role]?.contains { $0.protocolID == taskProtocol } == true)
        {
            missing.insert(taskProtocol)
        }
        if let key = missing.sorted().first {
            throw AgentProtocolStartupError(
                agentID: role, field: "channels." + key, protocolID: key, reason: .missingRequiredProtocol)
        }
    }

    static func validateEventImplementations(_ configuration: AgentConfiguration) throws {
        for subscription in configuration.communication.subscriptions {
            let implementations = eventImplementations[configuration.agentID, default: []].filter {
                $0.protocolID == subscription.protocol
            }
            guard implementations.count == 1 else {
                throw AgentProtocolStartupError(
                    agentID: configuration.agentID, field: "channels." + subscription.protocol,
                    protocolID: subscription.protocol, reason: .missingHandler)
            }
            let contracts = try communication
            let required = Set(subscription.events ?? contracts[subscription.protocol]?.events.sorted() ?? [])
            guard required.isSubset(of: implementations[0].variants) else {
                throw AgentProtocolStartupError(
                    agentID: configuration.agentID, field: "channels." + subscription.protocol + ".events",
                    protocolID: subscription.protocol, reason: .missingRequiredOperation)
            }
        }
        for publication in configuration.communication.publications {
            guard publicationImplementations[configuration.agentID, default: []].contains(publication.protocol) else {
                throw AgentProtocolStartupError(
                    agentID: configuration.agentID, field: "channels." + publication.protocol,
                    protocolID: publication.protocol, reason: .missingHandler)
            }
        }
    }
}
