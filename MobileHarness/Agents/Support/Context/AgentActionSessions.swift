import Actions
import AgentCore
import Foundation
import Synchronization

/// Adapts role configuration and prompt language to the Actions-owned capability sessions.
public final class AgentActionSessions: Sendable {
    typealias MountedSnapshot = ActionCapabilitySessions.MountedSnapshot
    private let service = Mutex(ActionCapabilitySessions())
    public init() {}
    private var actions: ActionCapabilitySessions { service.withLock { $0 } }

    @MainActor public func bind(_ container: ActionsContainer) throws {
        _ = try container.capabilityTree()
        service.withLock { $0 = container.capabilitySessions }
    }
    public func registerAppStates(in tree: ActionCapabilityNode) throws { try actions.registerAppStates(in: tree) }
    public func open(session: String) throws { try actions.open(session: session) }
    public func close(session: String) { actions.close(session: session) }
    public func close() { actions.close() }

    func mountedApps(
        session: String, role: String, access: AgentConfigurations.AppAccess,
        operation: ActionIdentifier? = nil, arguments: [String: String] = [:],
        validate: (ActionCapabilityMount.View) throws -> Void = { _ in }
    ) throws -> ActionCapabilityMount.View? {
        try actions.mountedApps(
            session: session, role: role, access: access,
            operation: operation, arguments: arguments, language: AgentPrompts.language, validate: validate)
    }
    func prepareMount(session: String, role: String, access: AgentConfigurations.AppAccess) throws -> MountedSnapshot? {
        try actions.prepareMount(session: session, role: role, access: access, language: AgentPrompts.language)
    }
    func perform(
        _ command: ActionIdentifier, arguments: [String: String], session: String, role: String,
        access: AgentConfigurations.AppAccess, validate: (ActionCapabilityMount.View) throws -> Void
    ) throws -> ActionCompletion {
        try actions.perform(
            command, arguments: arguments, session: session, role: role,
            access: access, language: AgentPrompts.language, validate: validate)
    }
    @MainActor public func treeSnapshot(session: String, role: String) async throws
        -> ActionCapabilityMount.TreeSnapshot
    {
        try await actions.treeSnapshot(session: session, role: role, language: AgentPrompts.language)
    }
    @MainActor public func treePrompt(session: String, role: String) async throws -> ActionTreePrompt {
        try await treePrompt(session: session, role: role, snapshot: nil)
    }
    @MainActor func treePrompt(session: String, role: String, snapshot: MountedSnapshot?) async throws
        -> ActionTreePrompt
    {
        try await actions.treePrompt(
            session: session, role: role, snapshot: snapshot, language: AgentPrompts.language)
    }
    @MainActor public func getState(path: String) async throws -> MultimodalContextSnapshot {
        try await actions.getState(path: path)
    }
    public func visibleStatePaths(session: String, role: String) throws -> [String] {
        try actions.visibleStatePaths(session: session, role: role)
    }
    public func isMedia(_ name: String) -> Bool { actions.isMedia(name) }
    public func snapshot(session: String, names: [String]) async throws -> String {
        try await actions.snapshot(session: session, names: names)
    }
    @MainActor public func multimodalSnapshot(session: String, names: [String]) async throws
        -> MultimodalContextSnapshot
    {
        try await actions.multimodalSnapshot(session: session, names: names)
    }
}
