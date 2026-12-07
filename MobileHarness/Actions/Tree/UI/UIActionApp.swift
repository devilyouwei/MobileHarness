import Foundation
import FunctionContracts
import UI

@Node(path: "UI", doc: "UI")
public final class UIActionApp: CapabilityModule, CompiledActionApp {

    static func modules(using host: ActionAppHost) -> [any CapabilityModule] {
        [
            UIActionApp(
                windows: (host.windows != nil || host.presentationInteraction != nil)
                    ? HomeWindows(controls: host.windows, presentation: host.presentationInteraction) : nil,
                notices: host.presentationInteraction.map { HomeNotices(source: $0) },
                snapshots: host.presentationInteraction.map { PresentationSnapshots(source: $0, ui: host.ui) },
                activities: host.island.map { IslandActivities(island: $0, ui: host.ui) })
        ]
    }

    private let windowsSource: HomeWindows?
    private let noticesSource: HomeNotices?
    private let snapshotsSource: PresentationSnapshots?
    private let activitiesSource: IslandActivities?
    init(
        windows: HomeWindows? = nil,
        notices: HomeNotices? = nil,
        snapshots: PresentationSnapshots? = nil,
        activities: IslandActivities? = nil
    ) {
        self.windowsSource = windows
        self.noticesSource = notices
        self.snapshotsSource = snapshots
        self.activitiesSource = activities
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "resize", "operate", "focus", "minimize", "maximize", "restore", "move", "close", "snapshot", "tap",
                "swipe", "inspect":
                return windowsSource != nil && windowsSource?.supportsAction(function.path.function) == true
            case "showToast", "dismissToast", "inspectToast": return noticesSource != nil
            case "presentActivity", "endActivity", "setActivityPresentation": return activitiesSource != nil
            default: return false
            }
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "windows", "components": return windowsSource != nil && windowsSource?.supportsState == true
            case "toast": return noticesSource != nil
            case "navigation", "screenshots": return snapshotsSource != nil
            case "island": return activitiesSource != nil
            default: return false
            }
        }
    }

    @State(name: "island", type: .optional(IslandFacts.stateSchema))
    public func island() async throws -> MultimodalContextSnapshot {
        guard let source = activitiesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(
        name: "presentActivity",
        parameters: [
            .init("activityID", type: .string, required: false), .init("revision", type: .string, required: true),
            .init("content", type: .string, required: true),
        ], timeout: .seconds(5))
    public func presentActivity(invocation: any FunctionInput) async throws -> String {
        guard let source = activitiesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.present(invocation: invocation)
    }

    @Action(
        name: "endActivity",
        parameters: [
            .init("activityID", type: .string, required: true), .init("revision", type: .string, required: true),
        ], timeout: .seconds(5))
    public func endActivity(invocation: any FunctionInput) async throws -> String {
        guard let source = activitiesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.end(invocation: invocation)
    }

    @Action(
        name: "setActivityPresentation",
        parameters: [.init("activityID", type: .string, required: true), .init("size", type: .string, required: true)],
        timeout: .seconds(5))
    public func setActivityPresentation(invocation: any FunctionInput) async throws -> String {
        guard let source = activitiesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.setPresentation(invocation: invocation)
    }

    @State(name: "navigation", type: .optional(NavigationFacts.stateSchema))
    public func navigation() async throws -> MultimodalContextSnapshot {
        guard let source = snapshotsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.navigation()
    }

    @State(name: "screenshots", type: .array(.image))
    public func screenshots() async throws -> MultimodalContextSnapshot {
        guard let source = snapshotsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.screenshots()
    }

    @State(name: "toast", type: Optional<ToastInfo>.stateSchema)
    public func toast() async throws -> MultimodalContextSnapshot {
        guard let source = noticesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.visible()
    }

    @Action(name: "showToast", parameters: [.init("text")])
    public func showToast(invocation: any FunctionInput) async throws -> String {
        guard let source = noticesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.showToast(invocation: invocation)
    }

    @Action(name: "dismissToast", parameters: [.init("id")])
    public func dismissToast(invocation: any FunctionInput) async throws {
        guard let source = noticesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.dismissToast(invocation: invocation)
    }

    @Action(name: "inspectToast")
    public func inspectToast(invocation: any FunctionInput) async throws -> String {
        guard let source = noticesSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.inspectToast(invocation: invocation)
    }

    @State(name: "windows", type: [WindowInfo].stateSchema)
    public func windows() async throws -> MultimodalContextSnapshot {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.windowList()
    }

    @State(name: "components", type: Optional<SurfaceInfo>.stateSchema)
    public func components() async throws -> MultimodalContextSnapshot {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.windowComponents()
    }

    @Action(
        name: "resize",
        parameters: [.init("windowID"), .init("width", type: .number), .init("height", type: .number)],
        timeout: .seconds(30))
    public func resize(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.resize(invocation: invocation)
    }

    @Action(
        name: "operate",
        parameters: [
            .init("snapshotID"), .init("componentID"),
            .init("operation", values: ["activate", "setText", "select", "setToggle", "setZoom"]),
            .init("value", required: false),
        ])
    public func operate(invocation: any FunctionInput) async throws -> String {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.operate(invocation: invocation)
    }

    @Action(
        name: "focus",
        parameters: [.init("windowID", type: .string, required: true)],
        timeout: .seconds(60))
    public func focus(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.focus(invocation: invocation)
    }

    @Action(
        name: "minimize",
        parameters: [.init("windowID", type: .string, required: true)],
        timeout: .seconds(60))
    public func minimize(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.minimize(invocation: invocation)
    }

    @Action(
        name: "maximize",
        parameters: [.init("windowID", type: .string, required: true)],
        timeout: .seconds(60))
    public func maximize(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.maximize(invocation: invocation)
    }

    @Action(
        name: "restore",
        parameters: [.init("windowID", type: .string, required: true)],
        timeout: .seconds(60))
    public func restore(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.restore(invocation: invocation)
    }

    @Action(
        name: "move",
        parameters: [
            .init("windowID", type: .string, required: true), .init("x", type: .number, required: true),
            .init("y", type: .number, required: true),
        ], timeout: .seconds(60))
    public func move(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.move(invocation: invocation)
    }

    @Action(
        name: "close",
        parameters: [.init("windowID", type: .string, required: true)],
        timeout: .seconds(60))
    public func close(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.close(invocation: invocation)
    }

    @Action(
        name: "snapshot",
        parameters: [.init("windowID", type: .string, required: true)],
        timeout: .seconds(30))
    public func snapshot(invocation: any FunctionInput) async throws -> String {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.snapshot(invocation: invocation)
    }

    @Action(
        name: "tap",
        parameters: [
            .init("snapshotID", type: .string, required: true), .init("x", type: .number, required: true),
            .init("y", type: .number, required: true),
        ], timeout: .seconds(30))
    public func tap(invocation: any FunctionInput) async throws -> String {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.tap(invocation: invocation)
    }

    @Action(
        name: "swipe",
        parameters: [
            .init("snapshotID", type: .string, required: true), .init("x", type: .number, required: true),
            .init("y", type: .number, required: true), .init("direction", type: .string, required: true),
        ], timeout: .seconds(30))
    public func swipe(invocation: any FunctionInput) async throws -> String {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.swipe(invocation: invocation)
    }

    @Action(name: "inspect")
    public func inspect(invocation: any FunctionInput) async throws -> String {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.inspectWindows(invocation: invocation)
    }

}
