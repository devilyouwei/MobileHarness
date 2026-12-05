import FunctionContracts

public final class BrowserPage: Sendable {
    private let web: any WebCapability

    public init(web: any WebCapability) { self.web = web }

    func screenshot() async throws -> MultimodalContextSnapshot { try await web.screenshotSnapshot() }

    public func tap(invocation: any FunctionInput) async throws -> String {
        try await web.perform("tap", invocation: invocation)
    }

    public func browse(invocation: any FunctionInput) async throws -> String {
        try await web.perform("browse", invocation: invocation)
    }

    public func snapshot(invocation: any FunctionInput) async throws -> String {
        try await web.perform("snapshot", invocation: invocation)
    }

    public func inspect(invocation: any FunctionInput) async throws -> String {
        try await web.perform("inspect", invocation: invocation)
    }

    public func navigate(invocation: any FunctionInput) async throws -> String {
        try await web.perform("navigate", invocation: invocation)
    }
}
