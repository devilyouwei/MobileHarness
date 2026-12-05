import FunctionContracts

@Node(path: "Settings.Provider", doc: "Settings.Provider")
public final class SettingsProvider: CapabilityModule {
    private let providerSource: ProviderConfiguration?

    init(provider: ProviderConfiguration? = nil) {
        self.providerSource = provider
    }

    public var definitions: [ActionFunction] { providerSource == nil ? [] : nodeFunctions }

    public var appStates: [BoundAppState] { providerSource == nil ? [] : nodeStates }

    @State(name: "confirmed", type: Optional<ConfirmedProvider>.stateSchema)
    public func confirmed() async throws -> MultimodalContextSnapshot {
        guard let providerSource else { throw ActionExecutionError.invalidInvocation }
        return try await ActionStateProjection.snapshot(providerSource.confirmed())
    }

    @Action(name: "discoverModels", parameters: [.init("requestID")], timeout: .seconds(60))
    public func discoverModels(invocation: any FunctionInput) async throws -> String {
        guard let source = providerSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.discoverModels(invocation: invocation)
    }

    @Action(name: "restoreSettings", parameters: [.init("requestID")], timeout: .seconds(60))
    public func restoreSettings(invocation: any FunctionInput) async throws {
        guard let source = providerSource else { throw ActionExecutionError.invalidInvocation }
        try await source.restoreSettings(invocation: invocation)
    }

    @Action(name: "saveSettings", parameters: [.init("requestID")], timeout: .seconds(60))
    public func saveSettings(invocation: any FunctionInput) async throws {
        guard let source = providerSource else { throw ActionExecutionError.invalidInvocation }
        try await source.saveSettings(invocation: invocation)
    }
}
