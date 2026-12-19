import Foundation
import FunctionContracts

/// A Channel of the scheduling tree: one root per registered host or leased owner, then shared business Node prefixes.
enum ChannelID: Hashable {
    case root(ExecutionSource)
    case node(String)

    /// Root first, then every dotted prefix of the Node path. An empty Node path stays on the root.
    static func path(from source: ExecutionSource, to nodePath: String) -> [ChannelID] {
        [.root(source)] + businessPrefixes(of: nodePath).map(ChannelID.node)
    }

    static func businessPrefixes(of nodePath: String) -> [String] {
        var prefixes: [String] = []
        for part in nodePath.split(separator: ".") {
            prefixes.append(prefixes.last.map { $0 + "." + part } ?? String(part))
        }
        return prefixes
    }

    var businessName: String? {
        if case .node(let name) = self { return name }
        return nil
    }

    var depth: Int {
        switch self {
        case .root: 0
        case .node(let name): name.split(separator: ".").count
        }
    }
}

/// Channel FIFOs, forwarding and per-prefix capacity. Lexical readiness is supplied by the caller at each drain.
struct ChannelTree {
    enum Readiness {
        /// The destination may run the phase now.
        case ready
        /// Lexically blocked: later phases of the same source stay behind it, other sources may pass.
        case waiting
        /// Admission is closed: nothing behind the phase leaves the Channel.
        case stalled
    }

    private struct Channel {
        var queue: [ScheduledPhase] = []
        var running: UUID?
        /// Phases that left this Channel for a descendant and have not finished.
        var forwarded: Set<UUID> = []
        var isIdle: Bool { queue.isEmpty && running == nil && forwarded.isEmpty }
    }

    private var channels: [ChannelID: Channel] = [:]
    /// Admitted phases per business prefix: transit is released at forwarding, the destination at settlement.
    private var reserved: [String: Int] = [:]
    /// Admissions whose preparation is still in flight.
    private var preparing: [String: Int] = [:]

    var liveBusinessChannels: Set<String> {
        Set(reserved.keys).union(channels.keys.compactMap(\.businessName))
    }

    var queuedPhases: [ScheduledPhase] { channels.values.flatMap(\.queue) }

    func pending(atRoot source: ExecutionSource) -> Int {
        channels[.root(source)]?.queue.count ?? 0
    }

    // MARK: Capacity

    /// Fails with the deepest saturated prefix, which names the requested destination when possible.
    func checkCapacity(for nodePath: String, perChannel capacity: Int, channels maximum: Int) throws {
        let prefixes = ChannelID.businessPrefixes(of: nodePath)
        guard liveBusinessChannels.union(preparing.keys).union(prefixes).count <= maximum else {
            throw ActionSchedulingError.channelCountExceeded
        }
        for name in prefixes.reversed()
        where reserved[name, default: 0] + preparing[name, default: 0] >= capacity {
            throw ActionSchedulingError.channelCapacityExceeded(name)
        }
    }

    mutating func beginPreparation(for nodePath: String) {
        for name in ChannelID.businessPrefixes(of: nodePath) { preparing[name, default: 0] += 1 }
    }

    mutating func endPreparation(for nodePath: String) {
        for name in ChannelID.businessPrefixes(of: nodePath) { Self.decrement(&preparing, name) }
    }

    mutating func reserve(_ phase: ScheduledPhase) {
        for name in phase.route.path.compactMap(\.businessName) { reserved[name, default: 0] += 1 }
    }

    /// Returns the destination reservation retained by a finished single call or a finished pair.
    mutating func releaseDestination(of phase: ScheduledPhase) {
        if let name = phase.destination.businessName { Self.decrement(&reserved, name) }
    }

    /// Returns every reservation a never-routed phase still holds.
    mutating func releaseReservations(of phase: ScheduledPhase) {
        releaseReservations(of: phase, from: 0)
    }

    // MARK: Routing

    /// Phases enter their source root in emission order.
    mutating func submit(_ phase: ScheduledPhase) {
        channels[phase.route.path[0], default: Channel()].queue.append(phase)
    }

