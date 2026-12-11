import Foundation
import FunctionContracts

@Node(path: "Task", doc: "Task")
public final class TaskActionApp: CapabilityModule, CompiledActionApp {
    static func bind(
        foregroundTasks: (any ForegroundTaskAccess)?
    ) -> ActionAppBinding {
        guard let tasks = foregroundTasks else { return .init(TaskActionApp.self, []) }
        return .init(TaskActionApp.self, [TaskActionApp(tasks: tasks)])
    }

    private let tasks: any ForegroundTaskAccess
    init(tasks: any ForegroundTaskAccess) { self.tasks = tasks }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] {
        guard let source = tasks.foregroundTaskChanges else { return nodeStates }
        return nodeStates.map { state in
            state.declaration.path.function == "current" ? state.observing(source) : state
        }
    }

    @State(
        name: "current",
        type: .optional(
            .object([
                .init(name: "id", doc: "", type: .string),
                .init(name: "goal", doc: "", type: .string),
                .init(name: "status", doc: "", type: .string),
            ])))
    public func current() async throws -> MultimodalContextSnapshot {
        try await ActionStateProjection.snapshot(tasks.currentTask())
    }

    @Action(name: "begin", parameters: [.init("goal"), .init("previousSummary", required: false)])
    public func begin(_ input: any FunctionInput) async throws {
        let args = ActionArguments(input.call.parameters)
        let goal = try args.requiredString("goal", maximumUTF8Bytes: 4096)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard goal.utf8.count <= 1024 else { throw ActionArguments.ValidationError.invalidValue("goal") }
        let previousSummary =
            input.call.parameters["previousSummary"] == nil
            ? nil
            : try args.requiredString("previousSummary", maximumUTF8Bytes: 4096)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        try await tasks.beginTask(goal: goal, previousSummary: previousSummary, input: input)
    }

    @Action(name: "finish", parameters: [.init("summary")])
    public func finish(_ input: any FunctionInput) async throws {
        let summary = try ActionArguments(input.call.parameters).requiredString("summary", maximumUTF8Bytes: 4096)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try await tasks.finishTask(summary: summary, input: input)
    }
}
