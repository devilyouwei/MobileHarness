import Foundation

/// Paths a caller asks to present. The root is always presented; each path also presents its ancestors.
public struct ActionCapabilitySelection: Hashable, Sendable {
    public let paths: [String]

    public init(_ paths: some Sequence<String> = [String]()) {
        self.paths = Set(paths).sorted()
    }

    public func adding(_ other: some Sequence<String>) -> Self { Self(paths + Array(other)) }
    public func removing(_ other: some Sequence<String>) -> Self { Self(Set(paths).subtracting(other)) }
}

/// Nodes one selected path makes visible and expands, including required children and member leaves.
public struct ActionCapabilityFootprint: Equatable, Sendable {
    public package(set) var visibleNodes: Set<String> = []
    public package(set) var expandedNodes: Set<String> = []

    // Only edges to selected children. Expanded nodes still present all direct discovery summaries.
    private var children: [String: Set<String>] = [:]

    mutating func include(_ path: String) -> Bool {
        guard visibleNodes.insert(path).inserted else { return false }
        if !path.isEmpty {
            let parent = path.lastIndex(of: ".").map { String(path[..<$0]) } ?? ""
            children[parent, default: []].insert(path)
        }
        return true
    }

    mutating func exclude(_ path: String) {
        visibleNodes.remove(path)
        let parent = path.lastIndex(of: ".").map { String(path[..<$0]) } ?? ""
        children[parent]?.remove(path)
        if children[parent]?.isEmpty == true { children[parent] = nil }
    }

    fileprivate func selectedChildren(of path: String) -> Set<String> { children[path] ?? [] }
    public init() {}

    public mutating func formUnion(_ other: Self) {
        for path in other.visibleNodes { _ = include(path) }
        expandedNodes.formUnion(other.expandedNodes)
    }
}

/// A localized, projected directory. Visible collapsed Nodes keep their headings; expanded Nodes expose members.
public struct ActionCapabilityView: Sendable {
    package let installed: InstalledActionIndex
    public let path: String
    public let summary: String
    public let description: String?
    public let expanded: Bool
    public let visible: Bool
    public let actions: [ActionDeclaration]
    public private(set) var states: [BoundAppState]
    public let instructions: String?
    public let leafKind: ActionCapabilityNode.LeafKind?
    public internal(set) var children: [Self]
    public let actionCount: Int
    public let stateCount: Int

    func sharedOnly() -> Self {
        var result = self
        result.states.removeAll { $0.scope == .owner }
        result.children = children.compactMap { child in
            let visible = child.sharedOnly()
            return child.leafKind == .state && visible.states.isEmpty ? nil : visible
        }
        return result
    }

    public enum Scope: Sendable { case current, children, subtree }

    public func node(at path: String) throws -> Self {
        if self.path == path { return self }
        guard let child = children.first(where: { path == $0.path || path.hasPrefix($0.path + ".") })
        else { throw ActionCapabilityError.unknownNode(path) }
        return try child.node(at: path)
    }

    private func scoped(_ scope: Scope) -> Self {
        var result = self
        switch scope {
        case .current: result.children = children.filter { $0.leafKind != nil }
        case .children: result.children = children.map { $0.scoped(.current) }
        case .subtree: break
        }
        return result
    }

    public func docs(scope: Scope = .current, maximumBytes: Int = 262144) throws -> String {
        var options = ActionTreePrompt.Options()
        options.instructions = false
        options.stateValues = false
        return try ActionTreePrompt(view: scoped(scope), maximumBytes: maximumBytes, options: options).markdown
    }

    public func instructions(scope: Scope = .current) -> [String] {
        scoped(scope).instructions(under: path)
    }

    /// Callable declarations exposed by this view, in directory order.
    public var declarations: [ActionDeclaration] {
        guard visible else { return [] }
        return actions + children.flatMap(\.declarations)
    }

    /// Tool definitions by canonical Action or subtree path. The empty path denotes System and selects every Tool.
    public func toolContexts(under path: String? = nil) -> [String: ActionToolContext] {
        let scope = path ?? ""
        let prefix = scope + "."
        return declarations.reduce(into: [:]) { contexts, declaration in
            let key = declaration.path.description
            if scope.isEmpty || key == scope || key.hasPrefix(prefix) {
                contexts[key] = declaration.toolContext
            }
        }
    }

    /// Localized visible guides beneath the exact node, in directory order.
    public func instructions(under path: String) -> [String] {
        if self.path == path {
            return [instructions].compactMap { $0 } + children.flatMap { $0.instructions(under: $0.path) }
        }
        guard self.path.isEmpty || path.hasPrefix(self.path + ".") else { return [] }
        return children.flatMap { $0.instructions(under: path) }
    }
}

