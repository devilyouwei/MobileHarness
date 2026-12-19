import Actions
import AgentCore
import Foundation
import FunctionContracts
import Synchronization

/// Sessions retain revocable handles. Actions owns each registered type’s selection.
public final class AgentPromptRegistry: Sendable {
    private typealias SessionError = PromptTree.SessionError
    let capabilities: CapabilityTree

    static let maximumSessions = 64
    static let maximumRolesPerSession = 16

    private struct Registry: Sendable {
        var handles: [String: [String: PromptTree]] = [:]
        var closed = false
    }

    private let registry = Mutex(Registry())
    init(_ capabilities: CapabilityTree) { self.capabilities = capabilities }

    public func open(session: String) throws {
        try registry.withLock { value in
            guard !value.closed else { throw SessionError.closed }
            if value.handles[session] != nil { return }
            guard value.handles.count < Self.maximumSessions else { throw SessionError.capacityExceeded }
            value.handles[session] = [:]
        }
    }

    public func close(session: String) {
        registry.withLock { value in
            if let roles = value.handles.removeValue(forKey: session) { for tree in roles.values { tree.close() } }
        }
    }

    public func close() {
        registry.withLock { value in
            value.closed = true
            for roles in value.handles.values { for tree in roles.values { tree.close() } }
            value.handles.removeAll()
        }
    }

    // MARK: Session handles

    func tree(
        session: String, role: String, configuration: PromptTree.Configuration, credential: OwnerCredential? = nil
    ) throws -> PromptTree {
        try registry.withLock { value in
            guard !value.closed, value.handles[session] != nil else { throw SessionError.closed }
            let language = AgentPrompts.language
            let previous = value.handles[session]?[role]
            if let previous, previous.configuration == configuration, previous.credential === credential,
                previous.isCurrent
            {
                try previous.localize(language)
                return previous
            }
            guard previous != nil || (value.handles[session]?.count ?? 0) < Self.maximumRolesPerSession else {
                throw SessionError.capacityExceeded
            }
            let next = try PromptTree(
                tree: capabilities, configuration: configuration,
                session: session, role: role, language: language, credential: credential,
                restoring: previous)
            try next.localize(language)
            previous?.close()
            value.handles[session]?[role] = next
            return next
        }
    }

    func existing(_ session: String, _ role: String) throws -> PromptTree {
        try registry.withLock { value in
            guard !value.closed, value.handles[session] != nil else { throw SessionError.closed }
            guard let tree = value.handles[session]?[role] else { throw SessionError.missing }
            guard tree.isCurrent else { throw SessionError.closed }
            return tree
        }
    }

    private func publisher(of publication: PromptTree.Publication) -> PromptTree? {
        guard let tree = publication.origin else { return nil }
        return registry.withLock { value in
            guard value.handles[tree.session]?[tree.role] === tree else { return nil }
            return tree
        }
    }

    @MainActor static func withEditor<Value: Sendable>(
        role: String, _ body: @MainActor () async throws -> Value
    ) async rethrows -> Value {
        guard role == AgentID.assistant.rawValue else { return try await body() }
        let id = OutputEnvelope.assistantEditorID
        return try await EditorStatePublication.$editorID.withValue(id) {
            try await VimStatePublication.$editorID.withValue(id) { try await body() }
        }
    }

    @MainActor public func snapshot(of publication: PromptTree.Publication)
        async throws -> ActionCapabilitySnapshot
    {
        guard let tree = publisher(of: publication) else { throw SessionError.closed }
        return try await Self.withEditor(role: tree.role) { try await tree.snapshot(of: publication) }
    }

    /// Travel with the original XML output so earlier System commands have already committed.
    struct ModelAccess: Sendable {
        weak var registry: AgentPromptRegistry?
        let publicationID: UUID
        let action: ActionIdentifier

        func apply(owner: ExecutionOwner, grants: CapabilityRegistry) throws {
            guard let registry else { throw PromptTree.SessionError.closed }
            let tree = try registry.existing(owner.sessionID, owner.endpoint)
            try tree.modelAccess(action, publicationID: publicationID) { view in
                _ = try CapabilityRegistry(view: view, grants: grants)
            }
        }
    }

    @discardableResult
    public func recordUse(of call: ActionCall, manifest: ActionCallManifest, publication: PromptTree.Publication)
        -> Bool
    {
        let request = call.functionRequest
        guard call.scope != .end, manifest.action(at: request.actionPath) != nil,
            (try? manifest.verify(request, scope: call.scope)) != nil,
            let tree = publisher(of: publication)
        else { return false }
        return tree.record(request.actionPath, publication: publication)
    }

}
