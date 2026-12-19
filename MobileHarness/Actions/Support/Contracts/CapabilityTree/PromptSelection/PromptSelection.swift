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
        guard !owner.isEmpty, (try? nodes.directory.action(at: action).hidden) == false else { return false }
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

/// Public, immutable State projection. Reading it never publishes a model request.
public struct PromptSummary: Sendable, Encodable, Equatable {
    public let configured: Bool
    public let startup: [String]
    public let loaded: [String]
    public let capacity: Int
    public let revision: UInt64

    fileprivate init(_ state: PromptStateCell.State?) {
        configured = state != nil
        startup = state?.selection.configuration.startup ?? []
        loaded = state?.selection.dynamicPaths ?? []
        capacity = state?.selection.configuration.maximumDynamicLoads ?? PromptSelection.defaultMaximumDynamicLoads
        revision = state?.revision ?? 0
    }
}

extension PromptSelection {
    fileprivate var dynamicPaths: [String] { nodes.selections.keys.sorted() }
}

extension StateField where Value == PromptSummary {
    package static var promptSelection: Self {
        Self(
            initial: { PromptSummary(nil) },
            projection: { domain, path in
                let cell = try domain.storage(path) { PromptStateCell() }
                return (
                    cell.changes,
                    { [weak cell] in
                        guard let cell else { throw NodeError.staleReference }
                        return cell.state.withLock { PromptSummary($0) }
                    }
                )
            })
    }
}

/// One cell per System.prompt field. Only the immutable summary crosses the State read boundary.
package final class PromptStateCell: Sendable {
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

    fileprivate let state = Mutex<State?>(nil)
    fileprivate let changes = ActionStateChanges()
    private let pending = Mutex(false)

    // Coalesce synchronous paging commits into one bounded wakeup for MainActor observers.
    private func notify() {
        guard
            pending.withLock({ queued in
                guard !queued else { return false }
                queued = true
                return true
            })
        else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending.withLock { $0 = false }
            changes.publish()
        }
    }

    package struct Access: Sendable {
        private let cell: PromptStateCell
        private let directory: ActionCapabilityDirectory
        package let credential: OwnerCredential?

        package init<N>(
            directory: ActionCapabilityDirectory, key: StateKey<N, PromptSummary>, credential: OwnerCredential?
        ) throws {
            self.directory = directory
            self.credential = credential
            if let credential {
                try credential.check(directory)
                let field = try directory.state(key.path)
                guard field.scope == .owner, field.declaration.hidden else { throw NodeError.unavailable }
                _ = try field.resolved(for: credential)
                cell = try credential.domain.storage(key.path) { throw NodeError.unavailable }
            } else {
                cell = PromptStateCell()
            }
        }

        package func withState<T>(_ body: (inout State?) throws -> T) throws -> T {
            var changed = false
            let result = try cell.state.withLock { state in
                try credential?.check(directory)
                var candidate = state
                let result = try body(&candidate)
                try credential?.check(directory)
                changed = state?.revision != candidate?.revision
                state = candidate
                return result
            }
            if changed { cell.notify() }
            return result
        }
    }
}
