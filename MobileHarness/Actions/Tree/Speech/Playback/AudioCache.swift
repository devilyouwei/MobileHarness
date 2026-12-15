import Foundation

typealias SpeechFailureSink = @Sendable (String, String, any Error) -> Void

enum SpeechBufferLimits {
    static let jobs = 256
    static let streams = 64
    static let lookahead = 4
    static let streamBytes = 8 * 1024 * 1024
    static let bufferedBytes = 64 * 1024 * 1024
}

/// One voice run owns a bounded set of single-checkout PCM streams.
actor AudioCache {
    struct Owner: Sendable, Equatable {
        let source: String
        let session: String
        let input: String
    }
    private struct Entry {
        let owner: Owner
        var audio: AudioStream?
        let demand: @Sendable () async -> Void
        let cancel: @Sendable () async -> Void
        var started = false
        var leased = false
    }
    private let capacity: Int
    private let audioBytes: Int
    private let budget: PCMBufferBudget
    private var streams = 0
    private let report: SpeechFailureSink
    private var entries: [String: Entry] = [:]
    private var terminal: [(id: String, owner: Owner, error: any Error)] = []
    private var stopping: Task<Void, Never>?

    init(
        capacity: Int = SpeechBufferLimits.jobs, audioBytes: Int = SpeechBufferLimits.streamBytes,
        totalBytes: Int = SpeechBufferLimits.bufferedBytes, report: @escaping SpeechFailureSink = { _, _, _ in }
    ) {
        self.budget = PCMBufferBudget(limit: totalBytes)
        precondition(capacity > 0 && audioBytes > 0)
        self.capacity = capacity
        self.audioBytes = audioBytes
        self.report = report
    }

    private func checked<T>(_ operation: String, _ body: () throws -> T) throws -> T {
        do {
            guard stopping == nil else { throw AudioCacheError.closed }
            return try body()
        } catch {
            report("speech.audio", operation, error)
            throw error
        }
    }

    func register(
        _ id: String, owner: Owner, demand: @escaping @Sendable () async -> Void = {},
        cancel: @escaping @Sendable () async -> Void
    ) throws {
        try checked("register") {
            guard entries[id] == nil, !terminal.contains(where: { $0.id == id }) else {
                throw AudioCacheError.duplicate
            }
            guard entries.count < capacity else { throw AudioCacheError.capacityExceeded }
            entries[id] = Entry(owner: owner, demand: demand, cancel: cancel)
        }
    }

    private func lookup(_ id: String, owner: Owner? = nil) throws -> Entry {
        if let entry = entries[id] {
            guard owner == nil || owner == entry.owner else { throw AudioCacheError.forbidden }
            return entry
        }
        guard let result = terminal.first(where: { $0.id == id }) else { throw AudioCacheError.missingAudio }
        guard owner == nil || owner == result.owner else { throw AudioCacheError.forbidden }
        throw result.error
    }

    func bufferedBytes() -> Int { budget.bytes }

    private func materialize(_ id: String, entry: Entry) throws -> AudioStream {
        if let audio = entry.audio { return audio }
        guard streams < SpeechBufferLimits.streams else { throw AudioCacheError.capacityExceeded }
        let audio = AudioStream(id: id, maximumBytes: audioBytes, budget: budget, report: report)
        entries[id]?.audio = audio
        streams += 1
        return audio
    }

    func begin(_ id: String) throws -> AudioStream {
        try checked("begin") {
            let entry = try lookup(id)
            guard !entry.started else { throw AudioCacheError.duplicate }
            let audio = try materialize(id, entry: entry)
            entries[id]?.started = true
            return audio
        }
    }

    func complete(_ id: String) async {
        guard let entry = entries[id], entry.started else { return }
        await entry.audio?.finish()
    }

    func validate(_ id: String, owner: Owner) throws {
        _ = try checked("validate") { try lookup(id, owner: owner) }
    }

    func checkout(_ id: String, owner: Owner) async throws -> AudioStream {
        let (audio, entry) = try checked("checkout") {
            let entry = try lookup(id, owner: owner)
            guard !entry.leased else { throw AudioCacheError.duplicate }
            let audio = try materialize(id, entry: entry)
            entries[id]?.leased = true
            return (audio, entry)
        }
        if !entry.started { await entry.demand() }
        return audio
    }

    func release(_ id: String, owner: Owner) async throws {
        _ = try checked("release") { try lookup(id, owner: owner) }
        await retire(id, error: nil)
    }

    func cancel(_ id: String, owner: Owner) async throws {
        _ = try checked("cancel") { try lookup(id, owner: owner) }
        await retire(id, error: CancellationError())
    }

    func fail(_ id: String, error: any Error) async {
        await retire(id, error: error)
    }

    private func retire(_ id: String, error: (any Error)?) async {
        guard let entry = entries.removeValue(forKey: id) else { return }
        // Preserve the actual failure for a scheduled consumer that has not checked out yet.
        if terminal.count == SpeechBufferLimits.jobs { terminal.removeFirst() }
        terminal.append((id, entry.owner, error ?? AudioCacheError.missingAudio))
        if let audio = entry.audio {
            if let error { await audio.fail(error) } else { await audio.retire() }
            streams -= 1
        }
        await entry.cancel()
    }

    private func cancelMatching(_ matches: (Owner) -> Bool) async {
        let ids = entries.compactMap { matches($0.value.owner) ? $0.key : nil }
        for id in ids { await retire(id, error: CancellationError()) }
        terminal.removeAll { matches($0.owner) }
    }

    func cancel(owner: Owner) async { await cancelMatching { $0 == owner } }
    func cancel(sessionID: String) async { await cancelMatching { $0.session == sessionID } }

    func shutdown() async {
        if let stopping { return await stopping.value }
        let task = Task { await cancelMatching { _ in true } }
        stopping = task
        await task.value
    }
}
