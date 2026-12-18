import Foundation
import Synchronization

/// Coordinates explicit commands and model access for one caller over the shared installation.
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

    package let configuration: Configuration
    private var nodes: NodeResidency
    private var replacement = NodeReplacement()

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
        self.configuration = configuration
        self.language = language
        nodes = try NodeResidency(directory: directory, startup: configuration.startup)
        guard let previous else { return }
        replacement = previous.replacement
        for (path, selection) in previous.nodes.selections {
            guard !nodes.isResidentSelection(path), let footprint = try? directory.footprint(of: path) else { continue }
            try nodes.insert(.init(footprint: footprint, usage: selection.usage), at: path)
        }
        try trim()
    }

    package var selection: ActionCapabilitySelection {
        ActionCapabilitySelection(configuration.startup + nodes.selections.keys)
    }

    package func isLoaded(_ path: String) -> Bool { nodes.isLoaded(path) }
    package func reference(at path: String) throws -> NodeRef { try nodes.reference(at: path) }

    package func view() throws -> ActionCapabilityView {
        nodes.directory.project(footprint: nodes.projection, language: language)
    }

    package mutating func load(_ path: String) throws {
        guard !nodes.isResidentSelection(path) else { return }
        if nodes.selections[path] != nil {
            nodes.touch(path, at: replacement.access(), countUse: true)
            return
        }
        let footprint = try nodes.directory.footprint(of: path)
        var next = self
        let usage = NodeReplacement.Usage(last: next.replacement.access())
        try next.nodes.insert(.init(footprint: footprint, usage: usage), at: path)
        try next.trim(keeping: path)
        self = next
    }

    package mutating func unload(_ path: String, recursive: Bool = false) throws {
        if nodes.selections[path] == nil {
            guard !nodes.resident.visibleNodes.contains(path), try !nodes.directory.isRequiredChild(path) else {
                throw ActionCapabilityError.requiredNode(path)
            }
        }
        let prefix = path + "."
        let released = recursive ? nodes.selections.keys.filter { $0 == path || $0.hasPrefix(prefix) } : [path]
        for path in released { nodes.release(path) }
    }

    /// Report a model reference independently of argument validation. Only a miss changes the projection.
    package mutating func access(_ action: ActionIdentifier) throws -> Bool {
        let owner = action.nodePath
        guard !owner.isEmpty, (try? nodes.directory.action(at: action)) != nil else { return false }
        guard nodes.isLoaded(owner) else {
            try load(owner)
            return true
        }
        guard !nodes.isResidentSelection(owner), let contributors = nodes.contributors[owner] else { return false }
        let access = replacement.access()
        for path in contributors.keys where nodes.selections[path]?.footprint.expandedNodes.contains(owner) == true {
            nodes.touch(path, at: access, countUse: false)
        }
        return false
    }

    package func credit(for action: ActionIdentifier) -> Credit? {
        let path = action.description
        guard !nodes.resident.visibleNodes.contains(path), let matches = nodes.contributors[path] else { return nil }
        return Credit(path: path, selections: matches)
    }

    package mutating func record(_ credit: Credit) {
        guard nodes.projection.visibleNodes.contains(credit.path) else { return }
        let access = replacement.access()
        for (path, identity) in credit.selections where nodes.selections[path]?.identity == identity {
            nodes.touch(path, at: access, countUse: true)
        }
    }

    @discardableResult package mutating func publish() -> Bool {
        replacement.advance()
        let expired = nodes.expire(at: replacement.epoch)
        for path in expired { nodes.release(path) }
        return !expired.isEmpty
    }

    private mutating func trim(keeping incoming: String? = nil) throws {
        while nodes.selections.count > configuration.maximumDynamicLoads {
            let victim = try replacement.victim(
                among: nodes.selections.mapValues(\.usage), keeping: incoming, policy: configuration.pressureTieBreak
            ) { path in
                try nodes.directory.measure(
                    selection.removing([path]), language: language, sampledStateBytes: sampledStateBytes)
            }
            guard let victim else { throw SelectionError.invalidConfiguration("actions.maximumDynamicLoads") }
            nodes.release(victim)
        }
    }
}

/// The registry retains only the selection and its paging metadata. Session handles and providers stay outside.
package final class PromptTreeStore: Sendable {
    package struct State: Sendable {
        package var selection: PromptSelection
        package let configurationID = UUID()
        package var generation = UUID()
        package var publicationID = UUID()
        package var publishingHandle: UUID?
        package var measurement: UUID?
        package var revision: UInt64

        package init(selection: PromptSelection, revision: UInt64) {
            self.selection = selection
            self.revision = revision
        }
    }

    private let state = Mutex<State?>(nil)

    /// Keep the raw store inside FunctionContracts. A retired grant cannot reach its replacement's selection.
    package struct Access: Sendable {
        private let store: PromptTreeStore
        private let directory: ActionCapabilityDirectory
        package let credential: OwnerCredential?

        package init(directory: ActionCapabilityDirectory, credential: OwnerCredential?) throws {
            self.directory = directory
            self.credential = credential
            store = try credential?.promptStore() ?? PromptTreeStore()
        }

        package func withState<T>(_ body: (inout State?) throws -> T) throws -> T {
            try store.state.withLock { state in
                try credential?.check(directory)
                var candidate = state
                let result = try body(&candidate)
                try credential?.check(directory)
                state = candidate
                return result
            }
        }
    }

    func discard() { state.withLock { $0 = nil } }
}
