import Foundation

/// One Agent session's prompt selection over the installed Actions directory: resident startup content, explicit
/// dynamic selections, usage counts, a bounded usage window and capacity eviction.
public struct PromptSelection: Sendable {
    public enum PressureTieBreak: String, Decodable, Sendable {
        case recency, promptBytes
    }

    public enum SelectionError: Error, Equatable, Sendable {
        case invalidConfiguration(String)
    }

    /// Role configuration from the `actions` field of Agent.json.
    public struct Configuration: Decodable, Equatable, Sendable {
        public let startup: [String]
        public let maximumDynamicLoads: Int
        public let pressureTieBreak: PressureTieBreak

        public init(
            startup: [String], maximumDynamicLoads: Int = PromptSelection.defaultMaximumDynamicLoads,
            pressureTieBreak: PressureTieBreak = .recency
        ) {
            self.startup = startup
            self.maximumDynamicLoads = maximumDynamicLoads
            self.pressureTieBreak = pressureTieBreak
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
            else { throw SelectionError.invalidConfiguration("actions") }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            pressureTieBreak =
                values.contains(.pressureTieBreak)
                ? try values.decode(PressureTieBreak.self, forKey: .pressureTieBreak) : .recency
            startup = try values.decode([String].self, forKey: .startup)
            maximumDynamicLoads =
                values.contains(.maximumDynamicLoads)
                ? try values.decode(Int.self, forKey: .maximumDynamicLoads)
                : PromptSelection.defaultMaximumDynamicLoads
            guard startup.count <= 128, Set(startup).count == startup.count,
                startup.allSatisfy({ ActionIdentifier(path: $0) != nil })
            else { throw SelectionError.invalidConfiguration("actions.startup") }
            guard PromptSelection.supportedDynamicLoads.contains(maximumDynamicLoads) else {
                throw SelectionError.invalidConfiguration("actions.maximumDynamicLoads")
            }
        }
    }

    /// Dynamic selections that presented one Action when the model used it.
    package struct Credit: Sendable {
        fileprivate let path: String
        fileprivate let selections: [String: UUID]
    }

    public static let defaultMaximumDynamicLoads = 8
    package static let supportedDynamicLoads = 1...128
    private static let usageWindow: UInt64 = 8

    private struct DynamicSelection: Sendable {
        let identity = UUID()
        let footprint: ActionCapabilityFootprint
        var lastUsed: UInt64
        var hits: [UInt64: Int] = [:]
        var count: Int { hits.values.reduce(0, +) }
    }

    package let configuration: Configuration
    private let directory: ActionCapabilityDirectory
    private let resident: ActionCapabilityFootprint
    private var selections: [String: DynamicSelection] = [:]
    private var epoch: UInt64 = 0
    private var projection: ActionCapabilityFootprint
    private var references: [String: NodeRef] = [:]
    private var contributors: [String: [String: UUID]] = [:]
    private var expansionCounts: [String: Int] = [:]

    package func isLoaded(_ path: String) -> Bool {
        projection.expandedNodes.contains(path)
            || (projection.visibleNodes.contains(path) && (try? directory.node(at: path).leafKind) != nil)
    }

    package func reference(at path: String) throws -> NodeRef {
        guard let ref = references[path] else { throw ActionCapabilityError.unknownNode(path) }
        return ref
    }

    private mutating func insert(_ selection: DynamicSelection, at path: String) throws {
        for visible in selection.footprint.visibleNodes {
            contributors[visible, default: [:]][path] = selection.identity
            if projection.include(visible) {
                references[visible] = try directory.reference(at: visible)
            }
        }
        for expanded in selection.footprint.expandedNodes {
            expansionCounts[expanded, default: 0] += 1
            projection.expandedNodes.insert(expanded)
        }
        selections[path] = selection
    }

    private mutating func release(_ path: String) {
        guard let selection = selections.removeValue(forKey: path) else { return }
        for visible in selection.footprint.visibleNodes {
            contributors[visible]?[path] = nil
            if contributors[visible]?.isEmpty == true {
                contributors[visible] = nil
                if !resident.visibleNodes.contains(visible) {
                    projection.exclude(visible)
                    references[visible] = nil
                }
            }
        }
        for expanded in selection.footprint.expandedNodes {
            expansionCounts[expanded, default: 0] -= 1
            if expansionCounts[expanded] == 0 {
                expansionCounts[expanded] = nil
                if !resident.expandedNodes.contains(expanded) { projection.expandedNodes.remove(expanded) }
            }
        }
    }
    /// Measurements for the promptBytes tie-break belong to one presentation language.
    package var language: String {
        didSet { if language != oldValue { sampledStateBytes.removeAll() } }
    }
    package var sampledStateBytes: [ActionIdentifier: Int] = [:]

