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
