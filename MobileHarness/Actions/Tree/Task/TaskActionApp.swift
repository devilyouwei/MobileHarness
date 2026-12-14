import Foundation
import FunctionContracts

@Node(path: "Task", doc: "Task")
public final class TaskActionApp: CapabilityModule, CompiledActionApp {
    static func bind() -> ActionAppBinding {
        .init(TaskActionApp.self, [TaskActionApp()])
    }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(
        name: "current",
        type: .optional(
            .object([
                .init(name: "id", doc: "", type: .string),
                .init(name: "goal", doc: "", type: .string),
                .init(name: "status", doc: "", type: .string),
            ])))
    public func current() async throws -> MultimodalContextSnapshot {
        throw DependencySlot.tasks.missing
    }

    @Action(name: "begin")
    public func begin(
        @Inject(.agent.tasks) _ tasks: any TaskAccess, goal: String, previousSummary: String?
    ) async throws {
        let goal = try Self.validated(goal, key: "goal")
        guard goal.utf8.count <= 1024 else { throw ActionArguments.ValidationError.invalidValue("goal") }
        try await tasks.begin(
            goal: goal, previousSummary: previousSummary.map { try Self.validated($0, key: "previousSummary") })
    }

    @Action(name: "finish")
    public func finish(@Inject(.agent.tasks) _ tasks: any TaskAccess, summary: String) async throws {
        try await tasks.finish(summary: Self.validated(summary, key: "summary"))
    }

    private static func validated(_ value: String, key: String) throws -> String {
        try ActionArguments([key: value]).requiredString(key, maximumUTF8Bytes: 4096)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
