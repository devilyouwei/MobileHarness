import Foundation
import FunctionContracts
import Synchronization

extension Node where N == System {
    public func makePromptTree(startup: [any NodeNamespace.Type], credential: OwnerCredential? = nil) throws
        -> PromptTree
    {
        try makePromptTree(configuration: .init(startup: startup.map { $0.path }), credential: credential)
    }

    public func makePromptTree(configuration: PromptTree.Configuration? = nil, credential: OwnerCredential? = nil)
        throws -> PromptTree
    {
        try PromptTree(tree: installation(), configuration: configuration, credential: credential)
    }
}

/// A revocable handle over an owner's selection. Anonymous handles have independent selections.
public final class PromptTree: Sendable {
    public typealias Configuration = PromptSelection.Configuration
    public enum SessionError: Error, Equatable, Sendable { case closed, capacityExceeded, missing }

    public struct Publication: Sendable {
        public let session: String
        public let role: String
        public let selection: ActionCapabilitySelection
        public let view: ActionCapabilityView
        package let language: String
        package let id: UUID
        fileprivate let handleID: UUID
        fileprivate let generation: UUID
        fileprivate let measurement: UUID?
        fileprivate let credits: [ActionIdentifier: PromptSelection.Credit]
    }

    public let configuration: Configuration
    private let tree: CapabilityTree
    private let session: String
    private let role: String
    private typealias State = PromptTreeStore.State
    package var credential: OwnerCredential? { store.credential }
    private let store: PromptTreeStore.Access
    private let configurationID: UUID
    private let handleID = UUID()
    private let closed = Mutex(false)
    public var revision: UInt64 { (try? access { $0.revision }) ?? 0 }

    package init(
        tree: CapabilityTree, configuration: Configuration?, session: String = "", role: String = "",
        language: String = "en", credential: OwnerCredential? = nil, restoring previous: PromptTree? = nil
    ) throws {
        self.tree = tree
        self.session = session
        self.role = role
        store = try PromptTreeStore.Access(directory: tree.directory, credential: credential)
        try tree.requireLive()
        let prior =
            credential == nil && previous?.credential == nil
            ? try previous?.store.withState { $0?.selection } : nil
        (self.configuration, configurationID) = try store.withState { state in
            let configuration = configuration ?? state?.selection.configuration ?? .init(startup: [])
            if let current = state, current.selection.configuration == configuration {
                return (configuration, current.configurationID)
            }
            let selection = try PromptSelection(
                directory: tree.directory, configuration: configuration,
                restoring: state?.selection ?? prior, language: language)
            let next = State(selection: selection, revision: state.map { $0.revision &+ 1 } ?? 0)
            state = next
            return (configuration, next.configurationID)
        }
    }

    package var isCurrent: Bool {
        (try? access { _ in true }) ?? false
    }

    private func access<T>(_ body: (inout State) throws -> T) throws -> T {
        try tree.requireLive()
        return try store.withState { stored in
            guard !closed.withLock({ $0 }), var current = stored, current.configurationID == configurationID
            else { throw SessionError.closed }
            let result = try body(&current)
            guard !closed.withLock({ $0 }) else { throw SessionError.closed }
            stored = current
            return result
        }
    }

    package func binding(validateCandidate: (@Sendable (ActionCapabilityView) throws -> Void)? = nil) -> ChannelPrompt {
        ChannelPrompt(
            identity: ObjectIdentifier(self), directory: tree.directory, credential: credential,
            validate: { [self] owner in try validate(owner: owner) },
            apply: { [self] request in try apply(request, validate: validateCandidate) })
    }

    private func validate(owner: ExecutionOwner) throws {
        guard role.isEmpty || role == owner.endpoint,
            session.isEmpty || session == owner.sessionID
        else { throw ActionExecutionError.invalidInvocation }
        try access { _ in }
    }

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
        return try current.selection.view().node(at: path)
    }

    package func reference(at path: String) throws -> NodeRef {
        try access { try $0.selection.reference(at: path) }
    }

    public func isLoaded<N: NodeNamespace>(_ type: N.Type) -> Bool {
        (try? access { $0.selection.isLoaded(N.path) }) ?? false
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

    @discardableResult package func apply(
        _ request: FunctionRequest, validate: ((ActionCapabilityView) throws -> Void)? = nil
    ) throws -> ActionCompletion {
        try access { current in
            let port = Transaction(current)
            let completion = try SystemActionApp.apply(
                request.actionPath, arguments: request.parameters, prompt: port)
            let candidate = port.context
            if let validate { try validate(candidate.selection.view()) }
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
            state.publishingHandle = handleID
            state.measurement = configuration.pressureTieBreak == .promptBytes ? state.publicationID : nil
            return state
        }
        let view = try current.selection.view()
        var credits: [ActionIdentifier: PromptSelection.Credit] = [:]
        for declaration in view.declarations {
            credits[declaration.path] = current.selection.credit(for: declaration.path)
        }
        return Publication(
            session: session, role: role, selection: current.selection.selection, view: view,
            language: current.selection.language,
            id: current.publicationID, handleID: handleID, generation: current.generation,
            measurement: current.measurement, credits: credits)
    }

    @MainActor public func snapshot(language: String = "en") async throws
        -> ActionCapabilitySnapshot
    {
        try await snapshot(of: prepare(language: language))
    }

    @MainActor package func snapshot(of publication: Publication) async throws
        -> ActionCapabilitySnapshot
    {
        guard publication.handleID == handleID else { throw SessionError.closed }
        try access { guard $0.generation == publication.generation else { throw SessionError.closed } }
        let directory = tree.directory
        let result = try await directory.snapshot(
            publication.selection, view: publication.view, language: publication.language,
            credential: credential)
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
            guard current.publishingHandle == handleID, current.publicationID == publicationID else { return }
            var candidate = current.selection
            let changed = try candidate.access(action)
            if changed {
                try validate(candidate.view())
                current.measurement = nil
                current.revision &+= 1
            }
            current.selection = candidate
        }
    }

    package func record(_ id: ActionIdentifier, publication: Publication) -> Bool {
        guard publication.handleID == handleID else { return false }
        return
            (try? access { current in
                guard current.publicationID == publication.id, let credit = publication.credits[id] else {
                    return false
                }
                current.selection.record(credit)
                return true
            }) ?? false
    }

    public func reset() throws {
        try access { state in
            let selection = try PromptSelection(
                directory: tree.directory, configuration: configuration,
                language: state.selection.language)
            state.selection = selection
            state.generation = UUID()
            state.publishingHandle = nil
            state.publicationID = UUID()
            state.measurement = nil
            state.revision &+= 1
        }
    }

    public func close() { closed.withLock { $0 = true } }
    /// The System node's view of one role context. Mutations apply to a private copy until the command succeeds.
    private final class Transaction: PromptContext, Sendable {
        private let state: Mutex<State>
        init(_ context: State) { state = Mutex(context) }
        var context: State { state.withLock { $0 } }

        func load(_ path: String) throws { try state.withLock { try $0.selection.load(path) } }
        func unload(_ path: String, recursive: Bool) throws {
            try state.withLock { try $0.selection.unload(path, recursive: recursive) }
        }
    }
}
