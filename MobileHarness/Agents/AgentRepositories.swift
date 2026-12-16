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

/// Only role adapters authenticate a call. Both use the same model-facing transitions.
enum AgentTaskChange: Sendable {
    case update(String)
    case finish(String)
    case cancel(String)

    var outcome: AgentTaskOutcome? {
        switch self {
        case .update: nil
        case .finish(let summary): .completed(summary)
        case .cancel(let reason): .cancelled(reason)
        }
    }
}

protocol AgentTaskPort: AgentTaskAccess {
    func changeTask(_ change: AgentTaskChange, input: any FunctionInput) async throws
}

extension AgentTaskPort {
    func updateTask(text: String, input: any FunctionInput) async throws {
        try await changeTask(.update(text), input: input)
    }

    func finishTask(summary: String, input: any FunctionInput) async throws {
        try await changeTask(.finish(summary), input: input)
    }

    func cancelTask(reason: String, input: any FunctionInput) async throws {
        try await changeTask(.cancel(reason), input: input)
    }
}

extension AgentTaskRepository {
    func apply(_ change: AgentTaskChange, session: String, agent: String, requestID: String?) async throws {
        if case .update(let text) = change {
            try await update(session: session, agent: agent, text: text, requestID: requestID)
        } else if let outcome = change.outcome {
            try await settle(session: session, agent: agent, outcome: outcome, requestID: requestID)
        }
    }

    func list(session: String) async throws -> [ActiveAgentTask] {
        try await active(session: session).map { .init(id: $0.id, agent: $0.agent, requirements: $0.requirements) }
    }
    func settle(
        session: String, agent: String, outcome: AgentTaskOutcome, requestID: String? = nil, ifActive: Bool = false
    ) async throws {
        guard let task = try await active(session: session).first(where: { $0.agent == agent }) else {
            if ifActive { return }
            throw RecordStorageError.missingRecord
        }
        try await end(session: session, agent: agent, id: task.id, outcome: outcome, requestID: requestID)
    }
}

/// One publication source for every role in this runtime. It holds no worker references.
@MainActor public final class AgentTaskPublication {
    nonisolated let changes: ActionStateChanges
    private let present: @MainActor @Sendable (TaskActivity) -> Void
    private var revision: UInt64 = 0

    init(present: @escaping @MainActor @Sendable (TaskActivity) -> Void) {
        self.changes = ActionStateChanges()
        self.present = present
    }

    func publish(session: String, from records: any AgentTaskRepository) async throws {
        revision &+= 1
        let current = revision
        changes.publish()
        let tasks = try await records.list(session: session)
        guard current == revision else { return }
        present(.init(tasks: tasks))
    }
}
