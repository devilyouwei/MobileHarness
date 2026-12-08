import Foundation
import FunctionContracts

/// One Agent session's prompt selection over the installed Actions directory: resident startup content, explicit
/// dynamic selections, usage counts, a bounded usage window and capacity eviction. Actions never sees this state.
struct AgentPromptSelection: Sendable {
    enum PressureTieBreak: String, Decodable, Sendable {
        case recency, promptBytes
    }

    enum SelectionError: Error, Equatable, Sendable {
        case invalidConfiguration(String)
    }

    /// Role configuration from the `actions` field of Agent.json.
    struct Configuration: Decodable, Equatable, Sendable {
        let startup: [String]
        let maximumDynamicLoads: Int
        let pressureTieBreak: PressureTieBreak

        init(
            startup: [String], maximumDynamicLoads: Int = AgentPromptSelection.defaultMaximumDynamicLoads,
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

        init(from decoder: any Decoder) throws {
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
                : AgentPromptSelection.defaultMaximumDynamicLoads
            guard startup.count <= 128, Set(startup).count == startup.count,
                startup.allSatisfy({ ActionIdentifier(path: $0) != nil })
            else { throw SelectionError.invalidConfiguration("actions.startup") }
            guard AgentPromptSelection.supportedDynamicLoads.contains(maximumDynamicLoads) else {
                throw SelectionError.invalidConfiguration("actions.maximumDynamicLoads")
            }
        }
    }

    /// Dynamic selections that presented one Action when the model used it.
    struct Credit: Sendable {
        fileprivate let path: String
        fileprivate let selections: [String: UUID]
    }

    static let defaultMaximumDynamicLoads = 8
    static let supportedDynamicLoads = 1...128
    private static let usageWindow: UInt64 = 8

    private struct DynamicSelection: Sendable {
        let identity = UUID()
        let footprint: ActionCapabilityFootprint
        var lastUsed: UInt64
        var hits: [UInt64: Int] = [:]
        var count: Int { hits.values.reduce(0, +) }
    }

    let configuration: Configuration
    private let directory: ActionCapabilityDirectory
    private let resident: ActionCapabilityFootprint
    private var selections: [String: DynamicSelection] = [:]
    private var epoch: UInt64 = 0
    /// Measurements for the promptBytes tie-break belong to one presentation language.
    var language: String {
        didSet { if language != oldValue { sampledStateBytes.removeAll() } }
    }
    var sampledStateBytes: [ActionIdentifier: Int] = [:]

    init(
        directory: ActionCapabilityDirectory, configuration: Configuration,
        restoring previous: AgentPromptSelection? = nil, language: String = "en"
    ) throws {
        guard Self.supportedDynamicLoads.contains(configuration.maximumDynamicLoads) else {
            throw SelectionError.invalidConfiguration("actions.maximumDynamicLoads")
        }
        self.directory = directory
        self.configuration = configuration
        self.language = language
        // Startup and required content form the base of every projection.
        resident = try directory.footprint(of: ActionCapabilitySelection(configuration.startup))
        guard let previous else { return }
        epoch = previous.epoch
        for (path, selection) in previous.selections {
            guard let footprint = try? directory.footprint(of: path), !isResidentSelection(path) else { continue }
            var restored = DynamicSelection(footprint: footprint, lastUsed: selection.lastUsed)
            restored.hits = selection.hits
            selections[path] = restored
        }
        try trim(to: configuration.maximumDynamicLoads)
    }

    /// Startup paths plus every dynamic selection, for projection by Actions.
    var selection: ActionCapabilitySelection {
        ActionCapabilitySelection(configuration.startup + selections.keys)
    }

    private var visibleNodes: Set<String> {
        selections.values.reduce(into: resident.visibleNodes) { $0.formUnion($1.footprint.visibleNodes) }
    }

    func view(globalState: [String: String]) throws -> ActionCapabilityView {
        try directory.project(selection, language: language, globalState: globalState)
    }

    // MARK: Commands

    mutating func load(_ path: String) throws {
        let footprint = try directory.footprint(of: path)
        guard !isResidentSelection(path) else { return }
        if selections[path] == nil {
            var next = self
            next.selections[path] = DynamicSelection(footprint: footprint, lastUsed: epoch)
            try next.trim(to: configuration.maximumDynamicLoads, keeping: path)
            self = next
        } else {
            // An explicit repeated load is a demand reference to an existing selection.
            selections[path]?.lastUsed = epoch
            selections[path]?.hits[epoch, default: 0] += 1
        }
    }

    mutating func unload(_ path: String, recursive: Bool = false) throws {
        _ = try directory.footprint(of: path)
        if selections[path] == nil {
            guard !resident.visibleNodes.contains(path), try !directory.isRequiredChild(path) else {
                throw ActionCapabilityError.requiredNode(path)
            }
        }
        let prefix = path + "."
        let released = recursive ? selections.keys.filter { $0 == path || $0.hasPrefix(prefix) } : [path]
        for path in released { selections.removeValue(forKey: path) }
    }

    // MARK: Usage

    /// Capture the dynamic selections presenting a model-used Action. Resident content is never credited.
    func credit(for action: ActionIdentifier) -> Credit? {
        let path = action.description
        guard !resident.visibleNodes.contains(path) else { return nil }
        let matches = selections.filter { $0.value.footprint.visibleNodes.contains(path) }.mapValues(\.identity)
        return matches.isEmpty ? nil : Credit(path: path, selections: matches)
    }

    /// Count one use in the current window. A replaced or released selection keeps no credit.
    mutating func record(_ credit: Credit) {
        guard visibleNodes.contains(credit.path) else { return }
        for (path, identity) in credit.selections where selections[path]?.identity == identity {
            selections[path]?.lastUsed = epoch
            selections[path]?.hits[epoch, default: 0] += 1
        }
    }

    /// Publishing a new context advances the usage window and releases selections idle for the whole window.
    mutating func publish() {
        epoch += 1
        let current = epoch
        for path in Array(selections.keys) {
            let hits = selections[path]?.hits.filter { current - $0.key < Self.usageWindow } ?? [:]
            selections[path]?.hits = hits
        }
        let idle = selections.filter { epoch - $0.value.lastUsed >= Self.usageWindow }.keys
        for path in idle { selections.removeValue(forKey: path) }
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
            selections.removeValue(forKey: victim.key)
        }
    }
}
