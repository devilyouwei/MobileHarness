import Foundation
import FunctionContracts
import Synchronization

/// One installation owns one identity per path. Typed and dynamic navigation use the same cache.
package final class CapabilityTree: Sendable {
    package let directory: ActionCapabilityDirectory
    private let cache = Mutex<[NodeRef: any AnyNode]?>([:])

    func invalidate() { cache.withLock { $0 = nil } }

    func requireLive() throws {
        guard cache.withLock({ $0 != nil }) else { throw NodeError.staleReference }
    }

    private let lifetime = Mutex<UUID?>(nil)
    func activate() { lifetime.withLock { $0 = UUID() } }
    func suspend() { lifetime.withLock { $0 = nil } }
    func validator() throws -> @Sendable () throws -> Void {
        guard let token = lifetime.withLock({ $0 }) else { throw NodeError.staleReference }
        return { [weak self] in
            guard self?.lifetime.withLock({ $0 }) == token else { throw NodeError.staleReference }
        }
    }

    let invoke:
        @Sendable (FunctionRequest, NodeOutput, ChannelBindings?, OwnerCredential?) async throws ->
            ActionCompletion
    let attach: @MainActor @Sendable (ActionIdentifier) throws -> ActionStateObservation
    package init(
        directory: ActionCapabilityDirectory,
        invoke:
            @escaping @Sendable (FunctionRequest, NodeOutput, ChannelBindings?, OwnerCredential?) async throws
            ->
            ActionCompletion = {
                _, _, _, _ in throw NodeError.unsupported
            },
        attach: @escaping @MainActor @Sendable (ActionIdentifier) throws -> ActionStateObservation = {
            _ in throw NodeError.unsupported
        }
    ) {
        self.directory = directory
        self.invoke = invoke
        self.attach = attach
    }

    func node(at path: String) throws -> any AnyNode {
        let id = try directory.reference(at: path)
        return try cache.withLock { entries in
            guard entries != nil else { throw NodeError.staleReference }
            if let existing = entries?[id] { return existing }
            let namespace = CompiledAppIndex.namespaces[path] ?? MetadataOnly.self
            let node = namespace.bind(id, descriptor: try directory.node(id), tree: self)
            entries?[id] = node
            return node
        }
    }

    package func node<N: NodeNamespace>(_ namespace: N.Type) throws -> Node<N> {
        guard let typed = try node(at: N.path) as? Node<N> else { throw NodeError.typeMismatch }
        return typed
    }

    private enum MetadataOnly: NodeNamespace { static let path = "" }
}

extension NodeNamespace {
    fileprivate static func bind(_ id: NodeRef, descriptor: ActionCapabilityNode, tree: CapabilityTree) -> any AnyNode {
        Node<Self>(id: id, descriptor: descriptor, tree: tree)
    }
}

public protocol AnyNode: AnyObject, Sendable {
    var id: NodeRef { get }
    var name: String { get }
    var path: String { get }
    var summary: String { get }
    func node(at path: String) throws -> any AnyNode
    func children(after cursor: ActionCapabilityDirectory.Cursor?, limit: Int) throws -> NodePage
    func docs(scope: ActionCapabilityView.Scope) throws -> String
    func instructions(scope: ActionCapabilityView.Scope) throws -> [String]
}

public struct NodePage: Sendable {
    public let items: [any AnyNode]
    public let next: ActionCapabilityDirectory.Cursor?
}

extension AnyNode {
    public func children() throws -> NodePage { try children(after: nil, limit: 32) }
    public func docs() throws -> String { try docs(scope: .current) }
    public func instructions() throws -> [String] { try instructions(scope: .current) }
}

public final class Node<N: NodeNamespace>: AnyNode {
    public let id: NodeRef
    public let path: String
    public let summary: String
    public var name: String { path.split(separator: ".").last.map(String.init) ?? "System" }
    let installation: @Sendable () throws -> CapabilityTree

    fileprivate init(id: NodeRef, descriptor: ActionCapabilityNode, tree: CapabilityTree) {
        self.id = id
        path = descriptor.path
        summary = descriptor.summary
        installation = { [weak tree] in
            guard let tree else { throw NodeError.staleReference }
            try tree.requireLive()
            return tree
        }
    }

    public func node(at path: String) throws -> any AnyNode {
        guard self.path.isEmpty || path == self.path || path.hasPrefix(self.path + ".") else {
            throw ActionCapabilityError.unknownNode(path)
        }
        return try installation().node(at: path)
    }

    public func node<Child: NodeNamespace>(_ type: Child.Type) throws -> Node<Child> {
        guard let child = try node(at: Child.path) as? Node<Child> else { throw NodeError.typeMismatch }
        return child
    }

    public func children(after cursor: ActionCapabilityDirectory.Cursor? = nil, limit: Int = 32) throws -> NodePage {
        let tree = try installation()
        let page = try tree.directory.children(of: id, after: cursor, limit: limit)
        return try NodePage(items: page.items.map { try tree.node(at: $0.path) }, next: page.next)
    }

    public func docs(scope: ActionCapabilityView.Scope = .current) throws -> String {
        try installation().directory.catalog(at: id, scope: scope, maximumBytes: 262144).docs
    }

    public func instructions(scope: ActionCapabilityView.Scope = .current) throws -> [String] {
        try installation().directory.catalog(at: id, scope: scope, maximumBytes: 262144).instructions
    }

    private func binding(
        _ dependencies: ChannelBindings? = nil, credential: OwnerCredential? = nil
    ) throws
        -> NodeClient<N>
    {
        let tree = try installation()
        return try NodeClient(
            directory: tree.directory, validate: tree.validator(), attach: tree.attach,
            invoke: { request, output in
                try await tree.invoke(request, output, dependencies, credential)
            })
    }

    public func call<T>(
        _ request: NodeRequest<N, T>, credential: OwnerCredential? = nil, dependencies: ActionShell.Dependencies? = nil
    ) async throws -> T {
        try await binding(dependencies?.bind(), credential: credential).call(request)
    }

    @MainActor public func read<T>(_ key: StateKey<N, T>) async throws -> T {
        try await binding().read(key)
    }

    @MainActor public func observe<T>(_ key: StateKey<N, T>) async throws -> StateStream<T> {
        try await binding().observe(key)
    }

    public func listen<T>(_ key: NodeEventKey<N, T>) throws -> EventStream<T> {
        try binding().listen(key)
    }
}
