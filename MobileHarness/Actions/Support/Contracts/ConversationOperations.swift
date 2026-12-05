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

public struct SpeakingPolicySnapshot: Codable, Sendable {
    public let enabled: Bool
    public let wakeCondition: String?

    public init(enabled: Bool, wakeCondition: String?) {
        self.enabled = enabled
        self.wakeCondition = wakeCondition
    }
}

/// Conversation services bound to the running host. Reads sample its committed snapshot.
public protocol ForegroundTaskAccess: Sendable {
    var foregroundTaskChanges: ActionStateChanges? { get }
    func currentTask() async throws -> ForegroundTaskSnapshot?
    func beginTask(goal: String, previousSummary: String?, input: any FunctionInput) async throws
    func finishTask(summary: String, input: any FunctionInput) async throws
}

public protocol SpeakingPolicyAccess: Sendable {
    var speakingPolicyChanges: ActionStateChanges? { get }
    func speakingPolicy() async throws -> SpeakingPolicySnapshot
    func setSpeaking(enabled: Bool, wakeCondition: String?, input: any FunctionInput) async throws
}

extension ForegroundTaskAccess {
    public var foregroundTaskChanges: ActionStateChanges? { nil }
}

extension SpeakingPolicyAccess {
    public var speakingPolicyChanges: ActionStateChanges? { nil }
}

public protocol PeerMessageSending: Sendable {
    func send(to target: String, text: String, input: any FunctionInput) async throws
}
