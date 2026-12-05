import Actions
import AgentCore
import Foundation
import FunctionContracts
import Synchronization

/// A consumer-owned mount of Actions' public tree. It cannot register independent State producers.
public final class AgentActionsContext: Sendable {
    private struct SessionMount: Sendable {
        let access: AgentConfigurations.AppAccess
        let mount: ActionCapabilityMount
    }
    private struct Registry: Sendable {
        var tree: ActionCapabilityNode?
        var standaloneTree = false
        weak var actions: ActionsContainer?
        var mounts: [String: [String: SessionMount]] = [:]
        var sessions: [String: UUID] = [:]
        var closed = false
    }
    private let registry = Mutex(Registry())
    public init() {}
    public func open(session: String) throws {
        try registry.withLock { value in
            guard !value.closed else { throw ContainerContextError.closed }
            guard value.sessions[session] != nil || value.sessions.count < 64 else {
                throw ContainerContextError.capacityExceeded
            }
            if value.sessions[session] == nil { value.sessions[session] = UUID() }
        }
    }
    @MainActor public func bind(_ actions: ActionsContainer) throws {
        try registerAppStates(in: actions.capabilityTree(), actions: actions)
    }

    public func registerAppStates(in tree: ActionCapabilityNode) throws {
        try registerAppStates(in: tree, actions: nil)
    }

    private func registerAppStates(in tree: ActionCapabilityNode, actions: ActionsContainer?) throws {
        try registry.withLock { value in
            guard !value.closed else { throw ContainerContextError.closed }
            guard value.tree == nil else { throw ContainerContextError.duplicate }
            value.tree = tree
            value.standaloneTree = actions == nil
            value.actions = actions
        }
    }
    func mountedApps(
        session: String, role: String, access: AgentConfigurations.AppAccess,
        operation: ActionIdentifier? = nil, arguments: [String: String] = [:],
        validate: (ActionCapabilityMount.View) throws -> Void = { _ in }
    ) throws -> ActionCapabilityMount.View? {
        try registry.withLock { value in
            guard !value.closed, value.sessions[session] != nil else { throw ContainerContextError.closed }
            guard let tree = value.tree else {
                if operation != nil { throw ContainerContextError.missing }
                return nil
            }
            let previous = value.mounts[session]?[role]
            guard previous != nil || (value.mounts[session]?.count ?? 0) < 16 else {
                throw ContainerContextError.capacityExceeded
            }
            var mount: ActionCapabilityMount
            if let previous, previous.access == access {
                mount = previous.mount
            } else {
                mount = try ActionCapabilityMount(root: tree, startup: access.startup, restoring: previous?.mount)
            }
            if let operation { try mount.perform(operation, arguments: arguments) }
            let view = mount.view(language: AgentPrompts.language)
            try validate(view)
            value.mounts[session, default: [:]][role] = .init(access: access, mount: mount)
            return view
        }
    }
    @MainActor public func context(session: String, role: String) async throws -> ActionsContext {
        try await sampledContext(session: session, role: role).context
    }

    @MainActor func sampledContext(session: String, role: String) async throws -> (
        paths: [String], context: ActionsContext
    ) {
        let (generation, mount) = try registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session] else { throw ContainerContextError.closed }
            guard let mount = value.mounts[session]?[role]?.mount else { throw ContainerContextError.missing }
            return (generation, mount)
        }
        let result = try await mount.context(language: AgentPrompts.language)
        try registry.withLock { value in
            guard !value.closed, value.sessions[session] == generation else { throw ContainerContextError.closed }
        }
        return (try Self.visibleStatePaths(in: mount), result)
    }
    private static func visibleStatePaths(in mount: ActionCapabilityMount) throws -> [String] {
        try ActionCapabilityPrompt(view: mount.view()).states.map { $0.declaration.path.description }.sorted()
    }

    /// Read an installed State even when the caller has not expanded its prompt node.
    @MainActor public func getState(path: String) async throws -> MultimodalContextSnapshot {
        let (actions, standaloneTree) = try registry.withLock { value in
            guard !value.closed else { throw ContainerContextError.closed }
            return (value.actions, value.standaloneTree ? value.tree : nil)
        }
        let result: MultimodalContextSnapshot
        if let actions {
            result = try await actions.getState(path: path)
        } else if let standaloneTree {
            result = try await ActionCapabilityMount(root: standaloneTree).getState(path: path)
        } else {
            throw ContainerContextError.missing
        }
        try registry.withLock { value in
            guard !value.closed else { throw ContainerContextError.closed }
        }
        return result
    }

    public func visibleStatePaths(session: String, role: String) throws -> [String] {
        try readers(session: session, role: role).1.keys.sorted()
    }
    private func readers(session: String, role: String? = nil) throws -> (UUID, [String: BoundAppState]) {
        try registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session] else { throw ContainerContextError.closed }
            var readers: [String: BoundAppState] = [:]
            for (owner, entry) in value.mounts[session] ?? [:] where role == nil || owner == role {
                let prompt = try ActionCapabilityPrompt(view: entry.mount.view(language: AgentPrompts.language))
                for state in prompt.states { readers[state.declaration.path.description] = state }
            }
            return (generation, readers)
        }
    }
    public func isMedia(_ name: String) -> Bool {
        func containsMedia(_ schema: ActionStateSchema) -> Bool {
            switch schema {
            case .image, .audio: true
            case .array(let item), .optional(let item), .map(let item), .constrained(let item, _): containsMedia(item)
            case .object(let fields): fields.contains { containsMedia($0.type) }
            default: false
            }
        }
        return registry.withLock { value in
            var media = false
            value.tree?.visit { node in
                if let state = node.states.first(where: { $0.declaration.path.description == name }) {
                    media = containsMedia(state.declaration.schema)
                }
            }
            return media
        }
    }
    public func snapshot(session: String, names: [String]) async throws -> String {
        String(decoding: try await multimodalSnapshot(session: session, names: names).facts, as: UTF8.self)
    }
    @MainActor public func multimodalSnapshot(session: String, names: [String]) async throws
        -> MultimodalContextSnapshot
    {
        guard names.count <= 256, Set(names).count == names.count else { throw ContainerContextError.capacityExceeded }
        let (generation, available) = try readers(session: session)
        var facts: [String: Any] = [:]
        var images: [ContextImage] = []
        var audio: [ContextAudio] = []
        for name in names.sorted() {
            try Task.checkCancellation()
            guard let state = available[name] else { throw ContainerContextError.missing }
            let sample = try await state.read()
            facts[name] = try JSONSerialization.jsonObject(with: sample.facts, options: [.fragmentsAllowed])
            images.append(contentsOf: sample.images)
            audio.append(contentsOf: sample.audio)
        }
        try registry.withLock { value in
            guard !value.closed, value.sessions[session] == generation else { throw ContainerContextError.closed }
        }
        return .init(
            facts: try JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]), images: images,
            audio: audio)
    }
    public func close(session: String) {
        registry.withLock { value in
            value.mounts[session] = nil
            value.sessions[session] = nil
        }
    }
    public func close() {
        registry.withLock { value in
            value.closed = true
            value.tree = nil
            value.actions = nil
            value.mounts.removeAll()
            value.sessions.removeAll()
        }
    }
}
