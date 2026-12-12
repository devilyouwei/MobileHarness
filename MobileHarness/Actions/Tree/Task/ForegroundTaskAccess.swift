public struct ForegroundTaskSnapshot: Codable, Sendable {
    public let id: String
    public let goal: String
    public let status: String

    public init(id: String, goal: String, status: String) {
        self.id = id
        self.goal = goal
        self.status = status
    }
}

/// Access to the running host’s foreground task and its committed snapshot.
public protocol ForegroundTaskAccess: Sendable {
    var foregroundTaskChanges: ActionStateChanges? { get }
    func currentTask() async throws -> ForegroundTaskSnapshot?
    func beginTask(goal: String, previousSummary: String?, input: any FunctionInput) async throws
    func finishTask(summary: String, input: any FunctionInput) async throws
}

extension ForegroundTaskAccess {
    public var foregroundTaskChanges: ActionStateChanges? { nil }
}
