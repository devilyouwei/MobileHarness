import Actions
import AgentCore
import Foundation
import Synchronization

/// Adapts role configuration and language to the Actions-owned context service.
public final class AgentActionsContext: Sendable {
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
    @MainActor public func promptSnapshot(session: String, role: String) async throws
        -> ActionCapabilityMount.PromptSnapshot
    {
        try await actions.promptSnapshot(session: session, role: role, language: AgentPrompts.language)
    }
    @MainActor public func context(session: String, role: String) async throws -> ActionsContext {
        try await actions.context(session: session, role: role, language: AgentPrompts.language)
    }
    @MainActor func sampledContext(session: String, role: String, snapshot: MountedSnapshot? = nil) async throws
        -> (paths: [String], context: ActionsContext)
    {
        try await actions.sampledContext(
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
