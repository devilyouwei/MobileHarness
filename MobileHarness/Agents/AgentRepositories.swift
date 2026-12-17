import Actions
import FunctionContracts
import StorageChat
import StorageCore
import StorageDevices
import StorageMedia
import StorageTasks

public struct AgentRepositories: Sendable {
    public let assistantConversations: any AssistantConversationRepository
    public let assistantMessages: any AssistantMessageRepository
    public let agentTasks: any AgentTaskRepository
    public let writerMessages: any WriterMessageRepository
    public let writerExecutions: any WriterExecutionRepository
    public let invocationEvidence: (any InvocationEvidenceRepository)?
    public let agentMessages: any AgentMessageRepository
    public let logs: any ModelRequestLogRepository
    public let media: any MediaRepository
    public let devices: any DeviceRepository
    public let listeningDialogs: (any ListeningDialogRepository)?
    public init(
        assistantConversations: any AssistantConversationRepository, assistantMessages: any AssistantMessageRepository,
        agentTasks: any AgentTaskRepository,
        writerMessages: any WriterMessageRepository, writerExecutions: any WriterExecutionRepository,
        agentMessages: any AgentMessageRepository, logs: any ModelRequestLogRepository, media: any MediaRepository,
        devices: any DeviceRepository, listeningDialogs: (any ListeningDialogRepository)? = nil,
        invocationEvidence: (any InvocationEvidenceRepository)? = nil
    ) {
        self.listeningDialogs = listeningDialogs
        self.assistantConversations = assistantConversations
        self.assistantMessages = assistantMessages
        self.agentTasks = agentTasks
        self.writerMessages = writerMessages
        self.writerExecutions = writerExecutions
        self.invocationEvidence = invocationEvidence ?? (agentMessages as? any InvocationEvidenceRepository)
        self.agentMessages = agentMessages
        self.logs = logs
        self.media = media
        self.devices = devices
    }
}

extension TaskMutation {
    var outcome: AgentTaskOutcome? {
        switch self {
        case .update: nil
        case .finish(let summary): .completed(summary)
        case .cancel(let reason): .cancelled(reason)
        }
    }
}

extension AgentTaskRepository {
    @discardableResult func apply(_ change: TaskMutation, session: String, agent: String, requestID: String?)
        async throws -> TaskReceipt
    {
        if case .update(let text) = change {
            let id = try await update(session: session, agent: agent, text: text, requestID: requestID)
            guard let record = try await active(session: session).first(where: { $0.id == id && $0.agent == agent })
            else { throw RecordStorageError.missingRecord }
            return .active(.init(id: id, agent: agent, requirements: record.requirements))
        }
        guard let outcome = change.outcome,
            let id = try await settle(session: session, agent: agent, outcome: outcome, requestID: requestID)
        else { throw RecordStorageError.missingRecord }
        return .ended(id)
    }

    func list(session: String) async throws -> [ActiveAgentTask] {
        try await active(session: session).map { .init(id: $0.id, agent: $0.agent, requirements: $0.requirements) }
    }
    @discardableResult func settle(
        session: String, agent: String, outcome: AgentTaskOutcome, requestID: String? = nil, ifActive: Bool = false
    ) async throws -> String? {
        guard let task = try await active(session: session).first(where: { $0.agent == agent }) else {
            if ifActive { return nil }
            throw RecordStorageError.missingRecord
        }
        try await end(session: session, agent: agent, id: task.id, outcome: outcome, requestID: requestID)
        return task.id
    }
}

/// One publication source for every role in this runtime. It holds no worker references.
@MainActor public final class AgentTaskPublication {
    private let present: @MainActor @Sendable (TaskActivity) -> Void
    private var revision: UInt64 = 0

    init(present: @escaping @MainActor @Sendable (TaskActivity) -> Void) {
        self.present = present
    }

    func publish(session: String, from records: any AgentTaskRepository) async throws {
        revision &+= 1
        let current = revision
        let tasks = try await records.list(session: session)
        guard current == revision else { return }
        present(.init(tasks: tasks))
    }
}