/// Projects scenario-sized Markdown sections against the caller's actual function names.
public enum ActionWorkflowGuide {
    public static func render(_ source: String, names: [String: String]) -> String {
        let reference = /\[\[([A-Za-z][A-Za-z0-9_.]*)\]\]/
        return source.components(separatedBy: "\n# ").enumerated().compactMap { index, body in
            let section = (index == 0 ? body : "# " + body).trimmingCharacters(in: .whitespacesAndNewlines)
            guard section.matches(of: reference).allSatisfy({ names[String($0.1)] != nil }) else { return nil }
            return section.replacing(reference) { names[String($0.1)] ?? String($0.0) }
        }.joined(separator: "\n\n")
    }
}

/// Stateless queries over the installed capability tree. Every result depends only on explicit inputs.
public struct NodeRef: Hashable, Sendable {
    package let generation: UUID
    let offset: Int
}

public struct ActionMemberRef: Hashable, Sendable {
    public let node: NodeRef
    let offset: Int
}

/// Shared by projections from one installation. Contains no State readers or caller selections.
package struct InstalledActionIndex: Sendable {
    package let entries: [ActionIdentifier: (member: ActionMemberRef, declaration: ActionDeclaration)]
    package let pairedPaths: Set<String>
}

public final class ActionCapabilityDirectory: Sendable {
    /// Grants can retain this identity without keeping the directory or its services alive.
    final class InstallationIdentity: Sendable {}
    let identity = InstallationIdentity()

    public let root: ActionCapabilityNode
    package let generation = UUID()
    let sharedDomain = StateDomain()
    package func discardState() { sharedDomain.discard() }
    private let nodes: [ActionCapabilityNode]
    private let parents: [Int]
    private let required: [String: [Int]]
    private let leaves: [String: [Int]]
    private let index: [String: Int]
    private let actionPaths: [ActionIdentifier]
    private let installed: InstalledActionIndex
    private let modelIndex: InstalledActionIndex
    private let modelGuides: [String: [String: String]]
    private let states: [ActionIdentifier: BoundAppState]

    public init(root: ActionCapabilityNode) throws {
        guard root.path.isEmpty else { throw ActionCapabilityError.invalidNode(root.path) }
        self.root = root
        var entries: [ActionCapabilityNode] = []
        var paths: [String: Int] = [:]
        var parents: [Int] = []
        var states: [ActionIdentifier: BoundAppState] = [:]
        var actions: [ActionDeclaration] = []
        func visit(_ node: ActionCapabilityNode, parent: Int) {
            let position = entries.count
            entries.append(node)
            paths[node.path] = position
            parents.append(parent)
            for state in node.states { states[state.declaration.path] = state }
            actions.append(contentsOf: node.actions)
            for child in node.children { visit(child, parent: position) }
        }
        visit(root, parent: 0)
        var members: [ActionIdentifier: (member: ActionMemberRef, declaration: ActionDeclaration)] = [:]
        var pairedPaths: Set<String> = []
        for (offset, action) in actions.enumerated() {
            guard let owner = paths[action.path.nodePath] else {
                throw ActionCapabilityError.invalidNode(action.path.description)
            }
            let ref = ActionMemberRef(node: NodeRef(generation: generation, offset: owner), offset: offset)
            members[action.path] = (ref, action)
            if action.tagForm?.acceptsPair == true { pairedPaths.insert(action.path.description) }
        }
        var required: [String: [Int]] = [:]
        var leaves: [String: [Int]] = [:]
        for (position, child) in entries.enumerated().dropFirst() where !child.hidden {
            let parent = entries[parents[position]]
            if child.leafKind != nil { leaves[parent.path, default: []].append(position) }
            if let name = child.path.split(separator: ".").last, parent.requiredChildren.contains(String(name)) {
                required[parent.path, default: []].append(position)
            }
        }
        self.required = required
        self.leaves = leaves
        self.nodes = entries
        self.index = paths
        self.parents = parents
        actionPaths = actions.map(\.path)
        installed = InstalledActionIndex(entries: members, pairedPaths: pairedPaths)
        for action in actions where action.hidden {
            members.removeValue(forKey: action.path)
            pairedPaths.remove(action.path.description)
        }
        modelIndex = InstalledActionIndex(entries: members, pairedPaths: pairedPaths)
        // Prune entire scenarios before exposing raw Instructions to Tool and XML clients.
        var hidden = Set(entries.filter(\.hidden).map(\.path))
        for action in actions where action.hidden { hidden.insert(action.path.description) }
        for (path, state) in states where state.declaration.hidden { hidden.insert(path.description) }
        modelGuides = entries.reduce(into: [:]) { guides, node in
            guard !node.hidden, !node.instructions.isEmpty else { return }
            guides[node.path] = node.instructions.mapValues { source in
                guard !hidden.isEmpty else { return source }
                return source.components(separatedBy: "\n# ").enumerated().compactMap { index, body in
                    guard !hidden.contains(where: { body.contains("[[\($0)]]") }) else { return nil }
                    return (index == 0 ? "" : "# ") + body
                }.joined(separator: "\n")
            }
        }
        let domain = sharedDomain
        self.states = try states.mapValues { try $0.installed(in: domain) }
    }

