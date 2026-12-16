import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore

/// Last accepted peer signal for ordering, interaction routing and recovery.
public struct AssistantPeerReceipt: Codable, Sendable {
    public let scope: AgentTaskScope
    public var stage: AgentTaskContent.Stage
    public var text: String
    public var interactionID: String?
    public var artifactID: String?
    public var terminal: Bool
    public var event: AgentTaskEvent?
    public var originDialog: String?
    public init(scope: AgentTaskScope, content: AgentTaskContent, terminal: Bool = false) {
        self.scope = scope
        event = content.event
        stage = content.stage
        text = content.text
        interactionID = content.interactionID
        artifactID = content.artifactID
        self.terminal = terminal
    }

}

/// Role-owned business schema exposes only the fields needed by the shared Chat adapter.
public protocol AssistantChatState: AgentContextState {
    var peerReceipts: [String: AssistantPeerReceipt] { get set }
    static var agentID: AgentID { get }
    static var configurationName: String { get }
    static var acceptsDirectedUserInput: Bool { get }
    static var commitDependentTargets: Set<AgentID> { get }
    static func runtimeCapabilities(_ capabilities: CapabilityRegistry) throws -> CapabilityRegistry
    static func preprocess(_ input: AgentInput, state: Self) throws -> SignalDisposition
    static func buildChatMessages(system: String, user: String, conversation: AssistantConversation) throws
        -> [ChatMessage]
    static func isContextObservation(_ input: AgentInput) -> Bool
    mutating func applyContextObservation(_ input: AgentInput) throws
    static func systemPrompt(_ capabilities: CapabilityRegistry) throws -> String
    static func systemPrompt(
        _ capabilities: CapabilityRegistry, communication: CommunicationDeclaration,
        displayName: String?, tree: String
    ) throws -> String
    init()
    var speakingPolicy: SpeakingPolicySnapshot { get set }
    var history: AssistantArchive { get set }
    var admissionSequence: UInt64 { get set }
}

/// Transactional projection of the Agent-owned authoritative history.
public enum AssistantHistoryContext {
    public static func attach<State: AssistantChatState>(
        repository: AgentContextRepository<State>, store: AssistantHistoryStore
    ) async throws {
        if await store.contextIdentity == repository.scopeID { return }
        try await store.attachContext(
            identity: repository.scopeID,
            load: { try await repository.snapshot().state.history },
            commit: { history in try await commit(history, to: repository) })
    }

    public static func commit<State: AssistantChatState>(
        _ history: AssistantArchive, to repository: AgentContextRepository<State>
    ) async throws {
        try await repository.update {
            let oldIDs = Set(([$0.state.history.current] + $0.state.history.past).flatMap { $0.turns.map(\.id) })
            let retained = Set(([history.current] + history.past).flatMap { $0.turns.map(\.id) })
            try $0.eraseEvidence(for: oldIDs.subtracting(retained))
            guard history.revision > 0, $0.state.history.revision == history.revision - 1 else {
                throw AssistantHistoryError.conflict
            }
            $0.state.history = history
        }
    }

    public static func store<State: AssistantChatState>(
        repository: AgentContextRepository<State>
    ) -> AssistantHistoryStore {
        AssistantHistoryStore(
            contextIdentity: repository.scopeID,
            contextLoad: { try await repository.snapshot().state.history },
            contextCommit: { history in try await commit(history, to: repository) })
    }
}

extension AssistantChatState {
    public var speakingPolicy: SpeakingPolicySnapshot {
        get { .init(enabled: true, wakeCondition: nil) }
        set {}
    }
    public static func systemPrompt(
        _ capabilities: CapabilityRegistry, communication: CommunicationDeclaration,
        displayName: String?, tree: String
    ) throws -> String {
        try systemPrompt(capabilities)
    }
    public static func isContextObservation(_ input: AgentInput) -> Bool { false }
    public mutating func applyContextObservation(_ input: AgentInput) throws { throw HarnessError.unsupportedInput }
    public static func runtimeCapabilities(_ capabilities: CapabilityRegistry) throws -> CapabilityRegistry {
        capabilities
    }
    public static func buildChatMessages(system: String, user: String, conversation: AssistantConversation)
        throws -> [ChatMessage]
    {
        try AssistantHistoryProjection.request(
            system: system, user: user, conversation: conversation,
            templates: AgentPrompts.load(named: configurationName))
    }
    public static var acceptsDirectedUserInput: Bool { false }
    public static var commitDependentTargets: Set<AgentID> { [] }
}

/// Fixed catalogs own provider declarations and any additional continuation messages.
/// A State without this binding must use an authenticated Action session.
protocol AssistantProviderCatalog: SendableMetatype {
    static func definitions(for registry: CapabilityRegistry, using chat: any ChatCapability) async throws
        -> [ChatToolDefinition]
    static func continuation(
        for results: [(path: String, result: ToolResult)], input: AgentInput,
        using chat: any ChatCapability
    ) async throws -> [ChatMessage]
}

extension AssistantChatState {
    mutating func recordPeerReceipt(_ receipt: AssistantPeerReceipt) throws {
        let id = receipt.scope.id
        if let prior = peerReceipts[id], prior.scope != receipt.scope { throw CommunicationError.scopeClosed }
        if peerReceipts.count >= 256, peerReceipts[id] == nil {
            guard let retired = peerReceipts.first(where: { $0.value.terminal })?.key else {
                throw CommunicationError.capacityExceeded
            }
            peerReceipts.removeValue(forKey: retired)
        }
        peerReceipts[id] = receipt
    }

    public func validateChatState() throws {
        guard history.version == 4, peerReceipts.count <= 256,
            peerReceipts.allSatisfy({ $0.key == $0.value.scope.id }),
            peerReceipts.values.filter({ !$0.terminal }).count <= 32
        else { throw CommunicationError.invalidPayload }
    }
    public mutating func recoverChatState() {
        for id in peerReceipts.keys where peerReceipts[id]?.terminal == false {
            peerReceipts[id]?.terminal = true
            peerReceipts[id]?.stage = .completed
            peerReceipts[id]?.text = "Interrupted; actions are never replayed"
        }
        for index in history.current.turns.indices where history.current.turns[index].state == .generating {
            history.current.turns[index].state = .interrupted
            history.current.turns[index].error = "Interrupted; actions are never replayed"
            if var requests = history.current.turns[index].modelRequests {
                for request in requests.indices where requests[request].state == .generating {
                    requests[request].state = .interrupted
                }
                history.current.turns[index].modelRequests = requests
            }
        }
    }
}
