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
