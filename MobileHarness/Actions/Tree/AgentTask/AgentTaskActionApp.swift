import Foundation
import FunctionContracts

@Node(path: "AgentTask", doc: "AgentTask")
public final class AgentTaskActionApp: CapabilityModule, CompiledActionApp {
    public init() {}
    static func bind() -> ActionAppBinding {
        .init(AgentTaskActionApp.self, [AgentTaskActionApp()])
    }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(
        name: "list", scope: .owner,
        type: .array(
            .object([
                .init(name: "id", doc: "", type: .string),
                .init(name: "agent", doc: "", type: .string),
                .init(name: "requirements", doc: "", type: .array(.string)),
            ])))
    public let list: StateField<[ActiveAgentTask]> = .init { [] }

    @Action(name: "update")
    public func update(_ state: ActionStateContext, text: String) async throws {
        try await apply(.update(Self.validated(text, key: "text")), state)
    }

    @Action(name: "finish")
    public func finish(_ state: ActionStateContext, summary: String) async throws {
        try await apply(.finish(Self.validated(summary, key: "summary")), state)
    }

    @Action(name: "cancel")
    public func cancel(_ state: ActionStateContext, reason: String) async throws {
        try await apply(.cancel(Self.validated(reason, key: "reason")), state)
    }

    private func apply(_ change: TaskMutation, _ state: ActionStateContext) async throws {
        let credential = try state.owner()
        _ = try await state.commit(Requests.States.list) { current, input in
            if let persist = input.directTask {
                return try await persist(change, input).applying(to: current)
            }
            if let writer = try input.invocationBindings()?.taskWriter {
                return try await writer.changeTask(change, input: input).applying(to: current)
            }
            let agent = input.executionOwner?.endpoint ?? credential.typeName
            switch change {
            case .update(let text):
                let requirements = current.first?.requirements ?? []
                guard requirements.count < 128 else { throw NodeError.capacity }
                return [
                    .init(id: current.first?.id ?? UUID().uuidString, agent: agent, requirements: requirements + [text])
                ]
            case .finish, .cancel:
                guard !current.isEmpty else { throw NodeError.missingValue }
                return []
            }
        }
    }

    private static func validated(_ value: String, key: String) throws -> String {
        try ActionArguments([key: value]).requiredString(key, maximumUTF8Bytes: 4096)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
