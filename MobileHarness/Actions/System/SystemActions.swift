import Foundation
import FunctionContracts

@Node(path: "", doc: "System")
public final class SystemActions: Sendable {
    private let session: (any SystemSession)?
    private let messenger: (any PeerMessageSending)?
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        session: (any SystemSession)? = nil, messenger: (any PeerMessageSending)? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.messenger = messenger
        self.session = session
        self.sleep = sleep
    }

    @State(name: "GlobalState", type: .map(.string))
    var globalState: [String: String] { session?.globalValues ?? [:] }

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

    @Action(name: "load", parameters: [.init("path", type: .string)])
    public func load(_ arguments: [String: String]) throws {
        let path = try ActionArguments(arguments).requiredString("path", maximumUTF8Bytes: 256, allowBlank: true)
        try requireSession().load(path)
    }

    @Action(
        name: "unload", parameters: [.init("path", type: .string), .init("recursive", type: .boolean, required: false)])
    public func unload(_ arguments: [String: String]) throws {
        let args = ActionArguments(arguments)
        let path = try args.requiredString("path", maximumUTF8Bytes: 256)
        let recursive = try args.optionalArgument("recursive", as: Bool.self) ?? false
        try requireSession().unload(path, recursive: recursive)
    }

    @Action(name: "set", parameters: [.init("key"), .init("value")])
    public func set(_ arguments: [String: String]) throws {
        guard let key = arguments["key"], let value = arguments["value"] else {
            throw CapabilityTreeError.invalidArguments
        }
        try requireSession().set(value, for: key)
    }

    @Action(name: "unset", parameters: [.init("key")])
    public func unset(_ arguments: [String: String]) throws {
        guard let key = arguments["key"] else { throw CapabilityTreeError.invalidArguments }
        try requireSession().unset(key)
    }

    @Action(name: "send", parameters: [.init("agent_id"), .init("text")])
    public func send(_ input: any FunctionInput) async throws {
        guard let messenger else { throw ActionExecutionError.invalidInvocation }
        let args = ActionArguments(input.call.parameters)
        let target = try args.requiredString("agent_id", maximumUTF8Bytes: 128)
        let text = try args.requiredString("text", maximumUTF8Bytes: 65_536)
        try await messenger.send(to: target, text: text, input: input)
    }

    private func requireSession() throws -> any SystemSession {
        guard let session else { throw ActionExecutionError.invalidInvocation }
        return session
    }
}

/// The caller supplies its own session. A Node never resolves a global current mount.
public protocol SystemSession: Sendable {
    var globalValues: [String: String] { get }
    func load(_ path: String) throws
    func unload(_ path: String, recursive: Bool) throws
    func set(_ value: String, for key: String) throws
    func unset(_ key: String) throws
}