    public func reference(at path: String) throws -> NodeRef {
        guard let offset = index[path] else { throw ActionCapabilityError.unknownNode(path) }
        return NodeRef(generation: generation, offset: offset)
    }

    public func node(_ ref: NodeRef) throws -> ActionCapabilityNode {
        guard ref.generation == generation, nodes.indices.contains(ref.offset) else { throw NodeError.staleReference }
        return nodes[ref.offset]
    }

    public func action(_ ref: ActionMemberRef) throws -> ActionDeclaration {
        guard ref.node.generation == generation, actionPaths.indices.contains(ref.offset),
            let entry = installed.entries[actionPaths[ref.offset]], entry.member == ref
        else { throw NodeError.staleReference }
        return entry.declaration
    }

    package func action(at path: ActionIdentifier) throws -> ActionDeclaration {
        guard let entry = installed.entries[path] else { throw NodeError.unavailable }
        return entry.declaration
    }

    func state(_ path: ActionIdentifier) throws -> BoundAppState {
        guard let state = states[path] else { throw ActionStateObservationError.unknownState(path) }
        return state
    }

    // MARK: Browse

    /// The installed node at a canonical path, independent of any caller selection.
    public func node(at path: String) throws -> ActionCapabilityNode {
        try node(reference(at: path))
    }

    public struct Cursor: Sendable {
        fileprivate let parent: NodeRef
        fileprivate let language: String
        fileprivate let next: Int
    }

    public struct Summary: Sendable {
        public let reference: NodeRef
        public let path: String
        public let summary: String
    }

    /// Host-only discovery. No selection, sampling or expansion is performed.
    public func children(
        of parent: NodeRef, language: String = "en", after cursor: Cursor? = nil, limit: Int = 32
    ) throws -> (items: [Summary], next: Cursor?) {
        guard (1...128).contains(limit) else { throw NodeError.capacity }
        if let cursor, cursor.parent != parent || cursor.language != language { throw NodeError.staleReference }
        let children = try node(parent).children
        let start = cursor?.next ?? 0
        let end = min(start + limit, children.count)
        let items = try children[start..<end].map { child in
            Summary(
                reference: try reference(at: child.path), path: child.path,
                summary: child.localizedSummaries[language] ?? child.summary)
        }
        return (items, end < children.count ? Cursor(parent: parent, language: language, next: end) : nil)
    }

    /// Explicit privileged export. Return only static text, never a callable manifest or service.
    public func catalog(
        at reference: NodeRef, scope: ActionCapabilityView.Scope = .current,
        language: String = "en", maximumBytes: Int
    ) throws -> (docs: String, instructions: [String]) {
        guard maximumBytes > 0 else { throw ActionCapabilityError.promptCapacity }
        let base = try node(reference)
        guard !base.hidden else { throw ActionCapabilityError.unknownNode(base.path) }
        var footprint = ActionCapabilityFootprint()
        func include(_ node: ActionCapabilityNode, _ scope: ActionCapabilityView.Scope) {
            footprint.visibleNodes.insert(node.path)
            footprint.expandedNodes.insert(node.path)
            switch scope {
            case .current:
                for offset in leaves[node.path, default: []] { footprint.visibleNodes.insert(nodes[offset].path) }
            case .children: for child in node.children where !child.hidden { include(child, .current) }
            case .subtree: for child in node.children where !child.hidden { include(child, .subtree) }
            }
        }
        include(base, scope)
        let view = project(footprint: footprint, language: language, base: base)
        let docs = try view.docs(scope: scope, maximumBytes: maximumBytes)
        let guides = view.instructions(scope: scope)
        guard guides.reduce(docs.utf8.count, { $0 + $1.utf8.count }) <= maximumBytes else {
            throw ActionCapabilityError.promptCapacity
        }
        return (docs, guides)
    }

    /// Whether the node at this path is a required child that follows its parent's presentation.
    public func isRequiredChild(_ path: String) throws -> Bool {
        let position = try reference(at: path).offset
        guard position != 0 else { return false }
        return required[nodes[parents[position]].path]?.contains(position) == true
    }

