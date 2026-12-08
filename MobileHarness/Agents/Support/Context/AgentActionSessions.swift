import Actions
import AgentCore
import Foundation
import Synchronization

/// Agent-owned Actions context: per-session, per-role prompt selections and GlobalState, frozen publications and
/// usage counting. Actions supplies the installed directory, projection, sampling, rendering and verification.
public final class AgentActionSessions: Sendable {
    typealias Configuration = AgentPromptSelection.Configuration

    public enum SessionError: Error, Equatable, Sendable {
        case closed, capacityExceeded, duplicate, missing
    }

    public enum GlobalStateError: Error, Equatable, Sendable {
        case capacityExceeded
    }

    /// One frozen context publication. Calls parsed from the request it produced are counted against it.
    public struct Publication: Sendable {
        public let session: String
        public let role: String
        public let selection: ActionCapabilitySelection
        public let view: ActionCapabilityView
        let globalState: [String: String]
        let language: String
        fileprivate let generation: UUID
        fileprivate let measurement: UUID?
    }

    static let maximumSessions = 64
    static let maximumRolesPerSession = 16
    static let maximumGlobalStateKeys = 32
    static let maximumGlobalStateBytes = 4096

    private struct RoleContext: Sendable {
        let configuration: Configuration
        var selection: AgentPromptSelection
        var globalState: [String: String]
        var measurement: UUID?
    }

    private struct Registry: Sendable {
        var directory: ActionCapabilityDirectory?
        var contexts: [String: [String: RoleContext]] = [:]
        var sessions: [String: UUID] = [:]
        var closed = false
    }

    private let registry = Mutex(Registry())
    public init() {}

    // MARK: Lifecycle

    @MainActor public func bind(_ container: ActionsContainer) throws {
        try bind(container.capabilityDirectory())
    }

    public func bind(_ directory: ActionCapabilityDirectory) throws {
        try registry.withLock { value in
            guard !value.closed else { throw SessionError.closed }
            guard value.directory == nil else { throw SessionError.duplicate }
            value.directory = directory
        }
    }

    public func open(session: String) throws {
        try registry.withLock { value in
            guard !value.closed else { throw SessionError.closed }
            guard value.sessions[session] != nil || value.sessions.count < Self.maximumSessions else {
                throw SessionError.capacityExceeded
            }
            if value.sessions[session] == nil { value.sessions[session] = UUID() }
        }
    }

    public func close(session: String) {
        registry.withLock { value in
            value.contexts[session] = nil
            value.sessions[session] = nil
        }
    }

    public func close() {
        registry.withLock { value in
            value.closed = true
            value.directory = nil
            value.contexts.removeAll()
            value.sessions.removeAll()
        }
    }

    // MARK: Selection

    /// The role's current view without publishing. Returns nil before Actions is bound.
    func view(session: String, role: String, configuration: Configuration) throws -> ActionCapabilityView? {
        try update(session: session, role: role, configuration: configuration) { context, _ in
            try context.selection.view(globalState: context.globalState)
        }
    }

    /// Apply a root session command to the role's selection and GlobalState. `validate` sees the resulting view;
    /// a failure leaves the context unchanged.
    func perform(
        _ command: ActionIdentifier, arguments: [String: String], session: String, role: String,
        configuration: Configuration, validate: (ActionCapabilityView) throws -> Void = { _ in }
    ) throws -> ActionCompletion {
        let result = try update(session: session, role: role, configuration: configuration) { context, _ in
            let port = SessionPort(context)
            let completion = try SystemActionApp.perform(command, arguments: arguments, session: port)
            let next = port.context
            try validate(next.selection.view(globalState: next.globalState))
            context = next
            context.measurement = nil
            return completion
        }
        guard let result else { throw SessionError.missing }
        return result
    }

    /// Advance the usage window, release idle selections and freeze one selection for the next request.
    func preparePublication(session: String, role: String, configuration: Configuration) throws -> Publication? {
        try update(session: session, role: role, configuration: configuration) { context, generation in
            context.selection.publish()
            context.measurement = configuration.pressureTieBreak == .promptBytes ? UUID() : nil
            return Publication(
                session: session, role: role, selection: context.selection.selection,
                view: try context.selection.view(globalState: context.globalState),
                globalState: context.globalState, language: context.selection.language, generation: generation,
                measurement: context.measurement)
        }
    }

    /// Sample and render a publication once. Sampled sizes feed the promptBytes tie-break of the same publication.
    @MainActor public func snapshot(of publication: Publication) async throws -> ActionCapabilitySnapshot {
        let directory = try registry.withLock { value in
            guard !value.closed, value.sessions[publication.session] == publication.generation else {
                throw SessionError.closed
            }
            guard let directory = value.directory else { throw SessionError.missing }
            return directory
        }
        let snapshot = try await directory.snapshot(
            publication.selection, language: publication.language, globalState: publication.globalState)
        try registry.withLock { value in
            guard !value.closed, value.sessions[publication.session] == publication.generation else {
                throw SessionError.closed
            }
            if let measurement = publication.measurement,
                value.contexts[publication.session]?[publication.role]?.measurement == measurement
            {
                value.contexts[publication.session]?[publication.role]?.selection.sampledStateBytes =
                    snapshot.prompt.sampledStateBytes
            }
        }
        return snapshot
    }

    /// Publish and render the role's existing context with its current configuration.
    @MainActor public func snapshot(session: String, role: String) async throws -> ActionCapabilitySnapshot {
        let configuration = try registry.withLock { value in
            guard !value.closed, value.sessions[session] != nil else { throw SessionError.closed }
            guard let context = value.contexts[session]?[role] else { throw SessionError.missing }
            return context.configuration
        }
        guard let publication = try preparePublication(session: session, role: role, configuration: configuration)
        else { throw SessionError.missing }
        return try await snapshot(of: publication)
    }

