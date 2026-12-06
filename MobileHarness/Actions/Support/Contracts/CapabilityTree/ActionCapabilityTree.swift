import Foundation

/// A caller-local root command. The caller supplies the current prompt mount.
public struct ActionMountControl: Sendable {
    public let declaration: ActionDeclaration
    public let apply: @Sendable (inout ActionCapabilityMount, [String: String]) throws -> ActionCompletion

    public init(
        declaration: ActionDeclaration, receiptArgument: String? = nil,
        apply: @escaping @Sendable (inout ActionCapabilityMount, [String: String]) throws -> Void
    ) {
        self.declaration = declaration
        self.apply = { mount, arguments in
            try apply(&mount, arguments)
            guard let receiptArgument else { return .completed }
            var receipt = ["operation": declaration.path.description]
            receipt[receiptArgument] = arguments[receiptArgument]
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return .value(String(decoding: try encoder.encode(receipt), as: UTF8.self))
        }
    }
}

/// A bound node in the host's capability directory. The root has the empty path.
/// Static assets stay in the app bundle. State readers retain the executing service.
public struct ActionCapabilityNode: Sendable {
    public let path: String
    public let summary: String
    public let descriptions: [String: String]
    public let localizedSummaries: [String: String]
    fileprivate let actionTranslations: [String: [String: ActionTranslation]]
    public let actions: [ActionDeclaration]
    public let states: [BoundAppState]
    public let instructions: [String: String]
    public let children: [Self]
    /// Available declarations in this entire subtree, independent of mount expansion.
    public let actionCount: Int
    public let stateCount: Int
    public let sessionState: ReadOnlyAppState<[String: String]>?
    public let mountControls: [ActionMountControl]
    public let requiredChildren: Set<String>
    public let startupPaths: Set<String>

    public init(
        path: String, summary: String, localizedSummaries: [String: String] = [:], descriptions: [String: String] = [:],
        actions: [ActionDeclaration] = [], states: [BoundAppState] = [],
        instructions: [String: String] = [:], children: [Self] = [], requiredChildren: Set<String> = [],
        startupPaths: Set<String> = [], mountControls: [ActionMountControl] = [],
        sessionState: ReadOnlyAppState<[String: String]>? = nil,
        actionTranslations: [String: [String: ActionTranslation]] = [:]
    ) throws {
        let parts = path.split(separator: ".", omittingEmptySubsequences: false)
        guard path.isEmpty || parts.allSatisfy({ ActionIdentifier.validName(String($0), allowDots: false) }) else {
            throw CapabilityTreeError.invalidNode(path)
        }
        let prefix = path.isEmpty ? "" : path + "."
        let names = children.map { String($0.path.dropFirst(prefix.count)) }
        guard Set(names).count == names.count, requiredChildren.isSubset(of: Set(names)),
            zip(children, names).allSatisfy({
                $0.path == prefix + $1 && ActionIdentifier.validName($1, allowDots: false)
            })
        else { throw CapabilityTreeError.invalidNode(path) }
        guard mountControls.isEmpty || path.isEmpty,
            Set(mountControls.map(\.declaration.path)).count == mountControls.count,
            mountControls.allSatisfy({ actions.contains($0.declaration) })
        else { throw CapabilityTreeError.invalidNode(path) }
        guard sessionState == nil || path.isEmpty,
            Set(actions.map(\.path)).count == actions.count,
            Set(states.map(\.declaration.path)).count == states.count
        else { throw CapabilityTreeError.invalidNode(path) }
        for action in actions { try action.validate() }
        for state in states {
            try state.declaration.validateDocumentation()
            for localized in state.translations.values { try localized.validateDocumentation() }
        }
        if let sessionState {
            try sessionState.declaration.validateDocumentation()
            for localized in sessionState.translations.values { try localized.validateDocumentation() }
        }
        if !startupPaths.isEmpty {
            guard path.isEmpty else { throw CapabilityTreeError.invalidNode(path) }
            var missing = startupPaths.subtracting([""])
            for child in children { child.visit { _ = missing.remove($0.path) } }
            if let unknown = missing.sorted().first { throw CapabilityTreeError.unknownNode(unknown) }
        }
        self.startupPaths = startupPaths
        self.sessionState = sessionState
        self.mountControls = mountControls
        self.path = path
        self.descriptions = descriptions
        self.localizedSummaries = localizedSummaries
        self.summary = summary
        self.actionTranslations = actionTranslations
        self.actions = actions
        self.states = states
        self.instructions = instructions
        self.children = children.sorted { $0.path < $1.path }
        actionCount = actions.count + children.reduce(0) { $0 + $1.actionCount }
        stateCount = states.count + (sessionState == nil ? 0 : 1) + children.reduce(0) { $0 + $1.stateCount }
        self.requiredChildren = requiredChildren
    }

