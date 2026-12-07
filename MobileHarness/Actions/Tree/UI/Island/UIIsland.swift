import FunctionContracts

@Node(path: "UI.Island", doc: "UI.Island")
public final class UIIsland: CapabilityModule {
    private let source: IslandActivities
    init(activities: IslandActivities) { source = activities }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(name: "current", type: .optional(IslandFacts.stateSchema))
    public func current() async throws -> MultimodalContextSnapshot {
        return try await source.current()
    }

    @Action(
        name: "present",
        parameters: [
            .init("activityID", type: .string, required: false), .init("revision", type: .string, required: true),
            .init("content", type: .string, required: true),
        ], timeout: .seconds(5))
    public func present(invocation: any FunctionInput) async throws -> String {
        return try await source.present(invocation: invocation)
    }

    @Action(
        name: "end",
        parameters: [
            .init("activityID", type: .string, required: true), .init("revision", type: .string, required: true),
        ], timeout: .seconds(5))
    public func end(invocation: any FunctionInput) async throws -> String {
        return try await source.end(invocation: invocation)
    }

    @Action(
        name: "setPresentation",
        parameters: [.init("activityID", type: .string, required: true), .init("size", type: .string, required: true)],
        timeout: .seconds(5))
    public func setPresentation(invocation: any FunctionInput) async throws -> String {
        return try await source.setPresentation(invocation: invocation)
    }
}