    public func isMediaState(_ path: String) -> Bool {
        func containsMedia(_ schema: ActionStateSchema) -> Bool {
            switch schema {
            case .image, .audio: true
            case .array(let item), .optional(let item), .map(let item), .constrained(let item, _): containsMedia(item)
            case .object(let fields): fields.contains { containsMedia($0.type) }
            default: false
            }
        }
        guard let id = ActionIdentifier(path: path), let state = states[id] else { return false }
        return containsMedia(state.declaration.schema)
    }

    // MARK: Project

    /// Nodes presented by one path: its ancestors, required children and, when expanded, its member leaves.
    public func footprint(of path: String) throws -> ActionCapabilityFootprint {
        var footprint = ActionCapabilityFootprint()
        expand(try route(path), into: &footprint)
        return footprint
    }

    /// Nodes presented by a selection, including the always-presented root.
    public func footprint(of selection: ActionCapabilitySelection) throws -> ActionCapabilityFootprint {
        var footprint = try footprint(of: "")
        for path in selection.paths { expand(try route(path), into: &footprint) }
        return footprint
    }

    public func project(
        _ selection: ActionCapabilitySelection, language: String = "en",
        translations: [String: ActionTranslation] = [:]
    ) throws -> ActionCapabilityView {
        try project(
            footprint: footprint(of: selection), language: language, translations: translations)
    }

    package func project(
        footprint: ActionCapabilityFootprint, language: String,
        translations: [String: ActionTranslation] = [:],
        base: ActionCapabilityNode? = nil
    ) -> ActionCapabilityView {
        func project(_ node: ActionCapabilityNode) -> ActionCapabilityView {
            let visible = footprint.visibleNodes.contains(node.path)
            let expose = footprint.expandedNodes.contains(node.path) || (visible && node.leafKind != nil)
            let actions: [ActionDeclaration] =
                expose
                ? node.actions.filter { !$0.hidden }.map { action in
                    let translation =
                        translations[action.path.description]
                        ?? root.actionTranslations[language]?[action.path.description]
                    return translation.map(action.localized) ?? action
                } : []
            let children: [ActionCapabilityNode]
            if !visible {
                children = []
            } else if base != nil {
                children = node.children.filter { footprint.visibleNodes.contains($0.path) }
            } else if expose {
                children = node.children.filter { !$0.hidden }
            } else {
                children = footprint.selectedChildren(of: node.path).compactMap { index[$0] }.sorted().map { nodes[$0] }
            }
            return ActionCapabilityView(
                installed: modelIndex, path: node.path, summary: node.localizedSummaries[language] ?? node.summary,
                description: expose ? (node.descriptions[language] ?? node.descriptions["en"]) : nil, expanded: expose,
                visible: visible,
                actions: actions,
                states: expose
                    ? node.states.filter { !$0.declaration.hidden }.map {
                        (states[$0.declaration.path] ?? $0).localized(language)
                    } : [],
                instructions: expose ? (modelGuides[node.path]?[language] ?? modelGuides[node.path]?["en"]) : nil,
                leafKind: node.leafKind,
                children: children.map(project),
                actionCount: node.actionCount,
                stateCount: node.stateCount)
        }
        return project(base ?? root)
    }

    // MARK: Sample

    /// Read only the requested installed State.
    @MainActor package func readState(path: String) async throws
        -> MultimodalContextSnapshot
    {
        guard let id = ActionIdentifier(path: path), let state = states[id] else {
            throw ActionCapabilityError.unknownNode(path)
        }
        return try await state.read()
    }

    private func route(_ path: String) throws -> [ActionCapabilityNode] {
        var position = try reference(at: path).offset
        guard !nodes[position].hidden else { throw ActionCapabilityError.unknownNode(path) }
        var chain = [nodes[position]]
        while position != 0 {
            position = parents[position]
            chain.append(nodes[position])
        }
        return chain.reversed()
    }

    private func expand(_ nodes: [ActionCapabilityNode], into footprint: inout ActionCapabilityFootprint) {
        func include(_ node: ActionCapabilityNode) {
            guard footprint.include(node.path) else { return }
            for offset in required[node.path] ?? [] {
                include(self.nodes[offset])
                includeMemberLeaves(of: self.nodes[offset])
            }
        }
        func includeMemberLeaves(of node: ActionCapabilityNode) {
            guard footprint.expandedNodes.insert(node.path).inserted else { return }
            for offset in leaves[node.path] ?? [] { include(self.nodes[offset]) }
        }
        for node in nodes { include(node) }
        if let selected = nodes.last { includeMemberLeaves(of: selected) }
    }
}
