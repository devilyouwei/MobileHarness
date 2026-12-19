public struct ActiveAgentTask: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let agent: String
    public let requirements: [String]
    public init(id: String, agent: String, requirements: [String]) {
        self.id = id
        self.agent = agent
        self.requirements = requirements
    }
}

/// The task runtime shares the lifetime and serialization gate of its private State.
@MainActor package struct AgentTaskState {
    private let cell: StateCell<[ActiveAgentTask]>
    package init<N>(_ key: StateKey<N, [ActiveAgentTask]>, state: ActionStateContext) throws {
        let (field, owner) = try state.resolve(key)
        guard owner != nil else { throw ActionExecutionError.invalidInvocation }
        cell = field
    }

    package init<N>(_ key: StateKey<N, [ActiveAgentTask]>, registry: OwnerRegistry, type: ObjectIdentifier) throws {
        cell = try registry.initialDomain(for: type).cell(key.path) { [ActiveAgentTask]() }
    }

    private init<N>(_ key: StateKey<N, [ActiveAgentTask]>, credential: OwnerCredential) throws {
        try credential.check()
        cell = try credential.domain.cell(key.path) { [ActiveAgentTask]() }
    }

    package static func hasWork<N>(_ key: StateKey<N, [ActiveAgentTask]>, credential: OwnerCredential) throws -> Bool {
        let field = try Self(key, credential: credential)
        return field.cell.committing || !field.cell.value.isEmpty
    }

    package static func interrupt<N>(
        _ key: StateKey<N, [ActiveAgentTask]>, credential: OwnerCredential,
        delegation: String, reason: String, cancelled: Bool
    ) async throws {
        let field = try Self(key, credential: credential)
        try field.begin()
        defer { field.release() }
        guard let runtime = field.runtime else { return }
        try await runtime.interrupt(
            field, delegation: delegation, reason: reason, cancelled: cancelled)
    }

    package var runtime: (any AgentTaskRuntime)? { cell.runtime as? any AgentTaskRuntime }
    package func begin() throws {
        guard !cell.committing else { throw ActionExecutionError.invalidInvocation }
        cell.committing = true
    }
    package func release() { cell.committing = false }
    package func publish(_ list: [ActiveAgentTask], runtime: any AgentTaskRuntime) {
        cell.runtime = runtime
        guard list != cell.value else { return }
        cell.value = list
        cell.changes.publish()
    }
}

/// A credential alone can report an interruption, but cannot acquire the State writer.
@MainActor package protocol AgentTaskRuntime: Sendable {
    func interrupt(_ field: AgentTaskState, delegation: String, reason: String, cancelled: Bool)
        async throws
}
