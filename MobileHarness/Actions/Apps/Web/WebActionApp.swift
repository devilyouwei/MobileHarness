import Foundation
import FunctionContracts
import UI

@Node(path: "Web", doc: "Web")
public final class WebActionApp: CapabilityModule, CompiledActionApp {
    static func modules(using host: ActionAppHost) -> [any CapabilityModule] {
        [
            WebActionApp(
                page: host.web.map { BrowserPage(web: $0) },
                view: host.ui.map { WebView(ui: $0) })
        ]
    }

    private let pageSource: BrowserPage?
    private let viewSource: WebView?
    init(
        page: BrowserPage? = nil,
        view: WebView? = nil
    ) {
        self.pageSource = page
        self.viewSource = view
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "tap", "browse", "snapshot", "inspect", "navigate": return pageSource != nil
            default: return false
            }
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "screenshot": return pageSource != nil
            case "pages": return viewSource != nil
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

}