    /// A business Action has a terminal directory entry at its canonical transport path.
    public init(action: ActionDeclaration, instructions: [String: String] = [:]) throws {
        try action.validate()
        try self.init(
            path: action.path.description, summary: action.path.function, actions: [action],
            instructions: instructions)
    }

    /// Assemble canonical app.module.action leaves and State leaves in one directory.
    public static func modules(
        for app: String, actions: [ActionDeclaration], states: [BoundAppState],
        summaries: [String: String] = [:], localizedSummaries: [String: [String: String]] = [:],
        descriptions: [String: [String: String]] = [:],
        instructions: [String: [String: String]] = [:]
    ) throws -> [Self] {
        guard ActionIdentifier.validName(app, allowDots: false),
            actions.allSatisfy({ $0.path.domain == app }),
            states.allSatisfy({
                $0.declaration.path.domain == app && $0.declaration.path.isValid
            })
        else { throw CapabilityTreeError.invalidNode(app) }
        var children: [String: [Self]] = [:]
        var branches = Set<String>()
        func insert(_ leaf: Self, at identifier: ActionIdentifier) {
            let module = identifier.module.isEmpty ? app : app + "." + identifier.module
            children[module, default: []].append(leaf)
            var prefix = app
            for part in identifier.module.split(separator: ".") {
                prefix += "." + part
                branches.insert(prefix)
            }
        }
        for action in actions {
            insert(
                try Self(action: action, instructions: instructions[action.path.description] ?? [:]), at: action.path)
        }
        for state in states {
            let id = state.declaration.path
            insert(
                try Self(
                    path: id.description, summary: id.function, states: [state],
                    instructions: instructions[id.description] ?? [:]), at: id)
        }
        // Descendants sort after their prefixes. Assemble each branch once, bottom up.
        for path in branches.sorted(by: >) {
            guard let dot = path.lastIndex(of: ".") else { throw CapabilityTreeError.invalidNode(path) }
            let module = String(path.dropFirst(app.count + 1))
            let node = try Self(
                path: path,
                summary: localizedSummaries[path]?["en"] ?? summaries[module]
                    ?? String(path[path.index(after: dot)...]),
                localizedSummaries: localizedSummaries[path] ?? [:], descriptions: descriptions[path] ?? [:],
                instructions: instructions[path] ?? [:], children: children.removeValue(forKey: path) ?? [])
            children[String(path[..<dot]), default: []].append(node)
        }
        return (children[app] ?? []).sorted { $0.path < $1.path }
    }

    public enum LeafKind: Sendable { case action, state }

    fileprivate var leafKind: LeafKind? {
        guard children.isEmpty else { return nil }
        if actions.first?.path.description == path { return .action }
        if states.first?.declaration.path.description == path { return .state }
        return nil
    }

    public func visit(_ body: (Self) throws -> Void) rethrows {
        try body(self)
        for child in children { try child.visit(body) }
    }

}

public enum CapabilityTreeError: Error, Equatable {
    case invalidArguments, stateCapacity, promptCapacity, mountCapacity
    case invalidNode(String)
    case unknownNode(String)
    case requiredNode(String)
}

/// A role/session owns its mount by value. Mutating visibility never starts or stops a service.
public struct ActionCapabilityMount: Sendable {
    public struct View: Sendable {
        public let path: String
        public let summary: String
        public let description: String?
        public let expanded: Bool
        public let loaded: Bool
        public let actions: [ActionDeclaration]
        public let states: [BoundAppState]
        public let instructions: String?
        public let leafKind: ActionCapabilityNode.LeafKind?
        public var isActionLeaf: Bool { leafKind == .action }
        public let children: [Self]
        public let actionCount: Int
        public let stateCount: Int

