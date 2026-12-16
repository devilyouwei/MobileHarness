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

public protocol AgentTaskAccess: Sendable {
    var taskChanges: ActionStateChanges? { get }
    func activeTasks() async throws -> [ActiveAgentTask]
    func updateTask(text: String, input: any FunctionInput) async throws
    func finishTask(summary: String, input: any FunctionInput) async throws
    func cancelTask(reason: String, input: any FunctionInput) async throws
}

extension AgentTaskAccess {
    public var taskChanges: ActionStateChanges? { nil }
}
