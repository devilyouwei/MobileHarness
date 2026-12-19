import Foundation
import FunctionContracts
import StorageTasks

@Node(path: "AgentTask", doc: "AgentTask")
public final class AgentTaskActionApp: CapabilityModule, CompiledActionApp, ActionAppLifetimeProviding {
    private let installation: TaskInstallation?

    /// Standalone hosts use a separate volatile repository inside each private domain.
    public init() { installation = nil }

    public init(
        repository: any AgentTaskRepository, assistant: AnyClass, writer: AnyClass,
        present: @escaping @MainActor @Sendable (TaskActivity) -> Void = { _ in }
    ) throws {
        guard assistant !== writer else {
            throw ActionExecutionError.invalidInvocation
        }
        installation = TaskInstallation(
            repository: repository, assistant: ObjectIdentifier(assistant),
            writer: ObjectIdentifier(writer), present: present)
    }

    var appLifetime: ActionAppLifetime? {
        guard let installation else { return nil }
        return .init(
            startup: { try installation.start(owners: $0) }, worker: nil, shutdown: { try await installation.stop() })
    }

    static func bind(_ node: AgentTaskActionApp = AgentTaskActionApp()) -> ActionAppBinding {
        .init(AgentTaskActionApp.self, [node])
    }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(
        name: "list", scope: .owner,
        type: .array(
            .object([
                .init(name: "id", doc: "", type: .string),
                .init(name: "agent", doc: "", type: .string),
                .init(name: "requirements", doc: "", type: .array(.string)),
            ])))
    public let list: StateField<[ActiveAgentTask]> = .init { [] }

    @Action(name: "update")
    public func update(_ state: ActionStateContext, text: String) async throws {
        try await apply(.append(Self.validated(text, key: "text")), state)
    }

    @Action(name: "finish")
    public func finish(_ state: ActionStateContext, summary: String) async throws {
        try await apply(.end(.completed(Self.validated(summary, key: "summary"))), state)
    }

    @Action(name: "cancel")
    public func cancel(_ state: ActionStateContext, reason: String) async throws {
        try await apply(.end(.cancelled(Self.validated(reason, key: "reason"))), state)
    }

    @MainActor private func apply(_ change: TaskLedger.Change, _ state: ActionStateContext) async throws {
        let credential = try state.owner()
        let input = try state.input()
        let field = try AgentTaskState(Requests.States.list, state: state)
        try field.begin()
        defer { field.release() }
        let role: String
        let delegation: String?
        if let installation {
            role = try installation.role(credential)
            if let owner = input.executionOwner {
                guard owner.endpoint == role, owner.endpoint == input.context.source,
                    role != "writer" || input.context.delegationID != nil
                else { throw ActionExecutionError.invalidInvocation }
            } else {
                guard role == "assistant", input.context.source.isEmpty, case .end(.cancelled) = change
                else { throw ActionExecutionError.invalidInvocation }
            }
            delegation = role == "writer" ? input.context.delegationID : nil
        } else {
            role = input.executionOwner?.endpoint ?? credential.typeName
            delegation = nil
        }
        let ledger = try TaskLedger.resolve(field, role: role, installation: installation)
        let replacing = installation != nil && input.executionOwner == nil
        try await ledger.commit(
            field, delegation: delegation, requestID: input.context.replyRequestID, change: change,
            allowMissing: replacing)
        _ = try state.owner()
    }

    @MainActor package static func hasWork(_ credential: OwnerCredential?) throws -> Bool {
        guard let credential else { return false }
        return try AgentTaskState.hasWork(Requests.States.list, credential: credential)
    }

    @MainActor package static func interrupt(
        _ credential: OwnerCredential?, delegation: String, reason: String,
        cancelled: Bool = false
    ) async throws {
        guard let credential else { return }
        try await AgentTaskState.interrupt(
            Requests.States.list, credential: credential,
            delegation: delegation, reason: reason, cancelled: cancelled)
    }