    package init(
        directory: ActionCapabilityDirectory, configuration: Configuration,
        restoring previous: PromptSelection? = nil, language: String = "en"
    ) throws {
        guard Self.supportedDynamicLoads.contains(configuration.maximumDynamicLoads) else {
            throw SelectionError.invalidConfiguration("actions.maximumDynamicLoads")
        }
        self.directory = directory
        self.configuration = configuration
        self.language = language
        // Startup and required content form the base of every projection.
        resident = try directory.footprint(of: ActionCapabilitySelection(configuration.startup))
        projection = resident
        for path in resident.visibleNodes { references[path] = try directory.reference(at: path) }
        guard let previous else { return }
        epoch = previous.epoch
        for (path, selection) in previous.selections {
            guard let footprint = try? directory.footprint(of: path), !isResidentSelection(path) else { continue }
            var restored = DynamicSelection(footprint: footprint, lastUsed: selection.lastUsed)
            restored.hits = selection.hits
            try insert(restored, at: path)
        }
        try trim(to: configuration.maximumDynamicLoads)
    }

    /// Startup paths plus every dynamic selection, for projection by Actions.
    package var selection: ActionCapabilitySelection {
        ActionCapabilitySelection(configuration.startup + selections.keys)
    }

    package func view(globalState: [String: String]) throws -> ActionCapabilityView {
        directory.project(footprint: projection, language: language, globalState: globalState)
    }

    // MARK: Commands

    package mutating func load(_ path: String) throws {
        guard !isResidentSelection(path) else { return }
        if selections[path] == nil {
            let footprint = try directory.footprint(of: path)
            var next = self
            try next.insert(DynamicSelection(footprint: footprint, lastUsed: epoch), at: path)
            try next.trim(to: configuration.maximumDynamicLoads, keeping: path)
            self = next
        } else {
            // An explicit repeated load is a demand reference to an existing selection.
            selections[path]?.lastUsed = epoch
            selections[path]?.hits[epoch, default: 0] += 1
        }
    }

    package mutating func unload(_ path: String, recursive: Bool = false) throws {
        if selections[path] == nil {
            guard !resident.visibleNodes.contains(path), try !directory.isRequiredChild(path) else {
                throw ActionCapabilityError.requiredNode(path)
            }
        }
        let prefix = path + "."
        let released = recursive ? selections.keys.filter { $0 == path || $0.hasPrefix(prefix) } : [path]
        for path in released { release(path) }
    }

    // MARK: Usage

    /// Capture the dynamic selections presenting a model-used Action. Resident content is never credited.
    package func credit(for action: ActionIdentifier) -> Credit? {
        let path = action.description
        guard !resident.visibleNodes.contains(path) else { return nil }
        let matches = contributors[path] ?? [:]
        return matches.isEmpty ? nil : Credit(path: path, selections: matches)
    }

    /// Count one use in the current window. A replaced or released selection keeps no credit.
    package mutating func record(_ credit: Credit) {
        guard projection.visibleNodes.contains(credit.path) else { return }
        for (path, identity) in credit.selections where selections[path]?.identity == identity {
            selections[path]?.lastUsed = epoch
            selections[path]?.hits[epoch, default: 0] += 1
        }
    }

    /// Publishing a new context advances the usage window and releases selections idle for the whole window.
    @discardableResult package mutating func publish() -> Bool {
        epoch += 1
        let current = epoch
        for path in Array(selections.keys) {
            let hits = selections[path]?.hits.filter { current - $0.key < Self.usageWindow } ?? [:]
            selections[path]?.hits = hits
        }
        let idle = selections.filter { epoch - $0.value.lastUsed >= Self.usageWindow }.keys
        for path in idle { release(path) }
        return !idle.isEmpty
    }

    // MARK: Private

    private func isResidentSelection(_ path: String) -> Bool {
        // A resident navigation ancestor may still be explicitly expanded.
        resident.expandedNodes.contains(path)
            || (resident.visibleNodes.contains(path) && (try? directory.node(at: path).leafKind) != nil)
    }

    private mutating func trim(to limit: Int, keeping incoming: String? = nil) throws {
        while selections.count > limit {
            let eligible = selections.filter { $0.key != incoming }
            guard let coldest = eligible.values.map(\.count).min() else { return }
            let tied = eligible.filter { $0.value.count == coldest }
            var sizes: [String: Int] = [:]
            if configuration.pressureTieBreak == .promptBytes, tied.count > 1 {
                let selection = self.selection
                for path in tied.keys {
                    sizes[path] = try directory.measure(
                        selection.removing([path]), language: language, sampledStateBytes: sampledStateBytes)
                }
            }
            guard
                let victim = tied.min(by: { first, second in
                    let a = (sizes[first.key, default: 0], first.value.lastUsed, first.key)
                    let b = (sizes[second.key, default: 0], second.value.lastUsed, second.key)
                    return a < b
                })
            else { return }
            release(victim.key)
        }
    }
}
