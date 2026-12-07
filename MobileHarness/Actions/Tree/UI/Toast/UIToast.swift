import FunctionContracts

@Node(path: "UI.Toast", doc: "UI.Toast")
public final class UIToast: CapabilityModule {
    private let source: HomeNotices
    init(notices: HomeNotices) { source = notices }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(name: "visible", type: Optional<ToastInfo>.stateSchema)
    public func visible() async throws -> MultimodalContextSnapshot {
        return try await source.visible()
    }

    @Action(name: "show", parameters: [.init("text")])
    public func show(invocation: any FunctionInput) async throws -> String {
        return try await source.showToast(invocation: invocation)
    }

    @Action(name: "dismiss", parameters: [.init("id")])
    public func dismiss(invocation: any FunctionInput) async throws {
        try await source.dismissToast(invocation: invocation)
    }

    @Action(name: "inspect")
    public func inspect(invocation: any FunctionInput) async throws -> String {
        return try await source.inspectToast(invocation: invocation)
    }
}
