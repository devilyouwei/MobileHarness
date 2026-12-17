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

package enum TaskMutation: Sendable {
    case update(String)
    case finish(String)
    case cancel(String)
}

/// The task service reports the committed record. State reads never query the repository.
package enum TaskReceipt: Sendable {
    case active(ActiveAgentTask)
    case ended(String)

    package func applying(to current: [ActiveAgentTask]) -> [ActiveAgentTask] {
        var result = current
        switch self {
        case .active(let record):
            if let index = result.firstIndex(where: { $0.id == record.id }) {
                result[index] = record
            } else {
                result.append(record)
            }
        case .ended(let id):
            result.removeAll { $0.id == id }
        }
        return result
    }
}

package protocol AgentTaskWriting: AnyObject, Sendable {
    func changeTask(_ change: TaskMutation, input: any FunctionInput) async throws -> TaskReceipt
}

package typealias TaskCommit = @Sendable (TaskMutation, any FunctionInput) async throws -> TaskReceipt

extension ActiveAgentTask {
    /// Runtime termination can settle work outside a model invocation.
    @MainActor package static func retire<N>(
        _ id: String, from key: StateKey<N, [Self]>, credential: OwnerCredential
    ) throws {
        try credential.check()
        let cell = try credential.domain.cell(key.path) { [Self]() }
        let remaining = TaskReceipt.ended(id).applying(to: cell.value)
        if remaining != cell.value {
            cell.value = remaining
            cell.changes.publish()
        }
    }
}
