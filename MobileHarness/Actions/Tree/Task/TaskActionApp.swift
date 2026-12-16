import Foundation
import FunctionContracts

@Node(path: "Task", doc: "Task")
public final class TaskActionApp: CapabilityModule, CompiledActionApp {
    public init() {}
    static func bind() -> ActionAppBinding {
        .init(TaskActionApp.self, [TaskActionApp()])
    }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(
        name: "list",
        type: .array(
            .object([
                .init(name: "id", doc: "", type: .string),
                .init(name: "agent", doc: "", type: .string),
                .init(name: "requirements", doc: "", type: .array(.string)),
            ])))
    public func list() async throws -> MultimodalContextSnapshot {
        throw DependencySlot.tasks.missing
    }

    @Action(name: "update")
    public func update(@Inject(.agent.tasks) _ tasks: any TaskAccess, text: String) async throws {
        try await tasks.update(text: Self.validated(text, key: "text"))
    }

    @Action(name: "finish")
    public func finish(@Inject(.agent.tasks) _ tasks: any TaskAccess, summary: String) async throws {
        try await tasks.finish(summary: Self.validated(summary, key: "summary"))
    }

    @Action(name: "cancel")
    public func cancel(@Inject(.agent.tasks) _ tasks: any TaskAccess, reason: String) async throws {
        try await tasks.cancel(reason: Self.validated(reason, key: "reason"))
    }

    private static func validated(_ value: String, key: String) throws -> String {
        try ActionArguments([key: value]).requiredString(key, maximumUTF8Bytes: 4096)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
