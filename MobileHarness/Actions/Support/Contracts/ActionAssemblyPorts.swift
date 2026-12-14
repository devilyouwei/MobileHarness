/// Host-owned inputs required to assemble the installed Apps.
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
    public init(
        sessionID: String, manualMotorControllers: Set<String> = [], conversations: Conversations,
        failures: Failures, maintenance: ActionMaintenancePorts<Artifacts>,
        summarizeTitle: @escaping @Sendable (Conversation) async throws -> String,
        titlePositions: @escaping @Sendable (Int) -> [Int]
    ) {
        self.manualMotorControllers = manualMotorControllers
        self.sessionID = sessionID
        self.conversations = conversations
        self.failures = failures
        self.maintenance = maintenance
        self.summarizeTitle = summarizeTitle
        self.titlePositions = titlePositions
    }
}

/// Typed native controls returned alongside the configured host capabilities.
@MainActor
public struct ActionUIFacades<Camera, History, Resources, Bluetooth, Settings, ResourceOperations> {
    public let camera: Camera
    public let history: History
    public let resources: Resources
    public let bluetooth: Bluetooth
    public let settings: Settings
    public let resourceOperations: ResourceOperations
    public let resourcesPresented: @MainActor () -> Void
    public init(
        camera: Camera, history: History, resources: Resources, bluetooth: Bluetooth, settings: Settings,
        resourceOperations: ResourceOperations,
        resourcesPresented: @escaping @MainActor () -> Void
    ) {
        self.camera = camera
        self.history = history
        self.resources = resources
        self.bluetooth = bluetooth
        self.settings = settings
        self.resourceOperations = resourceOperations
        self.resourcesPresented = resourcesPresented
    }
}
