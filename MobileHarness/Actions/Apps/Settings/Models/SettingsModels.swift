import FunctionContracts

@Node(path: "Settings.Models", doc: "Settings.Models")
public final class SettingsModels: CapabilityModule {
    private let resourcesSource: ResourceModels?
    private let resourceViewSource: SettingsResourcesView?

    init(resources: ResourceModels? = nil, view: SettingsResourcesView? = nil) {
        self.resourcesSource = resources
        self.resourceViewSource = view
    }

    public var definitions: [ActionFunction] { resourcesSource == nil ? [] : nodeFunctions }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            state.declaration.path == Self.inventoryState.declaration.path
                ? resourcesSource != nil : resourceViewSource != nil
        }
    }

    @State(name: "inventory", type: ModelInventoryFacts.stateSchema)
    public func inventory() async throws -> MultimodalContextSnapshot {
        guard let resourcesSource else { throw ActionExecutionError.invalidInvocation }
        let inventory = try await resourcesSource.currentInventory()
        return try ActionStateProjection.snapshot(ModelInventoryFacts(inventory))
    }

    @State(name: "resources", type: SettingsResourcesViewFacts.stateSchema)
    public func resources() async throws -> MultimodalContextSnapshot {
        guard let source = resourceViewSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(
        name: "snapshotResources", parameters: [],
        timeout: .seconds(60))
    public func snapshotResources(invocation: any FunctionInput) async throws -> String {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.snapshotResources(invocation: invocation)
    }

    @Action(name: "restoreSource", timeout: .seconds(60))
    public func restoreSource(invocation: any FunctionInput) async throws -> String {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.restoreSource(invocation: invocation)
    }

    @Action(
        name: "saveSource",
        parameters: [
            .init("endpoint"), .init("allowsCellular", type: .boolean), .init("recognition", type: .boolean),
            .init("synthesis", type: .boolean), .init("decision", type: .boolean, required: false),
            .init("vadOnsetWindows", type: .integer, required: false),
            .init("vadThreshold", type: .number, required: false),
            .init("enhancement", type: .boolean, required: false),
            .init("keywordInterrupt", type: .boolean, required: false), .init("speechModels", required: false),
            .init("synthesisVoice", required: false), .init("keywordThreshold", type: .number, required: false),
        ], timeout: .seconds(60))
    public func saveSource(invocation: any FunctionInput) async throws -> String {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.saveSource(invocation: invocation)
    }

    @Action(
        name: "configureSpeech",
        parameters: [
            .init("recognition", type: .boolean), .init("synthesis", type: .boolean),
            .init("speechModels", required: false), .init("synthesisVoice", required: false),
        ], timeout: .seconds(60))
    public func configureSpeech(invocation: any FunctionInput) async throws {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.configureSpeech(invocation: invocation)
    }

    @Action(
        name: "download",
        parameters: [
            .init("id", type: .string, required: true), .init("endpoint", type: .string, required: true),
            .init("allowsCellular", type: .string, required: true, values: ["true", "false"]),
        ], timeout: .seconds(60))
    public func download(invocation: any FunctionInput) async throws {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.download(invocation: invocation)
    }

    @Action(
        name: "cancel",
        parameters: [.init("id", type: .string, required: true)], timeout: .seconds(60))
    public func cancel(invocation: any FunctionInput) async throws {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.cancel(invocation: invocation)
    }

    @Action(name: "remove", parameters: [.init("id")], timeout: .seconds(60))
    public func remove(invocation: any FunctionInput) async throws {
        guard let source = resourcesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.remove(invocation: invocation)
    }
}
