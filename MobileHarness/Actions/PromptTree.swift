import Foundation
import FunctionContracts
import Synchronization

extension Node where N == Nodes.System {
    public func makePromptTree(startup: [any NodeNamespace.Type]) throws -> PromptTree {
        try makePromptTree(configuration: .init(startup: startup.map { $0.path }))
    }

    public func makePromptTree(configuration: PromptTree.Configuration = .init(startup: [])) throws -> PromptTree {
        try PromptTree(tree: installation(), configuration: configuration)
    }
}

/// Only the sparse selection, variables and usage window belong to one caller.
public final class PromptTree: Sendable {
    public typealias Configuration = PromptSelection.Configuration
    public enum SessionError: Error, Equatable, Sendable { case closed, capacityExceeded, missing }
    public enum GlobalStateError: Error, Equatable, Sendable { case capacityExceeded }

    public struct Publication: Sendable {
        public let session: String
        public let role: String
        public let selection: ActionCapabilitySelection
        public let view: ActionCapabilityView
        package let globalState: [String: String]
        package let language: String
        package let id: UUID
        fileprivate let generation: UUID
        fileprivate let measurement: UUID?
        fileprivate let credits: [ActionIdentifier: PromptSelection.Credit]
    }

    public let configuration: Configuration
    private let tree: CapabilityTree
    private let session: String
    private let role: String
    private struct State: Sendable {
        var selection: PromptSelection
        var globalState: [String: String]
        var publicationID = UUID()
        var measurement: UUID?
        var generation = UUID()
        var revision: UInt64 = 0
        var closed = false
    }
    private let state: Mutex<State>
    public var revision: UInt64 { state.withLock { $0.revision } }

    package init(
        tree: CapabilityTree, configuration: Configuration, session: String = "", role: String = "",
        language: String = "en", restoring previous: PromptTree? = nil
    ) throws {
        self.tree = tree
        self.configuration = configuration
        self.session = session
        self.role = role
        let prior = previous?.state.withLock { $0 }
        let selection = try PromptSelection(
            directory: tree.directory, configuration: configuration,
            restoring: prior?.selection, language: language)
        state = Mutex(State(selection: selection, globalState: prior?.globalState ?? [:]))
    }

    private func access<T>(_ body: (inout State) throws -> T) throws -> T {
        try tree.requireLive()
        return try state.withLock { state in
            guard !state.closed else { throw SessionError.closed }
            return try body(&state)
        }
    }

    package func binding(validateCandidate: (@Sendable (ActionCapabilityView) throws -> Void)? = nil) -> ChannelPrompt {
        ChannelPrompt(
            identity: ObjectIdentifier(self), directory: tree.directory,
            validate: { [self] owner in try validate(owner: owner) },
            apply: { [self] request in try apply(request, validate: validateCandidate) })
    }

    private func validate(owner: ExecutionOwner) throws {
        guard role.isEmpty || role == owner.endpoint,
            session.isEmpty || session == owner.sessionID
        else { throw ActionExecutionError.invalidInvocation }
        try access { _ in }
    }
    public var globalState: [String: String] { get throws { try access { $0.globalState } } }

    package func localize(_ language: String) throws {
        try access { state in
            if state.selection.language != language {
                state.selection.language = language
                state.measurement = nil
                state.revision &+= 1
            }
        }
    }

    package func node(at path: String = "") throws -> ActionCapabilityView {
        let current = try access { $0 }
        return try current.selection.view(globalState: current.globalState).node(at: path)
    }

    package func reference(at path: String) throws -> NodeRef {
        try access { try $0.selection.reference(at: path) }
    }

    public func isLoaded<N: NodeNamespace>(_ type: N.Type) -> Bool {
        guard (try? tree.requireLive()) != nil else { return false }
        return state.withLock { !$0.closed && $0.selection.isLoaded(N.path) }
    }

    public func docs() throws -> String { try node().docs(scope: .subtree) }
    public func instructions() throws -> [String] { try node().instructions(scope: .subtree) }
    public func load<N: NodeNamespace>(_ type: N.Type) throws { try load(path: N.path) }
    public func unload<N: NodeNamespace>(_ type: N.Type, recursive: Bool = false) throws {
        try unload(path: N.path, recursive: recursive)
    }
    public func load(path: String) throws { try apply(System.load(path: path).call) }
    public func unload(path: String, recursive: Bool = false) throws {
        try apply(System.unload(path: path, recursive: recursive).call)
    }
    public func set(_ value: String, for key: String) throws { try apply(System.set(key: key, value: value).call) }
    public func unset(_ key: String) throws { try apply(System.unset(key: key).call) }