    /// Count one model-generated call that the publication's manifest verifies. A closing phase, an unverified call
    /// or a publication from an earlier session generation counts nothing. Returns whether a selection was credited.
    @discardableResult
    public func recordUse(of call: ActionCall, manifest: ActionCallManifest, publication: Publication) -> Bool {
        let path = call.actionPath
        let request = FunctionRequest(
            actionPath: ActionIdentifier(domain: path.domain, module: path.module, function: path.function),
            parameters: call.parameters)
        guard call.scope != .end, (try? manifest.verify(request, scope: call.scope)) != nil else { return false }
        return registry.withLock { value in
            guard !value.closed, value.sessions[publication.session] == publication.generation,
                var context = value.contexts[publication.session]?[publication.role],
                let credit = context.selection.credit(for: request.actionPath)
            else { return false }
            context.selection.record(credit)
            value.contexts[publication.session]?[publication.role] = context
            return true
        }
    }

    // MARK: States

    /// Read an installed State even when no role has expanded its node.
    @MainActor public func readState(path: String) async throws -> MultimodalContextSnapshot {
        let directory = try registry.withLock { value in
            guard !value.closed else { throw SessionError.closed }
            guard let directory = value.directory else { throw SessionError.missing }
            return directory
        }
        return try await directory.readState(path: path)
    }

    public func visibleStatePaths(session: String, role: String) throws -> [String] {
        try readers(session: session, role: role).1.keys.sorted()
    }

    public func isMediaState(_ path: String) -> Bool {
        registry.withLock { $0.directory?.isMediaState(path) ?? false }
    }

    /// JSON facts of States visible to any role in the session.
    public func stateFacts(session: String, paths: [String]) async throws -> String {
        String(decoding: try await readStates(session: session, paths: paths).facts, as: UTF8.self)
    }

    /// Read States visible to any role in the session once each, with their media.
    @MainActor public func readStates(session: String, paths: [String]) async throws -> MultimodalContextSnapshot {
        guard paths.count <= 256, Set(paths).count == paths.count else { throw SessionError.capacityExceeded }
        let (generation, available) = try readers(session: session)
        var facts: [String: Any] = [:]
        var images: [ContextImage] = []
        var audio: [ContextAudio] = []
        for path in paths.sorted() {
            try Task.checkCancellation()
            guard let state = available[path] else { throw SessionError.missing }
            let sample = try await state.read()
            facts[path] = try JSONSerialization.jsonObject(with: sample.facts, options: [.fragmentsAllowed])
            images.append(contentsOf: sample.images)
            audio.append(contentsOf: sample.audio)
        }
        try registry.withLock { value in
            guard !value.closed, value.sessions[session] == generation else { throw SessionError.closed }
        }
        return .init(
            facts: try JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]), images: images,
            audio: audio)
    }

    // MARK: Private

    private func readers(session: String, role: String? = nil) throws -> (UUID, [String: BoundAppState]) {
        try registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session] else { throw SessionError.closed }
            var readers: [String: BoundAppState] = [:]
            for (owner, context) in value.contexts[session] ?? [:] where role == nil || owner == role {
                let prompt = try ActionTreePrompt(view: context.selection.view(globalState: context.globalState))
                for state in prompt.states { readers[state.declaration.path.description] = state }
            }
            return (generation, readers)
        }
    }

    /// Run a mutation on the role's context, creating or reconfiguring it first. Commits only on success.
    private func update<Result>(
        session: String, role: String, configuration: Configuration,
        _ body: (inout RoleContext, UUID) throws -> Result
    ) throws -> Result? {
        try registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session] else { throw SessionError.closed }
            guard let directory = value.directory else { return nil }
            let previous = value.contexts[session]?[role]
            guard previous != nil || (value.contexts[session]?.count ?? 0) < Self.maximumRolesPerSession else {
                throw SessionError.capacityExceeded
            }
            let language = AgentPrompts.language
            var context: RoleContext
            if let previous, previous.configuration == configuration {
                context = previous
            } else {
                context = RoleContext(
                    configuration: configuration,
                    selection: try AgentPromptSelection(
                        directory: directory, configuration: configuration, restoring: previous?.selection,
                        language: language),
                    globalState: previous?.globalState ?? [:], measurement: nil)
            }
            if context.selection.language != language {
                context.selection.language = language
                context.measurement = nil
            }
            let result = try body(&context, generation)
            value.contexts[session, default: [:]][role] = context
            return result
        }
    }

    /// The System node's view of one role context. Mutations apply to a private copy until the command succeeds.
    private final class SessionPort: SystemSession, Sendable {
        private let state: Mutex<RoleContext>
        init(_ context: RoleContext) { state = Mutex(context) }
        var context: RoleContext { state.withLock { $0 } }
        var globalValues: [String: String] { state.withLock { $0.globalState } }

        func load(_ path: String) throws { try state.withLock { try $0.selection.load(path) } }
        func unload(_ path: String, recursive: Bool) throws {
            try state.withLock { try $0.selection.unload(path, recursive: recursive) }
        }
        func set(_ value: String, for key: String) throws { try state.withLock { try Self.store(value, key, &$0) } }
        func unset(_ key: String) throws { try state.withLock { try Self.store(nil, key, &$0) } }

        private static func store(_ value: String?, _ key: String, _ context: inout RoleContext) throws {
            var next = context.globalState
            next[key] = value
            guard next.count <= AgentActionSessions.maximumGlobalStateKeys,
                try JSONEncoder().encode(next).count <= AgentActionSessions.maximumGlobalStateBytes
            else { throw GlobalStateError.capacityExceeded }
            context.globalState = next
        }
    }
}
