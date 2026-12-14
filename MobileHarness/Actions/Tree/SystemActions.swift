import Foundation
import FunctionContracts

@Node(path: "", doc: "System")
public final class SystemActions: Sendable {
    private let values: [String: String]
    private let messenger: (any PeerMessageSending)?
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        globalValues: [String: String] = [:], messenger: (any PeerMessageSending)? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.messenger = messenger
        values = globalValues
        self.sleep = sleep
    }

    @State(name: "GlobalState", type: .map(.string))
    public var globalState: [String: String] { values }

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

    @Action(name: "load")
    public func load(_ prompt: any PromptContext, path: String) throws {
        guard path.utf8.count <= 256 else { throw ActionArguments.ValidationError.invalidValue("path") }
        try prompt.load(path)
    }

    @Action(name: "unload")
    public func unload(_ prompt: any PromptContext, path: String, recursive: Bool?) throws {
        guard path.utf8.count <= 256, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ActionArguments.ValidationError.invalidValue("path")
        }
        try prompt.unload(path, recursive: recursive ?? false)
    }

    @Action(name: "set")
    public func set(_ prompt: any PromptContext, key: String, value: String) throws {
        try Self.validateKey(key)
        guard value.utf8.count <= Self.maximumValueBytes else {
            throw ActionArguments.ValidationError.invalidValue("value")
        }
        try prompt.set(value, for: key)
    }

    @Action(name: "unset")
    public func unset(_ prompt: any PromptContext, key: String) throws {
        try Self.validateKey(key)
        try prompt.unset(key)
    }

    static let maximumKeyBytes = 64
    static let maximumValueBytes = 1024

    private static func validateKey(_ key: String) throws {
        guard !key.isEmpty, key.utf8.count <= maximumKeyBytes else {
            throw ActionArguments.ValidationError.invalidValue("key")
        }
    }

    @Action(name: "send", parameters: [.init("agent_id"), .init("text")])
    public func send(_ input: any FunctionInput) async throws {
        guard let messenger else { throw ActionExecutionError.invalidInvocation }
        let args = ActionArguments(input.call.parameters)
        let target = try args.requiredString("agent_id", maximumUTF8Bytes: 128)
        let text = try args.requiredString("text", maximumUTF8Bytes: 65_536)
        try await messenger.send(to: target, text: text, input: input)
    }

}

/// A staged prompt mutation supplied by the owning channel, never by model arguments.
public protocol PromptContext: Sendable {
    func load(_ path: String) throws
    func unload(_ path: String, recursive: Bool) throws
    func set(_ value: String, for key: String) throws
    func unset(_ key: String) throws
}
