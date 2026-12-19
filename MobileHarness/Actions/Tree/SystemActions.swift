import Foundation
import FunctionContracts

@Node(path: "", doc: "System")
public final class SystemActions: Sendable {
    public enum GlobalStateError: Error, Equatable, Sendable { case capacityExceeded }

    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.sleep = sleep
    }

    @State(name: "GlobalState", scope: .shared, type: .map(.string))
    public let globalState: StateField<[String: String]> = .init { [:] }

    @State(
        name: "prompt", scope: .owner, hidden: true,
        type: .object([
            .init(name: "configured", doc: "", type: .boolean),
            .init(name: "startup", doc: "", type: .array(.string)),
            .init(name: "loaded", doc: "", type: .array(.string)),
            .init(name: "capacity", doc: "", type: .integer),
            .init(name: "revision", doc: "", type: .integer),
        ]))
    public let prompt: StateField<PromptSummary> = .promptSelection

    @Action(
        name: "wait", parameters: [.init("time", type: .number, required: false)],
        start: Self.startWait, end: Self.endWait,
        timeout: .seconds(65))
    public func wait(_ input: any FunctionInput) async throws {
        guard let duration = try waitDuration(input.call.parameters) else { return }
        try await sleep(duration)
    }

    private func startWait(_ input: any FunctionInput) async throws {
        try await wait(input)
    }

    private func endWait(_ input: any FunctionInput) async throws {
        // The scheduler joins this frame's descendants before dispatching end.
    }

    private func waitDuration(_ parameters: [String: String]) throws -> Duration? {
        guard parameters["time"] != nil else { return nil }
        let arguments = ActionArguments(parameters)
        let text = try arguments.requiredString("time", maximumUTF8Bytes: 16)
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
            let seconds = Double(text), (0.001...60).contains(seconds)
        else { throw ActionArguments.ValidationError.invalidValue("time") }
        return .milliseconds(Int((seconds * 1000).rounded()))
    }

    @Action(name: "load", route: .context)
    public func load(_ state: ActionStateContext, path: String) throws {
        try updatePrompt(.load(path), state)
    }

    @Action(name: "unload", route: .context)
    public func unload(_ state: ActionStateContext, path: String, recursive: Bool?) throws {
        try updatePrompt(.unload(path, recursive: recursive ?? false), state)
    }

    private func updatePrompt(_ change: PromptChange, _ context: ActionStateContext) throws {
        let input = try context.input()
        guard input.call.actionPath.nodePath.isEmpty, let directory = input.stateDirectory else {
            throw NodeError.unavailable
        }
        let access = try PromptStateCell.Access(
            directory: directory, key: Requests.States.prompt, credential: context.owner())
        let session = try input.invocationBindings()?.session
        try access.withState { stored in
            var current: PromptStateCell.State
            if let stored {
                current = stored
            } else {
                let selection = try PromptSelection(directory: directory, configuration: .init(startup: []))
                current = .init(selection: selection, revision: 0)
            }
            try change.apply(to: &current)
            if let session {
                try session.validateSelection(current.configurationID, current.selection.view())
            }
            _ = try context.input()
            stored = current
        }
    }

    @Action(name: "set")
    public func set(_ state: ActionStateContext, key: String, value: String) async throws -> [String: String] {
        try await store(state, value, for: key)
        return ["operation": "set", "key": key]
    }

    @Action(name: "unset")
    public func unset(_ state: ActionStateContext, key: String) async throws -> [String: String] {
        try await store(state, nil, for: key)
        return ["operation": "unset", "key": key]
    }

    @MainActor private func store(_ state: ActionStateContext, _ value: String?, for key: String) throws {
        try Task.checkCancellation()
        try Self.validateKey(key)
        if let value, value.utf8.count > Self.maximumValueBytes {
            throw ActionArguments.ValidationError.invalidValue("value")
        }
        try state.update(Requests.States.GlobalState) { next in
            next[key] = value
            guard next.count <= 32, try JSONEncoder().encode(next).count <= 4096 else {
                throw GlobalStateError.capacityExceeded
            }
        }
    }

    static let maximumKeyBytes = 64
    static let maximumValueBytes = 1024

    private static func validateKey(_ key: String) throws {
        guard !key.isEmpty, key.utf8.count <= maximumKeyBytes else {
            throw ActionArguments.ValidationError.invalidValue("key")
        }
    }

    // The generated Swift label is also the existing XML attribute.
    // swift-format-ignore: AlwaysUseLowerCamelCase
    @Action(name: "send")
    public func send(
        @Inject(.gateway.sender) _ gateway: any GatewayAccess,
        agent_id target: String, text: String
    ) async throws {
        let args = ActionArguments(["agent_id": target, "text": text])
        try await gateway.send(
            to: args.requiredString("agent_id", maximumUTF8Bytes: 128),
            text: args.requiredString("text", maximumUTF8Bytes: 65_536))
    }
}

/// The same transactional edit serves the System handler and isolated native projections.
enum PromptChange {
    case load(String)
    case unload(String, recursive: Bool)

    func apply(to state: inout PromptStateCell.State) throws {
        let previous = state.selection.selection
        switch self {
        case .load(let path):
            guard path.utf8.count <= 256 else { throw ActionArguments.ValidationError.invalidValue("path") }
            try state.selection.load(path)
        case .unload(let path, let recursive):
            guard path.utf8.count <= 256, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ActionArguments.ValidationError.invalidValue("path")
            }
            try state.selection.unload(path, recursive: recursive)
        }
        if previous.paths != state.selection.selection.paths {
            state.measurement = nil
            state.revision &+= 1
        }
    }
}
