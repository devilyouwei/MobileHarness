import Foundation

typealias SpeechFailureSink = @Sendable (String, String, any Error) -> Void

/// One voice run owns a bounded set of single-checkout PCM streams.
actor AudioCache {
    struct Owner: Sendable, Equatable {
        let source: String
        let session: String
        let input: String
    }
    private struct Entry {
        let owner: Owner
        let audio: AudioStream
        let cancel: @Sendable () async -> Void
        var started = false
        var leased = false
    }
    private let capacity: Int
    private let audioBytes: Int
    private let report: SpeechFailureSink
    private var entries: [String: Entry] = [:]
    private var terminal: [(id: String, owner: Owner, error: any Error)] = []
    private var stopping: Task<Void, Never>?

    init(capacity: Int = 32, audioBytes: Int = 8_388_608, report: @escaping SpeechFailureSink = { _, _, _ in }) {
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

    func register(_ id: String, owner: Owner, cancel: @escaping @Sendable () async -> Void) throws {
        try checked("register") {
            guard entries[id] == nil, !terminal.contains(where: { $0.id == id }) else {
                throw AudioCacheError.duplicate
            }
            guard entries.count < capacity else { throw AudioCacheError.capacityExceeded }
            let audio = AudioStream(id: id, maximumBytes: audioBytes, report: report)
            entries[id] = Entry(owner: owner, audio: audio, cancel: cancel)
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

    func bufferedBytes() async -> Int {
        var total = 0
        for entry in entries.values { total += await entry.audio.bufferedBytes }
        return total
    }
    func begin(_ id: String) throws -> AudioStream {
        try checked("begin") {
            let entry = try lookup(id)
            guard !entry.started else { throw AudioCacheError.duplicate }
            entries[id]?.started = true
            return entry.audio
        }
    }

    func complete(_ id: String) async {
        guard let entry = entries[id], entry.started else { return }
        await entry.audio.finish()
    }

    func validate(_ id: String, owner: Owner) throws {
        _ = try checked("validate") { try lookup(id, owner: owner) }
    }

    func checkout(_ id: String, owner: Owner) throws -> AudioStream {
        try checked("checkout") {
            let entry = try lookup(id, owner: owner)
            guard !entry.leased else { throw AudioCacheError.duplicate }
            entries[id]?.leased = true
            return entry.audio
        }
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
        if terminal.count == 128 { terminal.removeFirst() }
        terminal.append((id, entry.owner, error ?? AudioCacheError.missingAudio))
        if let error { await entry.audio.fail(error) } else { await entry.audio.retire() }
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
