import Foundation
import Synchronization

/// One counter per voice run. Appending or consuming a frame never suspends inside its stream.
final class PCMBufferBudget: Sendable {
    private let limit: Int
    private let used = Mutex(0)

    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    var bytes: Int { used.withLock { $0 } }

    func reserve(_ count: Int) throws {
        try used.withLock { value in
            guard count <= limit - value else { throw AudioCacheError.capacityExceeded }
            value += count
        }
    }

    func release(_ count: Int) {
        used.withLock { $0 -= count }
    }
}

package enum AudioCacheError: Error, Equatable, Sendable {
    case capacityExceeded, missingAudio, invalidAudio, duplicate, closed, forbidden
}

/// Bounded PCM handoff with one waiting reader and no playback deadline.
actor AudioStream {
    let id: String
    private let maximumBytes: Int
    private let budget: PCMBufferBudget?
    private let report: SpeechFailureSink
    private var items: [SpeechPCMFrame] = []
    private var bytes = 0
    private var finished = false
    private var failure: (any Error)?
    private var reader: CheckedContinuation<SpeechPCMFrame?, Error>?

    init(
        id: String, maximumBytes: Int = 1_048_576, budget: PCMBufferBudget? = nil,
        report: @escaping SpeechFailureSink = { _, _, _ in }
    ) {
        precondition(maximumBytes > 0)
        self.id = id
        self.maximumBytes = maximumBytes
        self.budget = budget
        self.report = report
    }

    private var received = false
    var bufferedBytes: Int { bytes }
    var bufferedDuration: Double {
        items.reduce(0.0) { $0 + Double($1.data.count) / (4 * Double($1.format.sampleRate)) }
    }
    @discardableResult func append(_ frame: SpeechPCMFrame) throws -> Bool {
        do {
            try enqueue(frame)
            defer { received = true }
            return !received
        } catch {
            report("speech.audio.stream", "append", error)
            throw error
        }
    }

    func next() async throws -> SpeechPCMFrame? {
        do { return try await read() } catch {
            report("speech.audio.stream", "next", error)
            throw error
        }
    }

    private func enqueue(_ item: SpeechPCMFrame) throws {
        try check()
        guard !finished else { throw AudioCacheError.closed }
        let count = item.data.count
        guard count > 0, count <= maximumBytes - bytes, items.count < 2048 else {
            throw AudioCacheError.capacityExceeded
        }
        if let reader {
            self.reader = nil
            reader.resume(returning: item)
        } else {
            try budget?.reserve(count)
            items.append(item)
            bytes += count
        }
    }

    private func read() async throws -> SpeechPCMFrame? {
        try check()
        if !items.isEmpty {
            let item = items.removeFirst()
            bytes -= item.data.count
            budget?.release(item.data.count)
            return item
        }
        if finished { return nil }
        guard reader == nil else { throw AudioCacheError.duplicate }
        return try await withTaskCancellationHandler {
            try check()
            return try await withCheckedThrowingContinuation { reader = $0 }
        } onCancel: {
            Task { await self.fail(CancellationError()) }
        }
    }

    func finish() {
        guard failure == nil else { return }
        finished = true
        let pending = reader
        reader = nil
        pending?.resume(returning: nil)
    }

    func cancel() { fail(CancellationError()) }

    func retire() { close(AudioCacheError.missingAudio) }

    func fail(_ error: any Error) {
        guard failure == nil else { return }
        report("speech.audio.stream", "fail", error)
        close(error)
    }

    private func close(_ error: any Error) {
        guard failure == nil else { return }
        failure = error
        budget?.release(bytes)
        items.removeAll()
        bytes = 0
        let reading = reader
        reader = nil
        reading?.resume(throwing: error)
    }

    private func check() throws {
        try Task.checkCancellation()
        if let failure { throw failure }
    }
}