        /// Query visible Tool definitions by canonical Action or subtree path. The empty path denotes System.
        public func toolContexts(under path: String? = nil) -> [String: ActionToolContext] {
            let scope = path ?? ""
            let prefix = scope + "."
            return loadedDeclarations.reduce(into: [:]) { contexts, declaration in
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

        public var loadedDeclarations: [ActionDeclaration] {
            guard loaded else { return [] }
            return actions + children.flatMap(\.loadedDeclarations)
        }
    }

    public static let defaultMaximumDynamicLoads = 8
    public static let supportedDynamicLoads = 1...128
    private static let usageWindow: UInt64 = 8

    public struct Hit: Sendable {
        fileprivate let path: String
        fileprivate let selections: [String: UUID]
    }

    public enum PressureTieBreak: String, Decodable, Sendable {
        case recency, promptBytes
    }

    private let pressureTieBreak: PressureTieBreak
    var weightLanguage: String {
        didSet {
            if weightLanguage != oldValue { sampledStateBytes.removeAll() }
        }
    }
    var sampledStateBytes: [ActionIdentifier: Int] = [:]

    private struct DynamicSelection: Sendable {
        let identity = UUID()
        let loaded: Set<String>
        let expanded: Set<String>
        var lastUsed: UInt64
        var hits: [UInt64: Int] = [:]
        var count: Int { hits.values.reduce(0, +) }
    }

    private let maximumDynamicLoads: Int?
    private var selections: [String: DynamicSelection] = [:]
    private var residentExpanded: Set<String> = []
    private var epoch: UInt64 = 0

    public private(set) var globalValues: [String: String] = [:]
    private var startupPaths: Set<String> = []
    private var resident: Set<String> = [""]
    private let root: ActionCapabilityNode
    private var loaded: Set<String> = []
    private var expanded: Set<String> = [""]

    public init(
        root: ActionCapabilityNode,
        startup: [String]? = nil, restoring previous: ActionCapabilityMount? = nil, maximumDynamicLoads: Int? = nil,
        pressureTieBreak: PressureTieBreak = .recency, language: String = "en"
    ) throws {
        guard root.path.isEmpty else { throw CapabilityTreeError.invalidNode(root.path) }
        if let maximumDynamicLoads, !Self.supportedDynamicLoads.contains(maximumDynamicLoads) {
            throw CapabilityTreeError.mountCapacity
        }
        self.pressureTieBreak = pressureTieBreak
        self.weightLanguage = language
        self.maximumDynamicLoads = maximumDynamicLoads
        globalValues = previous?.globalValues ?? [:]
        self.root = root
        expand([root])
        startupPaths = startup.map(Set.init) ?? previous?.startupPaths.filter { (try? route($0)) != nil } ?? []
        var initial = startupPaths
        root.visit { node in
            if root.startupPaths.contains(node.path) { initial.insert(node.path) }
        }
        for path in initial.sorted() { expand(try route(path)) }
        // Startup and required content form the base of every subsequent projection.
        resident = loaded
        residentExpanded = expanded
        if let previous {
            epoch = previous.epoch
            for (path, selection) in previous.selections {
                guard let route = try? route(path), !isResidentSelection(path) else { continue }
                var restored = footprint(route)
                restored.lastUsed = selection.lastUsed
                restored.hits = selection.hits
                selections[path] = restored
            }
            if let maximumDynamicLoads { try trim(to: maximumDynamicLoads) }
            rebuildVisibility()
        }
    }

    private func route(_ path: String) throws -> [ActionCapabilityNode] {
        var node = root
        var nodes = [node]
        if path.isEmpty { return nodes }
        for part in path.split(separator: ".", omittingEmptySubsequences: false) {
            let next = node.path.isEmpty ? String(part) : node.path + "." + part
            guard let child = node.children.first(where: { $0.path == next }) else {
                throw CapabilityTreeError.unknownNode(path)
            }
            node = child
            nodes.append(node)
        }
        return nodes
    }

    private mutating func include(_ node: ActionCapabilityNode) {
        guard loaded.insert(node.path).inserted else { return }
        for child in node.children {
            if let name = child.path.split(separator: ".").last, node.requiredChildren.contains(String(name)) {
                include(child)
                includeMemberLeaves(of: child)
            }
        }
    }

    private mutating func includeMemberLeaves(of node: ActionCapabilityNode) {
        expanded.insert(node.path)
        for child in node.children where child.leafKind != nil { include(child) }
    }

    /// Read only the requested State. Presentation flags never participate in lookup.
    @MainActor public func getState(path: String) async throws -> MultimodalContextSnapshot {
        if let state = root.sessionState, state.declaration.path.description == path {
            return try await state.read(globalValues)
        }
        var node = root
        for component in path.split(separator: ".", omittingEmptySubsequences: false) {
            if let state = node.states.first(where: { $0.declaration.path.description == path }) {
                return try await state.read()
            }
            let next = node.path.isEmpty ? String(component) : node.path + "." + component
            guard let child = node.children.first(where: { $0.path == next }) else {
                throw CapabilityTreeError.unknownNode(path)
            }
            node = child
        }
        guard let state = node.states.first(where: { $0.declaration.path.description == path }) else {
            throw CapabilityTreeError.unknownNode(path)
        }
        return try await state.read()
    }

    @discardableResult
    public mutating func perform(_ control: ActionIdentifier, arguments: [String: String]) throws -> ActionCompletion {
        guard let command = root.mountControls.first(where: { $0.declaration.path == control }) else {
            throw CapabilityTreeError.unknownNode(control.description)
        }
        var candidate = self
        let completion = try command.apply(&candidate, arguments)
        self = candidate
        return completion
    }

    public mutating func setGlobalValue(_ value: String?, for key: String) throws {
        guard !key.isEmpty, key.utf8.count <= 64 else { throw CapabilityTreeError.invalidArguments }
        if let value {
            guard value.utf8.count <= 1024, globalValues[key] != nil || globalValues.count < 32 else {
                throw CapabilityTreeError.stateCapacity
            }
        }
        var next = globalValues
        next[key] = value
        guard try JSONEncoder().encode(next).count <= 4096 else {
            throw CapabilityTreeError.stateCapacity
        }
        globalValues = next
    }

    private func isResidentSelection(_ path: String) -> Bool {
        // A resident navigation ancestor may still be explicitly expanded.
        residentExpanded.contains(path) || (resident.contains(path) && (try? route(path).last?.leafKind) != nil)
    }

    private func footprint(_ nodes: [ActionCapabilityNode]) -> DynamicSelection {
        var projection = self
        projection.loaded = []
        projection.expanded = []
        projection.expand(nodes)
        return DynamicSelection(
            loaded: projection.loaded, expanded: projection.expanded, lastUsed: epoch)
    }

    private mutating func expand(_ nodes: [ActionCapabilityNode]) {
        for node in nodes { include(node) }
        if let selected = nodes.last { includeMemberLeaves(of: selected) }
    }

    private mutating func rebuildVisibility() {
        loaded = resident
        expanded = residentExpanded
        for selection in selections.values {
            loaded.formUnion(selection.loaded)
            expanded.formUnion(selection.expanded)
        }
    }

    private mutating func trim(to limit: Int, keeping incoming: String? = nil) throws {
        while selections.count > limit {
            let eligible = selections.filter { $0.key != incoming }
            guard let coldest = eligible.values.map(\.count).min() else { return }
            let tied = eligible.filter { $0.value.count == coldest }
            var sizes: [String: Int] = [:]
            if pressureTieBreak == .promptBytes, tied.count > 1 {
                for path in tied.keys {
                    sizes[path] = try measure(
                        .removingLoads([path]), language: weightLanguage,
                        stateBytes: sampledStateBytes
                    ).utf8Bytes
                }
            }
            guard
                let victim = tied.min(by: { first, second in
                    let a = (sizes[first.key, default: 0], first.value.lastUsed, first.key)
                    let b = (sizes[second.key, default: 0], second.value.lastUsed, second.key)
                    return a < b
                })
            else { return }
            releaseLoads([victim.key])
        }
    }

    /// Capture only already visible dynamic selections; execution never loads a node.
    public func hit(for action: ActionIdentifier) -> Hit? {
        let path = action.description
        guard maximumDynamicLoads != nil, loaded.contains(path), !resident.contains(path),
            view().loadedDeclarations.contains(where: { $0.path == action })
        else { return nil }
        let matches = selections.filter { $0.value.loaded.contains(path) }.mapValues(\.identity)
        guard !matches.isEmpty else { return nil }
        return Hit(path: path, selections: matches)
    }

    public mutating func recordHit(_ hit: Hit) {
        guard loaded.contains(hit.path) else { return }
        for (path, identity) in hit.selections where selections[path]?.identity == identity {
            selections[path]?.lastUsed = epoch
            selections[path]?.hits[epoch, default: 0] += 1
        }
    }

    /// Age recent references independently of any model or provider lifecycle.
    private mutating func advanceUsageWindow() {
        guard maximumDynamicLoads != nil else { return }
        epoch += 1
        for path in Array(selections.keys) {
            let hits = selections[path]?.hits.filter { epoch - $0.key < Self.usageWindow } ?? [:]
            selections[path]?.hits = hits
        }
    }

    /// Maintenance is part of publishing a new Actions context, never a caller policy switch.
    public mutating func publishContext() {
        advanceUsageWindow()
        evictIdleSelections()
    }

    private mutating func evictIdleSelections() {
        guard maximumDynamicLoads != nil else { return }
        let idle = selections.filter { epoch - $0.value.lastUsed >= Self.usageWindow }.keys
        guard !idle.isEmpty else { return }
        releaseLoads(idle)
    }

    public mutating func load(_ path: String) throws {
        let nodes = try route(path)
        guard !isResidentSelection(path) else { return }
        let contribution = footprint(nodes)
        if selections[path] == nil {
            var next = self
            next.selections[path] = contribution
            if let maximumDynamicLoads { try next.trim(to: maximumDynamicLoads, keeping: path) }
            self = next
        } else {
            // An explicit repeated load is a demand reference to an existing selection.
            if maximumDynamicLoads != nil {
                selections[path]?.lastUsed = epoch
                selections[path]?.hits[epoch, default: 0] += 1
            }
        }
        rebuildVisibility()
    }

    public mutating func unload(_ path: String, recursive: Bool = false) throws {
        let nodes = try route(path)
        if selections[path] == nil {
            guard !resident.contains(path), let parent = nodes.dropLast().last,
                let name = path.split(separator: ".").last,
                !parent.requiredChildren.contains(String(name))
            else { throw CapabilityTreeError.requiredNode(path) }
        }
        if recursive {
            let prefix = path + "."
            releaseLoads(selections.keys.filter { $0 == path || $0.hasPrefix(prefix) })
        } else {
            releaseLoads([path])
        }
    }

    /// Release only these dynamic selections on a copy, preserving other sources of visibility.
    func releasingLoads(_ paths: [String]) throws -> Self {
        let unique = Set(paths)
        for path in unique.sorted() { _ = try route(path) }
        var remaining = self
        remaining.releaseLoads(unique)
        return remaining
    }

    private mutating func releaseLoads(_ paths: some Sequence<String>) {
        for path in paths { selections.removeValue(forKey: path) }
        rebuildVisibility()
    }

    public func view(language: String = "en", translations: [String: ActionTranslation] = [:]) -> View {
        func project(_ node: ActionCapabilityNode) -> View {
            let visible = loaded.contains(node.path)
            let expose = expanded.contains(node.path) || (visible && node.leafKind != nil)
            let actions: [ActionDeclaration] =
                expose
                ? node.actions.map { action in
                    let declaration =
                        node.path.isEmpty
                            && root.mountControls.contains(where: { $0.declaration.path == action.path })
                        ? action.routed(.mounted) : action
                    let translation =
                        translations[action.path.description]
                        ?? root.actionTranslations[language]?[action.path.description]
                    return translation.map(declaration.localized) ?? declaration
                } : []
            return View(
                path: node.path, summary: node.localizedSummaries[language] ?? node.summary,
                description: expose ? (node.descriptions[language] ?? node.descriptions["en"]) : nil, expanded: expose,
                loaded: visible,
                actions: actions,
                states: expose
                    ? (node.states + (node.sessionState.map { [$0.bound(to: globalValues)] } ?? [])).map {
                        $0.localized(language)
                    } : [],
                instructions: expose ? (node.instructions[language] ?? node.instructions["en"]) : nil,
                leafKind: node.leafKind,
                children: visible ? node.children.filter { expose || loaded.contains($0.path) }.map(project) : [],
                actionCount: node.actionCount,
                stateCount: node.stateCount)
        }
        return project(root)
    }
}
