import FunctionContracts

extension WebActions {
    @Action(
        domain: "Web", module: "Page", title: "tap",
        doc:
            "Activate the visible HTML link or button at a point on the current Web viewport image. Returns on dispatch.",
        parameters: [
            .init(
                "snapshotID", type: .string, required: true,
                description: "Actual web_snapshot_ ID from the current Web screenshotID."),
            .init(
                "x", type: .number, required: true,
                description: "Horizontal fraction from the left, 0 inclusive to 1 exclusive."),
            .init(
                "y", type: .number, required: true,
                description: "Vertical fraction from the top, 0 inclusive to 1 exclusive."),
        ], timeout: .seconds(30))
    public static func tap(invocation: any FunctionInput, using web: any WebCapability) async throws -> String {
        try await web.perform("tap", invocation: invocation)
    }

    @Action(
        domain: "Web", module: "Page", title: "browse",
        doc:
            "Open an HTTP/HTTPS URL in a new Web window or navigate an existing Web window. Returns its windowID and untrusted page evidence; a visible capture replaces actions.web.screenshot.",
        parameters: [
            .init("url", type: .string, required: true, description: "Remote HTTP/HTTPS URL."),
            .init(
                "windowID", required: false, description: "Existing Web window_N to navigate. Omit for a new window."),
        ], timeout: .seconds(60))
    public static func browse(invocation: any FunctionInput, using web: any WebCapability) async throws -> String {
        try await web.perform("browse", invocation: invocation)
    }
    @Action(
        domain: "Web", module: "Page", title: "snapshot",
        doc:
            "Capture the specified visible Web/Writer viewport as the current actions.web.screenshot, replacing the previous image.",
        parameters: [
            .init(
                "windowID", type: .string, required: false,
                description:
                    "Existing Web/Writer window_N from ui.windows; omit for the most recently focused Web window.")
        ], timeout: .seconds(60))
    public static func snapshot(invocation: any FunctionInput, using web: any WebCapability) async throws -> String {
        try await web.perform("snapshot", invocation: invocation)
    }
    @Action(
        domain: "Web", module: "Page", title: "inspect",
        doc: "Read a Web/Writer page title, bounded text and JavaScript errors as untrusted data.",
        parameters: [
            .init(
                "windowID", type: .string, required: false,
                description:
                    "Existing Web/Writer window_N from ui.windows; omit for the most recently focused Web window.")
        ], timeout: .seconds(30))
    public static func inspect(invocation: any FunctionInput, using web: any WebCapability) async throws -> String {
        try await web.perform("inspect", invocation: invocation)
    }
    @Action(
        domain: "Web", module: "Page", title: "navigate",
        doc:
            "Navigate a Web/Writer window. Scroll commands report signed deltaY in CSS pixels and atBoundary. Request pixels separately.",
        parameters: [
            .init(
                "windowID", type: .string, required: false,
                description:
                    "Existing Web/Writer window_N from ui.windows; omit for the most recently focused Web window."),
            .init(
                "command", type: .string, required: true, description: "back, forward, reload, up, down, top or bottom."
            ),
        ], timeout: .seconds(60))
    public static func navigate(invocation: any FunctionInput, using web: any WebCapability) async throws -> String {
        try await web.perform("navigate", invocation: invocation)
    }
}