    private static func validated(_ value: String, key: String) throws -> String {
        try ActionArguments([key: value]).requiredString(key, maximumUTF8Bytes: 4096)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The installation projects both owners independently of execution leases.
@MainActor private final class TaskInstallation {
    let repository: any AgentTaskRepository
    private let assistant: ObjectIdentifier
    private let writer: ObjectIdentifier
    private let present: @MainActor @Sendable (TaskActivity) -> Void
    private var visible: [String: ActiveAgentTask] = [:]
    private var running = false
    private var pending = 0
    private var drained: CheckedContinuation<Void, Never>?

    nonisolated init(
        repository: any AgentTaskRepository, assistant: ObjectIdentifier, writer: ObjectIdentifier,
        present: @escaping @MainActor @Sendable (TaskActivity) -> Void
    ) {
        self.repository = repository
        self.assistant = assistant
        self.writer = writer
        self.present = present
    }

    func role(_ credential: OwnerCredential) throws -> String {
        if credential.typeID == assistant { return "assistant" }
        if credential.typeID == writer { return "writer" }
        throw ActionExecutionError.invalidInvocation
    }

    func start(owners: OwnerRegistry) throws {
        guard !running else { return }
        let saved = try repository.active(agent: "assistant")
        // A Writer task belongs to a delegation whose execution grant ended with the old process.
        try repository.interruptActive(agent: "writer", reason: "Runtime interrupted")
        if let saved {
            let field = try AgentTaskState(AgentTaskActionApp.Requests.States.list, registry: owners, type: assistant)
            let ledger = try TaskLedger.resolve(field, role: "assistant", installation: self)
            ledger.restore(saved, field: field)
        }
        running = true
    }

    func begin() throws {
        guard running else { throw NodeError.unavailable }
        pending += 1
    }

    func release() {
        pending -= 1
        if pending == 0 {
            drained?.resume()
            drained = nil
        }
    }

    func stop() async throws {
        guard running else { return }
        running = false
        if pending != 0 { await withCheckedContinuation { drained = $0 } }
        visible.removeAll()
        present(.init())
        try repository.interruptActive(agent: "writer", reason: "Runtime interrupted")
    }

    func publish(_ task: ActiveAgentTask?, role: String) {
        visible[role] = task
        present(.init(tasks: ["assistant", "writer"].compactMap { visible[$0] }))
    }
}

/// A single running task belongs to each private list. The Writer delegation fences late reports.
@MainActor private final class TaskLedger: AgentTaskRuntime {
    private var active: ActiveAgentTask?
    private var delegation: String?
    private let role: String
    private let installation: TaskInstallation?
    private let repository: any AgentTaskRepository

    private init(role: String, installation: TaskInstallation?) {
        self.role = role
        self.installation = installation
        repository = installation?.repository ?? MemoryAgentTaskRepository()
    }

    static func resolve(_ field: AgentTaskState, role: String, installation: TaskInstallation?) throws -> TaskLedger {
        guard let ledger = field.runtime as? TaskLedger else {
            return TaskLedger(role: role, installation: installation)
        }
        guard ledger.installation === installation else { throw NodeError.staleReference }
        return ledger
    }

    func restore(_ record: AgentTaskRecord, field: AgentTaskState) {
        publish(ActiveAgentTask(id: record.id, agent: record.agent, requirements: record.requirements), field: field)
    }

    private func publish(_ task: ActiveAgentTask?, field: AgentTaskState) {
        active = task
        field.publish(task.map { [$0] } ?? [], runtime: self)
        installation?.publish(task, role: role)
    }

    func interrupt(_ field: AgentTaskState, delegation: String, reason: String, cancelled: Bool) async throws {
        guard active != nil, self.delegation == delegation else { return }
        let detail = String(reason.prefix(512))
        try await commit(
            field, delegation: delegation, requestID: nil,
            change: .end(cancelled ? .cancelled(detail) : .failed(detail)))
    }

    enum Change {
        case append(String)
        case end(AgentTaskOutcome)
    }

    func commit(
        _ field: AgentTaskState, delegation: String?, requestID: String?, change: Change, allowMissing: Bool = false
    ) async throws {
        if active != nil, self.delegation != delegation { throw NodeError.staleReference }
        try installation?.begin()
        defer { installation?.release() }
        switch change {
        case .append(let text):
            let record = try await repository.updateRecord(agent: role, text: text, requestID: requestID)
            self.delegation = delegation
            restore(record, field: field)
        case .end(let outcome):
            guard let active else {
                if allowMissing { return }
                throw NodeError.missingValue
            }
            try await repository.end(agent: role, id: active.id, outcome: outcome, requestID: requestID)
            self.delegation = nil
            publish(nil, field: field)
        }
    }
}