    @discardableResult package func apply(
        _ request: FunctionRequest, validate: ((ActionCapabilityView) throws -> Void)? = nil
    ) throws -> ActionCompletion {
        try access { current in
            let port = Transaction(current)
            let completion = try SystemActionApp.apply(
                request.actionPath, arguments: request.parameters, prompt: port)
            let candidate = port.context
            if let validate { try validate(candidate.selection.view(globalState: candidate.globalState)) }
            current = candidate
            current.measurement = nil
            current.revision &+= 1
            return completion
        }
    }

    package func prepare(language: String? = nil) throws -> Publication {
        let current = try access { state in
            if let language, language != state.selection.language {
                state.selection.language = language
                state.revision &+= 1
            }
            if state.selection.publish() { state.revision &+= 1 }
            state.publicationID = UUID()
            state.measurement = configuration.pressureTieBreak == .promptBytes ? state.publicationID : nil
            return state
        }
        let view = try current.selection.view(globalState: current.globalState)
        var credits: [ActionIdentifier: PromptSelection.Credit] = [:]
        for declaration in view.declarations {
            credits[declaration.path] = current.selection.credit(for: declaration.path)
        }
        return Publication(
            session: session, role: role, selection: current.selection.selection, view: view,
            globalState: current.globalState, language: current.selection.language,
            id: current.publicationID, generation: current.generation,
            measurement: current.measurement, credits: credits)
    }

    @MainActor public func snapshot(language: String = "en", agent: (any AgentDependencies)? = nil) async throws
        -> ActionCapabilitySnapshot
    {
        try await snapshot(of: prepare(language: language), agent: agent)
    }

    @MainActor package func snapshot(of publication: Publication, agent: (any AgentDependencies)? = nil) async throws
        -> ActionCapabilitySnapshot
    {
        try access { guard $0.generation == publication.generation else { throw SessionError.closed } }
        if let agent, agent.prompt !== self { throw SessionError.closed }
        let readers = PrivateStateReaders(tasks: agent?.tasks, speaking: agent?.speaking)
        let result = try await tree.directory.snapshot(
            publication.selection, view: publication.view,
            language: publication.language, globalState: publication.globalState, reader: readers.sample)
        try access { state in
            guard state.generation == publication.generation else { throw SessionError.closed }
            if let token = publication.measurement, state.measurement == token {
                state.selection.sampledStateBytes = result.prompt.sampledStateBytes
            }
        }
        return result
    }

    /// Apply a model reference in command order. Superseded rounds cannot repopulate a newer projection.
    package func modelAccess(
        _ action: ActionIdentifier, publicationID: UUID, validate: (ActionCapabilityView) throws -> Void
    ) throws {
        try access { current in
            guard current.publicationID == publicationID else { return }
            var candidate = current.selection
            let changed = try candidate.access(action)
            if changed {
                try validate(candidate.view(globalState: current.globalState))
                current.measurement = nil
                current.revision &+= 1
            }
            current.selection = candidate
        }
    }

    package func record(_ id: ActionIdentifier, publication: Publication) -> Bool {
        state.withLock { current in
            guard !current.closed, current.publicationID == publication.id,
                let credit = publication.credits[id]
            else { return false }
            current.selection.record(credit)
            return true
        }
    }

    public func reset() throws {
        try access { state in
            let selection = try PromptSelection(
                directory: tree.directory, configuration: configuration,
                language: state.selection.language)
            state = State(selection: selection, globalState: [:], revision: state.revision &+ 1)
        }
    }

    public func close() { state.withLock { $0.closed = true } }
    /// The System node's view of one role context. Mutations apply to a private copy until the command succeeds.
    private final class Transaction: PromptContext, Sendable {
        private let state: Mutex<State>
        init(_ context: State) { state = Mutex(context) }
        var context: State { state.withLock { $0 } }

        func load(_ path: String) throws { try state.withLock { try $0.selection.load(path) } }
        func unload(_ path: String, recursive: Bool) throws {
            try state.withLock { try $0.selection.unload(path, recursive: recursive) }
        }
        func set(_ value: String, for key: String) throws { try state.withLock { try Self.store(value, key, &$0) } }
        func unset(_ key: String) throws { try state.withLock { try Self.store(nil, key, &$0) } }

        private static func store(_ value: String?, _ key: String, _ context: inout State) throws {
            var next = context.globalState
            next[key] = value
            guard next.count <= 32,
                try JSONEncoder().encode(next).count <= 4096
            else { throw GlobalStateError.capacityExceeded }
            context.globalState = next
        }
    }
}
