import Foundation

/// Only the selected paths own footprints. Overlapping contributions share one installed reference.
struct NodeResidency: Sendable {
    struct DynamicSelection: Sendable {
        let identity = UUID()
        let footprint: ActionCapabilityFootprint
        var usage: NodeReplacement.Usage
    }

    let directory: ActionCapabilityDirectory
    let resident: ActionCapabilityFootprint
    private(set) var selections: [String: DynamicSelection] = [:]
    private(set) var projection: ActionCapabilityFootprint
    private var references: [String: NodeRef] = [:]
    private(set) var contributors: [String: [String: UUID]] = [:]
    private var expansionCounts: [String: Int] = [:]

    init(directory: ActionCapabilityDirectory, startup: [String]) throws {
        self.directory = directory
        resident = try directory.footprint(of: ActionCapabilitySelection(startup))
        projection = resident
        for path in resident.visibleNodes { references[path] = try directory.reference(at: path) }
    }

    func isLoaded(_ path: String) -> Bool {
        projection.expandedNodes.contains(path)
            || (projection.visibleNodes.contains(path) && (try? directory.node(at: path).leafKind) != nil)
    }

    func reference(at path: String) throws -> NodeRef {
        guard let ref = references[path] else { throw ActionCapabilityError.unknownNode(path) }
        return ref
    }

    mutating func touch(_ path: String, at access: NodeReplacement.Access, countUse: Bool) {
        selections[path]?.usage.touch(at: access, countUse: countUse)
    }

    mutating func expire(at epoch: UInt64) -> [String] {
        Array(selections.keys).filter { selections[$0]?.usage.expired(at: epoch) == true }
    }

    mutating func insert(_ selection: DynamicSelection, at path: String) throws {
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

    mutating func release(_ path: String) {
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

    func isResidentSelection(_ path: String) -> Bool {
        // A resident navigation ancestor may still be explicitly expanded.
        resident.expandedNodes.contains(path)
            || (resident.visibleNodes.contains(path) && (try? directory.node(at: path).leafKind) != nil)
    }
}
