import Foundation
import FunctionContracts
import UI

@Node(path: "UI", doc: "UI")
public final class UIActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .all

    static func bind(
        windows: (any WindowControlCapability)?,
        presentationInteraction: PresentationInteraction?,
        island: (any IslandControlCapability)?,
        ui: UIContainer?
    ) -> ActionAppBinding {
        .init(
            UIActionApp.self,
            [
                UIActionApp(
                    windows: (windows != nil || presentationInteraction != nil)
                        ? HomeWindows(controls: windows, presentation: presentationInteraction) : nil,
                    snapshots: presentationInteraction.map { PresentationSnapshots(source: $0) },
                    children: [
                        island.map { UIIsland(activities: IslandActivities(island: $0, ui: ui)) },
                        presentationInteraction.map { UIToast(notices: HomeNotices(source: $0)) },
                        ui.map { ui in UINavigationObservation { NavigationFacts(reading: ui.navigation.state) } },
                    ].compactMap { $0 })
            ])
    }

    private let windowsSource: HomeWindows?
    private let snapshotsSource: PresentationSnapshots?
    private let children: [any CapabilityModule]

    init(windows: HomeWindows? = nil, snapshots: PresentationSnapshots? = nil, children: [any CapabilityModule] = []) {
        windowsSource = windows
        snapshotsSource = snapshots
        self.children = children
    }
    public static var childDefinitions: [ActionNodeDefinition] {
        [UIIsland.nodeDefinition, UIToast.nodeDefinition, UINavigationObservation.nodeDefinition]
    }
    public var definitions: [ActionFunction] {
        nodeFunctions.filter { windowsSource?.supportsAction($0.path.function) == true }
            + children.flatMap(\.definitions)
    }
    public var appStates: [BoundAppState] {
        nodeStates.filter {
            $0.declaration.path.function == "screenshots"
                ? snapshotsSource != nil : windowsSource?.supportsState == true
        } + children.flatMap(\.appStates)
    }

    @State(name: "screenshots", type: .array(.image))
    public func screenshots() async throws -> MultimodalContextSnapshot {
        guard let source = snapshotsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.screenshots()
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
        name: "window",
        parameters: [
            .init("windowID", type: .string, required: true),
            .init(
                "command", type: .string, required: true, values: ["focus", "minimize", "maximize", "restore", "close"]),
        ], timeout: .seconds(60))
    public func window(invocation: any FunctionInput) async throws {
        guard let source = windowsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.window(invocation: invocation)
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
