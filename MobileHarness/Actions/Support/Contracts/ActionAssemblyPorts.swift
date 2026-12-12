@MainActor
public struct ActionAssemblyRequest<
    Conversations: Sendable, Failures: Sendable, Artifacts: Sendable, Conversation: Sendable
> {
    public let manualMotorControllers: Set<String>
    public let sessionID: String
    public let conversations: Conversations
    public let failures: Failures
    public let maintenance: ActionMaintenancePorts<Artifacts>
    public let summarizeTitle: @Sendable (Conversation) async throws -> String
    public let titlePositions: @Sendable (Int) -> [Int]
    public let foregroundTasks: (any ForegroundTaskAccess)?
    public let speaking: (any SpeakingPolicyAccess)?
    public let messenger: (any PeerMessageSending)?
    public init(
        sessionID: String, manualMotorControllers: Set<String> = [], conversations: Conversations,
        failures: Failures, maintenance: ActionMaintenancePorts<Artifacts>,
        summarizeTitle: @escaping @Sendable (Conversation) async throws -> String,
        titlePositions: @escaping @Sendable (Int) -> [Int], foregroundTasks: (any ForegroundTaskAccess)? = nil,
        speaking: (any SpeakingPolicyAccess)? = nil,
        messenger: (any PeerMessageSending)? = nil
    ) {
        self.manualMotorControllers = manualMotorControllers
        self.sessionID = sessionID
        self.conversations = conversations
        self.failures = failures
        self.maintenance = maintenance
        self.summarizeTitle = summarizeTitle
        self.titlePositions = titlePositions
        self.foregroundTasks = foregroundTasks
        self.speaking = speaking
        self.messenger = messenger
    }
}
