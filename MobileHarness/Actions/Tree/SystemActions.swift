import Foundation
import FunctionContracts

@Node(path: "", doc: "System")
public final class SystemActions: Sendable {
    private let values: [String: String]
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        globalValues: [String: String] = [:],
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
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

    @Action(name: "load", route: .context)
    public func load(@Inject(.agent.prompt) _ prompt: any PromptContext, path: String) throws {
        guard path.utf8.count <= 256 else { throw ActionArguments.ValidationError.invalidValue("path") }
        try prompt.load(path)
    }

    @Action(name: "unload", route: .context)
    public func unload(@Inject(.agent.prompt) _ prompt: any PromptContext, path: String, recursive: Bool?) throws {
        guard path.utf8.count <= 256, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ActionArguments.ValidationError.invalidValue("path")
        }
        try prompt.unload(path, recursive: recursive ?? false)
    }

    @Action(name: "set", route: .context)
    public func set(@Inject(.agent.prompt) _ prompt: any PromptContext, key: String, value: String) throws {
        try Self.validateKey(key)
        guard value.utf8.count <= Self.maximumValueBytes else {
            throw ActionArguments.ValidationError.invalidValue("value")
        }
        try prompt.set(value, for: key)
    }

    @Action(name: "unset", route: .context)
    public func unset(@Inject(.agent.prompt) _ prompt: any PromptContext, key: String) throws {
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

/// A staged prompt mutation supplied by the owning channel, never by model arguments.
public protocol PromptContext: Sendable {
    func load(_ path: String) throws
    func unload(_ path: String, recursive: Bool) throws
    func set(_ value: String, for key: String) throws
    func unset(_ key: String) throws
}
