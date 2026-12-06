import Foundation
import Synchronization

public enum ActionCapabilitySessionError: Error, Equatable, Sendable {
    case closed, capacityExceeded, duplicate, missing
    case invalidConfiguration(String)
}

/// Actions-owned caller sessions, directory mutations, replacement and immutable context publication.
public final class ActionCapabilitySessions: Sendable {
    public struct Configuration: Decodable, Equatable, Sendable {
        public let startup: [String]
        public let maximumDynamicLoads: Int

        public let pressureTieBreak: ActionCapabilityMount.PressureTieBreak

        public init(
            startup: [String], maximumDynamicLoads: Int = ActionCapabilityMount.defaultMaximumDynamicLoads,
            pressureTieBreak: ActionCapabilityMount.PressureTieBreak = .recency
        ) {
            self.pressureTieBreak = pressureTieBreak
            self.startup = startup
            self.maximumDynamicLoads = maximumDynamicLoads
        }

        private struct ConfigurationKey: CodingKey {
            let stringValue: String
            let intValue: Int? = nil
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        private enum CodingKeys: String, CodingKey { case startup, maximumDynamicLoads, pressureTieBreak }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: ConfigurationKey.self)
            guard
                Set(fields.allKeys.map(\.stringValue)).isSubset(of: [
                    "startup", "maximumDynamicLoads", "pressureTieBreak",
                ])
            else {
                throw ActionCapabilitySessionError.invalidConfiguration("actions")
            }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            pressureTieBreak =
                values.contains(.pressureTieBreak)
                ? try values.decode(ActionCapabilityMount.PressureTieBreak.self, forKey: .pressureTieBreak) : .recency
            startup = try values.decode([String].self, forKey: .startup)
            maximumDynamicLoads =
                values.contains(.maximumDynamicLoads)
                ? try values.decode(Int.self, forKey: .maximumDynamicLoads)
                : ActionCapabilityMount.defaultMaximumDynamicLoads
            guard startup.count <= 128, Set(startup).count == startup.count,
                startup.allSatisfy({ ActionIdentifier(path: $0) != nil })
            else { throw ActionCapabilitySessionError.invalidConfiguration("actions.startup") }
            guard ActionCapabilityMount.supportedDynamicLoads.contains(maximumDynamicLoads) else {
                throw ActionCapabilitySessionError.invalidConfiguration("actions.maximumDynamicLoads")
            }
        }
    }

    private struct SessionMount: Sendable {
        let access: Configuration
        var mount: ActionCapabilityMount
        var measurement: UUID?

        mutating func preparePublication(language: String) {
            mount.weightLanguage = language
            mount.publishContext()
            measurement = access.pressureTieBreak == .promptBytes ? UUID() : nil
        }
    }

    public struct MountedSnapshot: Sendable {
        fileprivate let mount: ActionCapabilityMount
        fileprivate let language: String
        public let view: ActionCapabilityMount.View
        fileprivate let session: String
        fileprivate let role: String
        fileprivate let measurement: UUID?
        fileprivate let generation: UUID
    }

    private struct Registry: Sendable {
        var tree: ActionCapabilityNode?
        var mounts: [String: [String: SessionMount]] = [:]
        var sessions: [String: UUID] = [:]
        var closed = false
    }
    private let registry = Mutex(Registry())
    public init() {}
    public func open(session: String) throws {
        try registry.withLock { value in
            guard !value.closed else { throw ActionCapabilitySessionError.closed }
            guard value.sessions[session] != nil || value.sessions.count < 64 else {
                throw ActionCapabilitySessionError.capacityExceeded
            }
            if value.sessions[session] == nil { value.sessions[session] = UUID() }
        }
    }
    public func registerAppStates(in tree: ActionCapabilityNode) throws {
        try registry.withLock { value in
            guard !value.closed else { throw ActionCapabilitySessionError.closed }
            guard value.tree == nil else { throw ActionCapabilitySessionError.duplicate }
            value.tree = tree
        }
    }
    public func mountedApps(
        session: String, role: String, access: Configuration,
        operation: ActionIdentifier? = nil, arguments: [String: String] = [:], language: String = "en",
        validate: (ActionCapabilityMount.View) throws -> Void = { _ in }
    ) throws -> ActionCapabilityMount.View? {
        try updateMount(
            session: session, role: role, access: access, operation: operation,
            arguments: arguments, language: language, publish: false, validate: validate)?.view
    }

    public func prepareMount(session: String, role: String, access: Configuration, language: String = "en") throws
        -> MountedSnapshot?
    {
        try updateMount(session: session, role: role, access: access, language: language, publish: true) { _ in }
    }

    private func updateMount(
        session: String, role: String, access: Configuration,
        operation: ActionIdentifier? = nil, arguments: [String: String] = [:], language: String, publish: Bool,
        validate: (ActionCapabilityMount.View) throws -> Void
    ) throws -> MountedSnapshot? {
        try registry.withLock { value -> MountedSnapshot? in
            guard !value.closed, let generation = value.sessions[session] else {
                throw ActionCapabilitySessionError.closed
            }
            guard let tree = value.tree else {
                if operation != nil { throw ActionCapabilitySessionError.missing }
                return nil
            }
            let previous = value.mounts[session]?[role]
            guard previous != nil || (value.mounts[session]?.count ?? 0) < 16 else {
                throw ActionCapabilitySessionError.capacityExceeded
            }
            let mount: ActionCapabilityMount
            if let previous, previous.access == access {
                mount = previous.mount
            } else {
                mount = try ActionCapabilityMount(
                    root: tree, startup: access.startup, restoring: previous?.mount,
                    maximumDynamicLoads: access.maximumDynamicLoads, pressureTieBreak: access.pressureTieBreak,
                    language: language)
            }
            var entry = SessionMount(access: access, mount: mount, measurement: previous?.measurement)
            if publish {
                entry.preparePublication(language: language)
            } else {
                if previous?.access != access || operation != nil || mount.weightLanguage != language {
                    entry.measurement = nil
                }
                entry.mount.weightLanguage = language
            }
            if let operation { try entry.mount.perform(operation, arguments: arguments) }
            let view = entry.mount.view(language: language)
            try validate(view)
            value.mounts[session, default: [:]][role] = entry
            return MountedSnapshot(
                mount: entry.mount, language: language, view: view, session: session, role: role,
                measurement: entry.measurement,
                generation: generation)
        }
    }
    public func perform(
        _ command: ActionIdentifier, arguments: [String: String], session: String, role: String,
        access: Configuration, language: String = "en",
        validate: (ActionCapabilityMount.View) throws -> Void = { _ in }
    ) throws -> ActionCompletion {
        guard
            try mountedApps(
                session: session, role: role, access: access, operation: command,
                arguments: arguments, language: language, validate: validate) != nil
        else { throw ActionCapabilitySessionError.missing }
        var receipt = ["operation": command.description]
        receipt["path"] = arguments["path"]
        receipt["key"] = arguments["key"]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return .value(String(decoding: try encoder.encode(receipt), as: UTF8.self))
    }

    /// Deferred bookkeeping for one accepted scheduled call, never a business invocation.
    public func admission(for request: ScheduledAction) -> (@Sendable () -> Void)? {
        let session = request.envelope.sessionID
        let role = request.envelope.source
        return registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session],
                let hit = value.mounts[session]?[role]?.mount.hit(for: request.call.actionPath)
            else { return nil }
            return { [self] in
                registry.withLock { value in
                    guard !value.closed, value.sessions[session] == generation else { return }
                    value.mounts[session]?[role]?.mount.recordHit(hit)
                }
            }
        }
    }

    @MainActor public func context(session: String, role: String, language: String = "en") async throws
        -> ActionsContext
    {
        try await sampledContext(session: session, role: role, language: language).context
    }

    @MainActor public func sampledContext(
        session: String, role: String, snapshot: MountedSnapshot? = nil, language: String = "en"
    ) async throws -> (paths: [String], context: ActionsContext) {
        let frozen = try await promptSnapshot(session: session, role: role, snapshot: snapshot, language: language)
        return (frozen.full.states.map { $0.declaration.path.description }.sorted(), frozen.full.context())
    }

    @MainActor public func promptSnapshot(
        session: String, role: String, snapshot: MountedSnapshot? = nil, language: String = "en"
    ) async throws -> ActionCapabilityMount.PromptSnapshot {
        let publication = try registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session] else {
                throw ActionCapabilitySessionError.closed
            }
            if let snapshot {
                guard snapshot.session == session, snapshot.role == role, snapshot.generation == generation else {
                    throw ActionCapabilitySessionError.closed
                }
                return snapshot
            }
            guard var entry = value.mounts[session]?[role] else { throw ActionCapabilitySessionError.missing }
            entry.preparePublication(language: language)
            value.mounts[session]?[role] = entry
            return MountedSnapshot(
                mount: entry.mount, language: language, view: entry.mount.view(language: language),
                session: session, role: role, measurement: entry.measurement, generation: generation)
        }
        let frozen = try await publication.mount.snapshot(view: publication.view, language: publication.language)
        try registry.withLock { value in
            guard !value.closed, value.sessions[session] == publication.generation else {
                throw ActionCapabilitySessionError.closed
            }
            if let measurement = publication.measurement, value.mounts[session]?[role]?.measurement == measurement {
                value.mounts[session]?[role]?.mount.sampledValueBytes = frozen.full.sampledValueBytes
            }
        }
        return frozen
    }

    /// Read an installed State even when the caller has not expanded its prompt node.
    @MainActor public func getState(path: String) async throws -> MultimodalContextSnapshot {
        let tree = try registry.withLock { value in
            guard !value.closed else { throw ActionCapabilitySessionError.closed }
            guard let tree = value.tree else { throw ActionCapabilitySessionError.missing }
            return tree
        }
        let result = try await ActionCapabilityMount(root: tree).getState(path: path)
        try registry.withLock { value in
            guard !value.closed else { throw ActionCapabilitySessionError.closed }
        }
        return result
    }

    public func visibleStatePaths(session: String, role: String) throws -> [String] {
        try readers(session: session, role: role).1.keys.sorted()
    }
    private func readers(session: String, role: String? = nil) throws -> (UUID, [String: BoundAppState]) {
        try registry.withLock { value in
            guard !value.closed, let generation = value.sessions[session] else {
                throw ActionCapabilitySessionError.closed
            }
            var readers: [String: BoundAppState] = [:]
            for (owner, entry) in value.mounts[session] ?? [:] where role == nil || owner == role {
                let prompt = try ActionCapabilityPrompt(view: entry.mount.view())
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
        guard names.count <= 256, Set(names).count == names.count else {
            throw ActionCapabilitySessionError.capacityExceeded
        }
        let (generation, available) = try readers(session: session)
        var facts: [String: Any] = [:]
        var images: [ContextImage] = []
        var audio: [ContextAudio] = []
        for name in names.sorted() {
            try Task.checkCancellation()
            guard let state = available[name] else { throw ActionCapabilitySessionError.missing }
            let sample = try await state.read()
            facts[name] = try JSONSerialization.jsonObject(with: sample.facts, options: [.fragmentsAllowed])
            images.append(contentsOf: sample.images)
            audio.append(contentsOf: sample.audio)
        }
        try registry.withLock { value in
            guard !value.closed, value.sessions[session] == generation else {
                throw ActionCapabilitySessionError.closed
            }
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
            value.mounts.removeAll()
            value.sessions.removeAll()
        }
    }
}
