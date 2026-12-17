import Actions
import AgentCore
import Foundation
import FunctionContracts
import Synchronization

/// One installation, one independently closed prompt per session and role.
public final class AgentPromptRegistry: Sendable {
    private typealias SessionError = PromptTree.SessionError
    let capabilities: CapabilityTree

    static let maximumSessions = 64
    static let maximumRolesPerSession = 16

    private struct Registry: Sendable {
        var prompts: [String: [String: PromptTree]] = [:]
        var closed = false
    }

    private let registry = Mutex(Registry())
    init(_ capabilities: CapabilityTree) { self.capabilities = capabilities }

    public func open(session: String) throws {
        try registry.withLock { value in
            guard !value.closed else { throw SessionError.closed }
            if value.prompts[session] != nil { return }
            guard value.prompts.count < Self.maximumSessions else { throw SessionError.capacityExceeded }
            value.prompts[session] = [:]
        }
    }

    public func close(session: String) {
        registry.withLock { value in
            if let roles = value.prompts.removeValue(forKey: session) { for tree in roles.values { tree.close() } }
        }
    }

    public func close() {
        registry.withLock { value in
            value.closed = true
            for roles in value.prompts.values { for tree in roles.values { tree.close() } }
            value.prompts.removeAll()
        }
    }

    // MARK: Role ownership

    func tree(session: String, role: String, configuration: PromptTree.Configuration) throws -> PromptTree {
        try registry.withLock { value in
            guard !value.closed, value.prompts[session] != nil else { throw SessionError.closed }
            let previous = value.prompts[session]?[role]
            if let previous, previous.configuration == configuration {
                try previous.localize(AgentPrompts.language)
                return previous
            }
            guard previous != nil || (value.prompts[session]?.count ?? 0) < Self.maximumRolesPerSession else {
                throw SessionError.capacityExceeded
            }
            let next = try PromptTree(
                tree: capabilities, configuration: configuration,
                session: session, role: role, language: AgentPrompts.language, restoring: previous)
            previous?.close()
            value.prompts[session]?[role] = next
            return next
        }
    }

    func existing(_ session: String, _ role: String) throws -> PromptTree {
        try registry.withLock { value in
            guard !value.closed, value.prompts[session] != nil else { throw SessionError.closed }
            guard let tree = value.prompts[session]?[role] else { throw SessionError.missing }
            return tree
        }
    }

    @MainActor public func snapshot(of publication: PromptTree.Publication, credential: OwnerCredential? = nil)
        async throws -> ActionCapabilitySnapshot
    {
        guard let tree = try? existing(publication.session, publication.role) else { throw SessionError.closed }
        return try await tree.snapshot(of: publication, credential: credential)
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
            let tree = try? existing(publication.session, publication.role)
        else { return false }
        return tree.record(request.actionPath, publication: publication)
    }

}
