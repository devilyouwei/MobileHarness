import Foundation
import FunctionContracts
import StorageCore
import UI

@Node(path: "Web", doc: "Web")
public final class WebActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .all

    static func bind(
        web: (any WebCapability)?,
        ui: UIContainer?,
        workspaceRenderer: (any WorkspaceRendering)?
    ) -> ActionAppBinding {
        .init(
            WebActionApp.self,
            [
                WebActionApp(
                    page: web.map { BrowserPage(web: $0) },
                    view: ui.map { WebView(ui: $0) }, workspaces: workspaceRenderer)
            ])
    }

    private let pageSource: BrowserPage?
    private let viewSource: WebView?
    private let workspaceSource: (any WorkspaceRendering)?
    init(
        page: BrowserPage? = nil,
        view: WebView? = nil,
        workspaces: (any WorkspaceRendering)? = nil
    ) {
        self.pageSource = page
        self.viewSource = view
        self.workspaceSource = workspaces
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "tap", "browse", "snapshot", "inspect", "navigate": return pageSource != nil
            case "openWorkspace", "renderWorkspace", "previewWorkspace", "closeWorkspace":
                return workspaceSource != nil
            default: return false
            }
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "screenshot": return pageSource != nil
            case "pages": return viewSource != nil
            case "workspaces": return workspaceSource != nil
            default: return false
            }
        }
    }

    @State(name: "pages", type: WebViewFacts.stateSchema)
    public func pages() async throws -> MultimodalContextSnapshot {
        guard let source = viewSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "screenshot", type: .optional(.image))
    public func screenshot() async throws -> MultimodalContextSnapshot {
        guard let source = pageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.screenshot()
    }

    @Action(
        name: "tap",
        parameters: [
            .init("snapshotID", type: .string, required: true), .init("x", type: .number, required: true),
            .init("y", type: .number, required: true),
        ], timeout: .seconds(30))
    public func tap(invocation: any FunctionInput) async throws -> String {
        guard let source = pageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.tap(invocation: invocation)
    }

    @Action(
        name: "browse",
        parameters: [.init("url", type: .string, required: true), .init("windowID", required: false)],
        timeout: .seconds(60))
    public func browse(invocation: any FunctionInput) async throws -> String {
        guard let source = pageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.browse(invocation: invocation)
    }

    @Action(
        name: "snapshot", parameters: [.init("windowID", type: .string, required: false)],
        timeout: .seconds(60))
    public func snapshot(invocation: any FunctionInput) async throws -> String {
        guard let source = pageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.snapshot(invocation: invocation)
    }

    @Action(
        name: "inspect", parameters: [.init("windowID", type: .string, required: false)],
        timeout: .seconds(30))
    public func inspect(invocation: any FunctionInput) async throws -> String {
        guard let source = pageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.inspect(invocation: invocation)
    }

    @Action(
        name: "navigate",
        parameters: [
            .init("windowID", type: .string, required: false), .init("command", type: .string, required: true),
        ], timeout: .seconds(60))
    public func navigate(invocation: any FunctionInput) async throws -> String {
        guard let source = pageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.navigate(invocation: invocation)
    }

    // MARK: Workspace render windows

    @State(name: "workspaces", type: [WebWorkspaceFacts].stateSchema)
    public func workspaces() async throws -> MultimodalContextSnapshot {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try ActionStateProjection.snapshot(await source.workspaceFacts())
    }

    @Action(name: "openWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func openWorkspace(invocation: any FunctionInput) async throws -> String {
        try await renderer().open(try Self.workspace(invocation))
    }

    @Action(name: "renderWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func renderWorkspace(invocation: any FunctionInput) async throws -> String {
        try await renderer().render(try Self.workspace(invocation))
    }

    @Action(name: "previewWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func previewWorkspace(invocation: any FunctionInput) async throws -> String {
        try await renderer().preview(try Self.workspace(invocation))
    }

    @Action(name: "closeWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func closeWorkspace(invocation: any FunctionInput) async throws -> String {
        let id = try Self.workspace(invocation)
        try await renderer().close(id)
        return String(
            decoding: try JSONEncoder().encode(["workspaceID": id.rawValue, "status": "closed"]), as: UTF8.self)
    }

    private func renderer() throws -> any WorkspaceRendering {
        guard let workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return workspaceSource
    }

    private static func workspace(_ invocation: any FunctionInput) throws -> WorkspaceID {
        guard let raw = invocation.call.parameters["workspaceID"], let id = WorkspaceID(rawValue: raw) else {
            throw ActionExecutionFailure(code: .invalidArguments, message: "workspaceID must be workspace_N.")
        }
        return id
    }
}
