import AgentCore
import Foundation
import StorageCore

/// Private actor-owned memory; model context reads the committed value directly.
public actor AgentContextRepository<State: AgentContextState> {
    public nonisolated let scopeID: String
    public nonisolated let agentID: AgentID
    private var memory: AgentContext<State>
    private let persistence: AgentContextPersistence<State>?
    private var committedRevision: UInt64?
    private var loaded = false
    private var writing = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    public init(
        agent: AgentID, scope: String, state: State,
        persistence: AgentContextPersistence<State>? = nil
    ) throws {
        self.scopeID = scope
        self.agentID = agent
        memory = AgentContext(agentID: agent, scopeID: scope, state: state)
        try memory.validate(agent: agent, scope: scope)
        self.persistence = persistence
    }
    private func acquire() async throws {
        if !writing {
            writing = true
            return
        }
        guard waiters.count < 16 else { throw CommunicationError.capacityExceeded }
        await withCheckedContinuation { waiters.append($0) }
        // The slot is still ours on cancellation; caller must release it.
    }
    private func release() {
        if waiters.isEmpty { writing = false } else { waiters.removeFirst().resume() }
    }
    private func load() async throws {
        guard !loaded else { return }
        if var saved = try await persistence?.load() {
            try saved.validate(agent: agentID, scope: scopeID)
            let priorRevision = saved.revision
            saved.state.recoverInterruptedWork()
            saved.tasks.recover()
            saved.recoverWork()
            try saved.advanceRevision()
            try await persistence?.commit(saved, priorRevision)
            memory = saved
            committedRevision = saved.revision
        }
        try memory.validate(agent: agentID, scope: scopeID)
        loaded = true
    }
    /// Last initialized committed value only; never restores or waits for an in-flight write.
    public func residentSnapshot() -> AgentContext<State>? { loaded ? memory : nil }

    public func snapshot() async throws -> AgentContext<State> {
        try await acquire()
        defer { release() }
        try await load()
        return memory
    }
    public func exists() async throws -> Bool {
        try await acquire()
        defer { release() }
        try await load()
        return committedRevision != nil
    }
    public func update(_ mutation: @Sendable (inout AgentContext<State>) throws -> Void) async throws {
        try await transaction(mutation)
    }

    public func transaction<Result: Sendable>(
        beforePublishing: (@Sendable () async throws -> Void)? = nil,
        _ mutation: @Sendable (inout AgentContext<State>) throws -> Result
    ) async throws -> Result {
        try await acquire()
        defer { release() }
        try await load()
        var next = memory
        let result = try mutation(&next)
        try next.advanceRevision()
        try next.validate(agent: agentID, scope: scopeID)
        if let beforePublishing {
            // This context is the in-memory projection of the business transaction.
            guard persistence == nil else { throw CommunicationError.invalidPayload }
            try Task.checkCancellation()
            try await beforePublishing()
        }
        try await persistence?.commit(next, committedRevision)
        memory = next
        committedRevision = next.revision
        return result
    }

    public func recordExecution(
        _ input: AgentInput, retainingLast: Int,
        mutation: @Sendable (inout AgentContext<State>) throws -> Void = { _ in }
    ) async throws {
        let data: Data
        let encoder = JSONEncoder()
        switch input.payload {
        case .actionResult(let result): data = try encoder.encode(result)
        case .toolResult(let result): data = try encoder.encode(result)
        case .executionFeedback(let feedback): data = try encoder.encode(feedback)
        case .activityEvent(let event): data = try encoder.encode(event)
        default: throw CommunicationError.invalidPayload
        }
        let record = try AgentContext<State>.Record(
            taskID: input.taskScope?.id ?? input.metadata.parentID ?? input.id,
            kind: input.metadata.contract, data: data)
        try await update { context in
            try context.append(record, retainingLast: retainingLast)
            try mutation(&context)
        }
    }

    /// A producer can prepare an output before transport admission or delivery.
    public func recordOutgoing(_ output: OutgoingAgentMessage, parent: AgentInput, retainingLast: Int? = nil)
        async throws
    {
        let evidence = OutgoingMessageEvidence(
            messageID: output.id, sessionID: parent.sessionID, rootID: parent.metadata.rootID, parentID: parent.id,
            source: agentID, target: output.target, contract: output.message.contract, content: output.content)
        let data = try JSONEncoder().encode(evidence)
        try await update {
            try $0.append(
                .init(
                    id: output.id, taskID: parent.taskScope?.id ?? parent.id, kind: "communication.output", data: data),
                retainingLast: retainingLast)
        }
    }

    /// The caller owns classification, ordering, consumption and retention policy.
    public func recordSignal(
        _ input: AgentInput, disposition _: SignalDisposition, admissionSequence: UInt64,
        consumed: Bool, retainingLast: Int? = nil,
        mutation: @Sendable (inout AgentContext<State>) throws -> Void = { _ in }
    ) async throws {
        let data = try JSONEncoder().encode(SignalEvidence(input))
        let record = try AgentContext<State>.Record(
            taskID: input.taskScope?.id ?? input.id,
            kind: input.metadata.contract, data: data)
        let batch = try SignalBatch(
            taskID: input.taskScope?.id ?? input.id, signalIDs: [input.id], admissionSequence: admissionSequence)
        try await update { context in
            try context.append(record, retainingLast: retainingLast)
            try mutation(&context)
            if consumed { try context.consume(batch, retainingLast: retainingLast) }
        }
    }
}

/// Neutral durable evidence; domain records are encoded by the owning preprocessor.
public struct OutgoingMessageEvidence: Codable, Sendable {
    public let messageID: String
    public let sessionID: String
    public let rootID: String
    public let parentID: String
    public let source: AgentID
    public let target: AgentID?
    public let contract: String
    public let content: Data
}

public struct SignalEvidence: Codable, Sendable {
    public let signalID: String
    public let sessionID: String
    public let rootID: String
    public let parentID: String?
    public let source: String
    public let origin: InputOrigin
    public let contract: String
    public let sequence: UInt64
    public let content: Data?
    public init(_ input: AgentInput) throws {
        signalID = input.id
        sessionID = input.sessionID
        rootID = input.metadata.rootID
        parentID = input.metadata.parentID
        source = input.metadata.source
        origin = input.metadata.origin
        contract = input.metadata.contract
        sequence = input.metadata.sequence
        switch input.payload {
        case .text(let text): content = Data(text.utf8)
        case .observation(let message): content = try message.encodedContent()
        case .toolResult, .actionResult, .executionFeedback, .activityEvent: throw CommunicationError.invalidPayload
        default: content = nil
        }
    }
}
