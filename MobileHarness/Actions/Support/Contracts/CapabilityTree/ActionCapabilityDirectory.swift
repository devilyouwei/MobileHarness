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
    public internal(set) var visibleNodes: Set<String> = []
    public internal(set) var expandedNodes: Set<String> = []

    public init() {}

    public mutating func formUnion(_ other: Self) {
        visibleNodes.formUnion(other.visibleNodes)
        expandedNodes.formUnion(other.expandedNodes)
    }
}

/// A localized, projected directory. Visible collapsed Nodes keep their headings; expanded Nodes expose members.
public struct ActionCapabilityView: Sendable {
    public let path: String
    public let summary: String
    public let description: String?
    public let expanded: Bool
    public let visible: Bool
    public let actions: [ActionDeclaration]
    public let states: [BoundAppState]
    public let instructions: String?
    public let leafKind: ActionCapabilityNode.LeafKind?
    public let children: [Self]
    public let actionCount: Int
    public let stateCount: Int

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
public struct ActionCapabilityDirectory: Sendable {
    public let root: ActionCapabilityNode

    public init(root: ActionCapabilityNode) throws {
        guard root.path.isEmpty else { throw ActionCapabilityError.invalidNode(root.path) }
        self.root = root
    }

    // MARK: Browse

    /// The installed node at a canonical path, independent of any caller selection.
    public func node(at path: String) throws -> ActionCapabilityNode {
        try route(path).last ?? root
    }

    /// Whether the node at this path is a required child that follows its parent's presentation.
    public func isRequiredChild(_ path: String) throws -> Bool {
        let nodes = try route(path)
        guard let parent = nodes.dropLast().last, let name = path.split(separator: ".").last else { return false }
        return parent.requiredChildren.contains(String(name))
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
        var media = false
        root.visit { node in
            if let state = node.states.first(where: { $0.declaration.path.description == path }) {
                media = containsMedia(state.declaration.schema)
            }
        }
        return media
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
        for path in selection.paths { footprint.formUnion(try self.footprint(of: path)) }
        return footprint
    }

    public func project(
        _ selection: ActionCapabilitySelection, language: String = "en",
        translations: [String: ActionTranslation] = [:], globalState: [String: String] = [:]
    ) throws -> ActionCapabilityView {
        let footprint = try footprint(of: selection)
        func project(_ node: ActionCapabilityNode) -> ActionCapabilityView {
            let visible = footprint.visibleNodes.contains(node.path)
            let expose = footprint.expandedNodes.contains(node.path) || (visible && node.leafKind != nil)
            let actions: [ActionDeclaration] =
                expose
                ? node.actions.map { action in
                    let translation =
                        translations[action.path.description]
                        ?? root.actionTranslations[language]?[action.path.description]
                    return translation.map(action.localized) ?? action
                } : []
            return ActionCapabilityView(
                path: node.path, summary: node.localizedSummaries[language] ?? node.summary,
                description: expose ? (node.descriptions[language] ?? node.descriptions["en"]) : nil, expanded: expose,
                visible: visible,
                actions: actions,
                states: expose
                    ? (node.states + (node.sessionState.map { [$0.bound(to: globalState)] } ?? [])).map {
                        $0.localized(language)
                    } : [],
                instructions: expose ? (node.instructions[language] ?? node.instructions["en"]) : nil,
                leafKind: node.leafKind,
                children: visible
                    ? node.children.filter { expose || footprint.visibleNodes.contains($0.path) }.map(project) : [],
                actionCount: node.actionCount,
                stateCount: node.stateCount)
        }
        return project(root)
    }

    // MARK: Sample

    /// Read only the requested installed State. The session dictionary reads the supplied values.
    @MainActor public func readState(path: String, globalState: [String: String] = [:]) async throws
        -> MultimodalContextSnapshot
    {
        if let state = root.sessionState, state.declaration.path.description == path {
            return try await state.read(globalState)
        }
        var node = root
        for component in path.split(separator: ".", omittingEmptySubsequences: false) {
            if let state = node.states.first(where: { $0.declaration.path.description == path }) {
                return try await state.read()
            }
            let next = node.path.isEmpty ? String(component) : node.path + "." + component
            guard let child = node.children.first(where: { $0.path == next }) else {
                throw ActionCapabilityError.unknownNode(path)
            }
            node = child
        }
        guard let state = node.states.first(where: { $0.declaration.path.description == path }) else {
            throw ActionCapabilityError.unknownNode(path)
        }
        return try await state.read()
    }

    // MARK: Private

    private func route(_ path: String) throws -> [ActionCapabilityNode] {
        var node = root
        var nodes = [node]
        if path.isEmpty { return nodes }
        for part in path.split(separator: ".", omittingEmptySubsequences: false) {
            let next = node.path.isEmpty ? String(part) : node.path + "." + part
            guard let child = node.children.first(where: { $0.path == next }) else {
                throw ActionCapabilityError.unknownNode(path)
            }
            node = child
            nodes.append(node)
        }
        return nodes
    }

    private func expand(_ nodes: [ActionCapabilityNode], into footprint: inout ActionCapabilityFootprint) {
        func include(_ node: ActionCapabilityNode) {
            guard footprint.visibleNodes.insert(node.path).inserted else { return }
            for child in node.children {
                if let name = child.path.split(separator: ".").last, node.requiredChildren.contains(String(name)) {
                    include(child)
                    includeMemberLeaves(of: child)
                }
            }
        }
        func includeMemberLeaves(of node: ActionCapabilityNode) {
            footprint.expandedNodes.insert(node.path)
            for child in node.children where child.leafKind != nil { include(child) }
        }
        for node in nodes { include(node) }
        if let selected = nodes.last { includeMemberLeaves(of: selected) }
    }
}
