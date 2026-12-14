import Foundation

/// A bound node in the host's installed capability directory. The root has the empty path.
/// Static assets stay in the app bundle. State readers retain the executing service.
public final class ActionCapabilityNode: Sendable {
    public enum LeafKind: Sendable { case action, state }

    public let path: String
    public let summary: String
    public let descriptions: [String: String]
    public let localizedSummaries: [String: String]
    let actionTranslations: [String: [String: ActionTranslation]]
    public let actions: [ActionDeclaration]
    public let events: [BoundNodeEvent]
    public let states: [BoundAppState]
    public let instructions: [String: String]
    public let children: [ActionCapabilityNode]
    /// Available declarations in this entire subtree, independent of any caller selection.
    public let actionCount: Int
    public let stateCount: Int
    /// A root State whose value the caller supplies at projection, such as GlobalState.
    public let globalStateProjection: ReadOnlyAppState<[String: String]>?
    public let requiredChildren: Set<String>

    public init(
        path: String, summary: String, localizedSummaries: [String: String] = [:], descriptions: [String: String] = [:],
        actions: [ActionDeclaration] = [], states: [BoundAppState] = [], events: [BoundNodeEvent] = [],
        instructions: [String: String] = [:], children: [ActionCapabilityNode] = [], requiredChildren: Set<String> = [],
        globalStateProjection: ReadOnlyAppState<[String: String]>? = nil,
        actionTranslations: [String: [String: ActionTranslation]] = [:]
    ) throws {
        let parts = path.split(separator: ".", omittingEmptySubsequences: false)
        guard path.isEmpty || parts.allSatisfy({ ActionIdentifier.validName(String($0), allowDots: false) }) else {
            throw ActionCapabilityError.invalidNode(path)
        }
        let prefix = path.isEmpty ? "" : path + "."
        let names = children.map { String($0.path.dropFirst(prefix.count)) }
        guard Set(names).count == names.count, requiredChildren.isSubset(of: Set(names)),
            zip(children, names).allSatisfy({
                $0.path == prefix + $1 && ActionIdentifier.validName($1, allowDots: false)
            })
        else { throw ActionCapabilityError.invalidNode(path) }
        guard globalStateProjection == nil || path.isEmpty,
            Set(actions.map(\.path)).count == actions.count,
            Set(states.map(\.declaration.path)).count == states.count
        else { throw ActionCapabilityError.invalidNode(path) }
        guard Set(events.map(\.path)).count == events.count, events.allSatisfy({ $0.path.nodePath == path })
        else { throw ActionCapabilityError.invalidNode(path) }
        for event in events { try event.validate() }
        self.events = events
        for action in actions { try action.validate() }
        for state in states {
            try state.declaration.validateDocumentation()
            for localized in state.translations.values { try localized.validateDocumentation() }
        }
        if let globalStateProjection {
            guard !states.contains(where: { $0.declaration.path == globalStateProjection.declaration.path }) else {
                throw ActionCapabilityError.invalidNode(path)
            }
            try globalStateProjection.declaration.validateDocumentation()
            for localized in globalStateProjection.translations.values { try localized.validateDocumentation() }
        }
        self.globalStateProjection = globalStateProjection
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
        stateCount = states.count + (globalStateProjection == nil ? 0 : 1) + children.reduce(0) { $0 + $1.stateCount }
        self.requiredChildren = requiredChildren
    }

    /// A business Action has a terminal directory entry at its canonical transport path.
    public convenience init(action: ActionDeclaration, instructions: [String: String] = [:]) throws {
        try action.validate()
        try self.init(
            path: action.path.description, summary: action.path.function, actions: [action],
            instructions: instructions)
    }

    /// Assemble canonical app.module.action leaves and State leaves in one directory.
    public static func modules(
        for app: String, actions: [ActionDeclaration], states: [BoundAppState], events: [BoundNodeEvent] = [],
        summaries: [String: String] = [:], localizedSummaries: [String: [String: String]] = [:],
        descriptions: [String: [String: String]] = [:],
        instructions: [String: [String: String]] = [:]
    ) throws -> [ActionCapabilityNode] {
        guard ActionIdentifier.validName(app, allowDots: false),
            actions.allSatisfy({ $0.path.domain == app }),
            states.allSatisfy({
                $0.declaration.path.domain == app && $0.declaration.path.isValid
            })
        else { throw ActionCapabilityError.invalidNode(app) }
        var children: [String: [ActionCapabilityNode]] = [:]
        var branches = Set<String>()
        func insert(_ leaf: ActionCapabilityNode, at identifier: ActionIdentifier) {
            let module = identifier.module.isEmpty ? app : app + "." + identifier.module
            children[module, default: []].append(leaf)
            var prefix = app
            for part in identifier.module.split(separator: ".") {
                prefix += "." + part
                branches.insert(prefix)
            }
        }
        let sources = Dictionary(grouping: events, by: { $0.path.nodePath })
        for event in events {
            try event.validate()
            guard event.path.domain == app else { throw ActionCapabilityError.invalidNode(app) }
            var prefix = app
            for part in event.path.module.split(separator: ".") {
                prefix += "." + part
                branches.insert(prefix)
            }
        }
        for action in actions {
            insert(
                try ActionCapabilityNode(action: action, instructions: instructions[action.path.description] ?? [:]),
                at: action.path)
        }
        for state in states {
            let id = state.declaration.path
            insert(
                try ActionCapabilityNode(
                    path: id.description, summary: id.function, states: [state],
                    instructions: instructions[id.description] ?? [:]), at: id)
        }
        // Descendants sort after their prefixes. Assemble each branch once, bottom up.
        for path in branches.sorted(by: >) {
            guard let dot = path.lastIndex(of: ".") else { throw ActionCapabilityError.invalidNode(path) }
            let module = String(path.dropFirst(app.count + 1))
            let node = try ActionCapabilityNode(
                path: path,
                summary: localizedSummaries[path]?["en"] ?? summaries[module]
                    ?? String(path[path.index(after: dot)...]),
                localizedSummaries: localizedSummaries[path] ?? [:], descriptions: descriptions[path] ?? [:],
                events: sources[path] ?? [], instructions: instructions[path] ?? [:],
                children: children.removeValue(forKey: path) ?? [])
            children[String(path[..<dot]), default: []].append(node)
        }
        return (children[app] ?? []).sorted { $0.path < $1.path }
    }

    /// An Action or State leaf exposes exactly one member at its own path.
    public var leafKind: LeafKind? {
        guard children.isEmpty else { return nil }
        if actions.first?.path.description == path { return .action }
        if states.first?.declaration.path.description == path { return .state }
        return nil
    }

    public func visit(_ body: (ActionCapabilityNode) throws -> Void) rethrows {
        try body(self)
        for child in children { try child.visit(body) }
    }
}

public enum ActionCapabilityError: Error, Equatable, Sendable {
    case promptCapacity
    case invalidNode(String)
    case unknownNode(String)
    case requiredNode(String)
}
