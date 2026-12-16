/// Publications age the frequency window. A separate sequence orders accesses within one publication.
struct NodeReplacement: Sendable {
    private static let window: UInt64 = 8
    private(set) var epoch: UInt64 = 0
    private var sequence: UInt64 = 0

    struct Access: Sendable {
        let epoch: UInt64
        let sequence: UInt64
    }

    struct Usage: Sendable {
        var last: Access
        private var hits: [UInt64: Int] = [:]
        var count: Int { hits.values.reduce(0, +) }

        init(last: Access) { self.last = last }

        mutating func touch(at access: Access, countUse: Bool) {
            last = access
            if countUse { hits[access.epoch, default: 0] += 1 }
        }

        mutating func expired(at epoch: UInt64) -> Bool {
            hits = hits.filter { epoch - $0.key < window }
            return epoch - last.epoch >= window
        }
    }

    mutating func access() -> Access {
        sequence += 1
        return Access(epoch: epoch, sequence: sequence)
    }

    mutating func advance() { epoch += 1 }

    /// Measure only frequency ties. The remaining size accounts for shared paths and the incoming Node.
    func victim(
        among usage: [String: Usage], keeping incoming: String?,
        policy: PromptSelection.PressureTieBreak, remainingBytes: (String) throws -> Int
    ) rethrows -> String? {
        let eligible = usage.filter { $0.key != incoming }
        guard let minimum = eligible.values.map({ $0.count }).min() else { return nil }
        let tied = eligible.filter { $0.value.count == minimum }
        var best: (Int, UInt64, String)?
        for (path, entry) in tied {
            let bytes = policy == .promptBytes && tied.count > 1 ? try remainingBytes(path) : 0
            let score = (bytes, entry.last.sequence, path)
            if let best, best <= score { continue }
            best = score
        }
        return best?.2
    }
}