    /// Forwards and starts everything the current state allows; returns the phases now marked running.
    mutating func drain(readiness: (ScheduledPhase) -> Readiness) -> [ScheduledPhase] {
        var started: [ScheduledPhase] = []
        for id in channels.keys.sorted(by: { $0.depth < $1.depth }) {
            drain(id, readiness: readiness, into: &started)
        }
        return started
    }

    private mutating func drain(
        _ id: ChannelID, readiness: (ScheduledPhase) -> Readiness, into started: inout [ScheduledPhase]
    ) {
        guard var channel = channels[id], channel.running == nil else { return }
        var waitingSources: Set<ExecutionSource> = []
        var deferred: Set<ChannelID> = []
        var receivers: [ChannelID] = []
        var index = 0
        scan: while index < channel.queue.count {
            let phase = channel.queue[index]
            if waitingSources.contains(phase.route.source) {
                index += 1
                continue
            }
            // A blocked body or close must not reserve a shared descendant ahead of
            // the peer opening that can release it. Keep its ordering at the source.
            if case .root = id {
                if phase.boundary == .start && phase.destination == id && !deferred.isEmpty { break scan }
                if phase.destination != id {
                    let branch = phase.route.path[1]
                    if deferred.contains(branch) || readiness(phase) == .waiting {
                        deferred.insert(branch)
                        index += 1
                        continue
                    }
                }
            }
            guard phase.destination == id else {
                let child = phase.route.path[phase.route.path.firstIndex(of: id)! + 1]
                channel.queue.remove(at: index)
                channel.forwarded.insert(phase.id)
                if phase.reservesChannels, let name = id.businessName { Self.decrement(&reserved, name) }
                channels[child, default: Channel()].queue.append(phase)
                receivers.append(child)
                continue
            }
            switch readiness(phase) {
            case .waiting:
                waitingSources.insert(phase.route.source)
                index += 1
            case .stalled:
                break scan
            case .ready:
                if phase.boundary == .start && !channel.forwarded.isEmpty { break scan }
                channel.queue.remove(at: index)
                channel.running = phase.id
                started.append(phase)
                break scan
            }
        }
        channels[id] = channel
        for child in receivers { drain(child, readiness: readiness, into: &started) }
        prune(id)
    }

    /// Frees the destination and clears the forwarded marks on every ancestor.
    mutating func finish(_ phase: ScheduledPhase) {
        channels[phase.destination]?.running = nil
        for id in phase.route.path.dropLast() { channels[id]?.forwarded.remove(phase.id) }
        for id in phase.route.path { prune(id) }
    }

    /// Removes queued phases, returning their remaining reservations and forwarded marks.
    mutating func remove(where predicate: (ScheduledPhase) -> Bool) -> [ScheduledPhase] {
        var removed: [ScheduledPhase] = []
        for id in Array(channels.keys) {
            guard let queue = channels[id]?.queue, queue.contains(where: predicate) else { continue }
            channels[id]?.queue = queue.filter { !predicate($0) }
            for phase in queue where predicate(phase) {
                let position = phase.route.path.firstIndex(of: id)!
                for ancestor in phase.route.path[..<position] { channels[ancestor]?.forwarded.remove(phase.id) }
                releaseReservations(of: phase, from: position)
                removed.append(phase)
            }
        }
        for id in Array(channels.keys) { prune(id) }
        return removed.sorted { $0.sequence < $1.sequence }
    }

    private mutating func releaseReservations(of phase: ScheduledPhase, from position: Int) {
        guard phase.reservesChannels else { return }
        for name in phase.route.path[position...].compactMap(\.businessName) { Self.decrement(&reserved, name) }
    }

    private mutating func prune(_ id: ChannelID) {
        if channels[id]?.isIdle == true { channels[id] = nil }
    }

    private static func decrement(_ counts: inout [String: Int], _ name: String) {
        let remaining = counts[name, default: 0] - 1
        counts[name] = remaining > 0 ? remaining : nil
    }
}
