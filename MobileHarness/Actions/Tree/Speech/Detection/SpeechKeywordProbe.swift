import Foundation
import FunctionContracts
import ModelKit
import OSLog

/// One candidate feeds one bounded worker. Saturation retires the candidate instead of delaying ASR.
package struct SpeechKeywordProbe {
    private static let log = Logger(subsystem: "dev.mobileharness", category: "SpeechKeyword")

    package let id = UUID()
    package let generation: String
    package let onset: Duration
    package struct Hit: Sendable {
        package let result: KeywordSpottingMatch
        package let audioEnd: Duration
    }
    package var match: Hit?
    package var delivered = false
    private struct Packet: Sendable {
        let samples: [Float]
        let capturedAt: Duration
    }
    private let input: AsyncStream<Packet>.Continuation
    private let worker: Task<Void, Never>

    package init(
        capability: any KeywordSpottingCapability, generation: String, onset: Duration, keywords: [SpeechKeyword],
        onMatch: @escaping @Sendable (UUID, Hit) async -> Void
    ) {
        self.generation = generation
        self.onset = onset
        let stream = AsyncStream.makeStream(of: Packet.self, bufferingPolicy: .bufferingOldest(8))
        input = stream.continuation
        let id = id
        worker = Task(priority: .userInitiated) {
            defer { stream.continuation.finish() }
            do {
                guard let session = try await capability.openKeywords(keywords) else {
                    return
                }
                do {
                    var tail: [Float] = []
                    for await packet in stream.stream {
                        let samples = packet.samples
                        try Task.checkCancellation()
                        tail = Array((tail + samples).suffix(2560))
                        if let result = try await session.accept(samples) {
                            if Self.hasSilentTail(tail), !Task.isCancelled {
                                await onMatch(
                                    id,
                                    Hit(
                                        result: result,
                                        audioEnd: packet.capturedAt + .nanoseconds(samples.count * 62_500)))
                            } else if !Task.isCancelled {
                                Self.log.debug("Keyword hit rejected by the silent tail gate")
                            }
                            break
                        }
                    }
                } catch {
                    await session.cancel()
                    throw error
                }
                await session.cancel()
            } catch is CancellationError {
            } catch {
                Self.log.error("Keyword probe unavailable: \(String(describing: error), privacy: .public)")
            }
        }
    }

    package func submit(_ samples: [Float], capturedAt: Duration) -> Bool {
        switch input.yield(Packet(samples: samples, capturedAt: capturedAt)) {
        case .enqueued, .terminated: return true
        case .dropped:
            Self.log.notice("Keyword probe queue full; deferring to the ASR transcript")
            return false
        @unknown default: return false
        }
    }

    package func finished() async { await worker.value }

    package func cancel() {
        worker.cancel()
        input.finish()
    }

    package static func hasSilentTail(_ tail: [Float]) -> Bool {
        guard tail.count == 2560 else { return false }
        return stride(from: 0, to: tail.count, by: 160).allSatisfy { start in
            let energy = tail[start..<(start + 160)].reduce(Float(0)) { $0 + $1 * $1 }
            return energy < 160 * 0.006 * 0.006
        }
    }
}

/// One capture generation owns the stream. Enrollment uses a separate, bounded recording.
package struct SpeechAcousticSession: Sendable {
    private let stream: any SpeechAcousticStream

    package static func open(using provider: any KeywordSpottingCapability, keywords: [SpeechKeyword]) async throws
        -> Self?
    {
        guard let stream = try await provider.openAcousticStream(keywords: keywords) else { return nil }
        return Self(stream: stream)
    }

    package func encode(_ samples: [Float]) async throws -> SpeechAcousticPacket {
        try await stream.encode(samples)
    }

    package func cancel() async { await stream.cancel() }

    package static func features(_ pcm: [Float], using provider: (any KeywordSpottingCapability)?) async throws
        -> [[Float]]?
    {
        guard let provider, let session = try await open(using: provider, keywords: []) else { return nil }
        do {
            let padded = pcm + Array(repeating: Float.zero, count: 8000)
            var features: [[Float]] = []
            for offset in stride(from: 0, to: padded.count, by: 2048) {
                try Task.checkCancellation()
                let packet = try await session.encode(Array(padded[offset..<min(offset + 2048, padded.count)]))
                features += packet.frames
            }
            await session.cancel()
            return features
        } catch {
            await session.cancel()
            throw error
        }
    }
}

/// A diagnostic capture re-arms the sealed decoder on the next voiced packet after every hit.
package actor SpeechKeywordTest {
    package struct Observation: Sendable {
        package var audio: (samples: Int, rms: Float)?
        package var hit: (phrase: String, silentTail: Bool)?
    }

    private var session: any KeywordSpottingSession
    private let reopen: @Sendable () async throws -> any KeywordSpottingSession
    private let phrase: @Sendable (String) -> String?
    private var tail: [Float] = []
    private var finished = false
    private var sealed = false
    private var heardAudio = false
    private var quietSamples = 0
    private var receivedSamples = 0
    private var lastReportedSamples = 0
    private var peakRMS: Float = 0

    package static func open(
        using provider: (any KeywordSpottingCapability)?, keywords: [SpeechKeyword],
        phrase: @escaping @Sendable (String) -> String?
    ) async throws -> SpeechKeywordTest {
        let open: @Sendable () async throws -> any KeywordSpottingSession = {
            guard let session = try await provider?.openKeywords(keywords) else {
                throw AudioDetectionError.keywordModelNotReady
            }
            return session
        }
        return try await SpeechKeywordTest(session: open(), phrase: phrase, reopen: open)
    }

    init(
        session: any KeywordSpottingSession, phrase: @escaping @Sendable (String) -> String?,
        reopen: @escaping @Sendable () async throws -> any KeywordSpottingSession
    ) {
        self.session = session
        self.phrase = phrase
        self.reopen = reopen
    }

    package func accept(_ samples: [Float]) async throws -> Observation {
        guard !finished, !samples.isEmpty else { return Observation() }
        let rms = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
        var packet = samples
        if rms >= 0.006 {
            if sealed || (heardAudio && quietSamples >= 9600) {
                await session.cancel()
                try Task.checkCancellation()
                guard !finished else { return Observation() }
                let fresh = try await reopen()
                if finished || Task.isCancelled {
                    await fresh.cancel()
                    throw CancellationError()
                }
                session = fresh
                sealed = false
                tail = Array(tail.suffix(1600))
                packet = tail + samples
            }
            heardAudio = true
            quietSamples = 0
        } else {
            quietSamples = min(9600, quietSamples + samples.count)
        }
        tail = Array((tail + samples).suffix(2560))
        let label = sealed ? nil : try await session.accept(packet)?.label
        try Task.checkCancellation()
        guard !finished else { return Observation() }
        receivedSamples += samples.count
        peakRMS = max(peakRMS, rms)
        var observation = Observation()
        if receivedSamples - lastReportedSamples >= 1600 || label != nil {
            observation.audio = (receivedSamples, peakRMS)
            lastReportedSamples = receivedSamples
            peakRMS = 0
        }
        guard let label else { return observation }
        let silentTail = SpeechKeywordProbe.hasSilentTail(tail)
        sealed = true
        tail = []
        await session.cancel()
        observation.hit = (phrase(label) ?? label, silentTail)
        return observation
    }

    package func stop() async {
        guard !finished else { return }
        finished = true
        tail.removeAll()
        await session.cancel()
    }
}
