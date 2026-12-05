import AgentCore
import Foundation
import ModelKit
import OSLog
import StorageFiles
import UI

/// Acoustic vocabulary shared by production spotting and the Settings diagnostic.
struct SpeechKeywordLexicon: Codable, Sendable {
    private struct Entry: Codable, Sendable {
        let label: String
        let phrase: String
        let tokens: [String]
        let standalone: Bool

        var valid: Bool {
            (1...128).contains(label.utf8.count) && (1...128).contains(phrase.utf8.count)
                && (1...32).contains(tokens.count) && tokens.allSatisfy { (1...32).contains($0.utf8.count) }
        }
    }

    private let version: Int
    private var keywords: [Entry]
    private static let bundled = Result {
        let path = try AgentConfigurations.roleAsset("SpeechPerception", "ZipformerKeywords.json")
        return try decode(AgentConfigurations.data(path))
    }

    static func load() throws -> Self { try bundled.get() }

    static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.version == 1, (1...32).contains(value.keywords.count),
            Set(value.keywords.map(\.label)).count == value.keywords.count,
            value.keywords.allSatisfy(\.valid)
        else { throw AgentConfigurationError.invalidField("ZipformerKeywords.json") }
        return value
    }

    var phrases: [String] { keywords.map(\.phrase) }

    mutating func apply(_ input: InterruptionKeywordInput) throws {
        switch input {
        case .list: return
        case .delete(let phrase):
            guard let index = phrases.firstIndex(of: phrase) else { throw KeywordEditError.changed }
            keywords.remove(at: index)
        case .save(let previous, let raw):
            let phrase = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .precomposedStringWithCanonicalMapping
            guard !phrase.isEmpty, phrase.utf8.count <= 96 else { throw KeywordEditError.invalid }
            let index = previous.flatMap { phrases.firstIndex(of: $0) }
            guard previous == nil || index != nil else { throw KeywordEditError.changed }
            guard
                !keywords.enumerated().contains(where: {
                    $0.offset != index && $0.element.phrase.caseInsensitiveCompare(phrase) == .orderedSame
                })
            else { throw KeywordEditError.duplicate }
            guard index != nil || keywords.count < 32 else { throw KeywordEditError.full }
            let builtin = try Self.load().keywords.first { $0.phrase.caseInsensitiveCompare(phrase) == .orderedSame }
            let tokens = try builtin?.tokens ?? InterruptionPronunciation.tokens(for: phrase)
            guard !keywords.enumerated().contains(where: { $0.offset != index && $0.element.tokens == tokens })
            else { throw KeywordEditError.sameSound }
            let entry = Entry(
                label: builtin?.label ?? "custom-" + UUID().uuidString, phrase: phrase,
                tokens: tokens, standalone: builtin?.standalone ?? false)
            guard entry.valid else { throw KeywordEditError.invalid }
            if let index { keywords[index] = entry } else { keywords.append(entry) }
        }
    }

    func keywords(threshold: Float = SpeechKeyword.defaultThreshold) -> [SpeechKeyword] {
        keywords.map { .init(label: $0.label, tokens: $0.tokens, standalone: $0.standalone, threshold: threshold) }
    }

    func phrase(for label: String) -> String? {
        keywords.first { $0.label == label }?.phrase
    }
}

private enum KeywordEditError: LocalizedError {
    case changed, invalid, duplicate, full, pronunciation, sameSound
    var errorDescription: String? {
        switch self {
        case .sameSound: "Another keyword has the same pronunciation."
        case .changed: "The keyword list changed. Reopen the editor."
        case .invalid: "Enter a shorter keyword."
        case .duplicate: "This keyword already exists."
        case .full: "You can save up to 32 interruption keywords."
        case .pronunciation: "No pronunciation is available. Use Mandarin characters or English dictionary words."
        }
    }
}

actor InterruptionKeywordSettings {
    let store: any DocumentStore<SpeechKeywordLexicon>
    init(store: any DocumentStore<SpeechKeywordLexicon>) { self.store = store }
    func lexicon() async throws -> SpeechKeywordLexicon { try await store.load()?.value ?? SpeechKeywordLexicon.load() }

    func handle(_ command: InterruptionKeywordInput) async throws -> [String] {
        let snapshot = try await store.load()
        var value = try snapshot?.value ?? SpeechKeywordLexicon.load()
        if case .list = command { return value.phrases }
        try value.apply(command)
        _ = try await store.save(value, expecting: snapshot?.revision)
        return value.phrases
    }
}

/// Zipformer's bilingual vocabulary uses stressed ARPAbet and tone-marked Mandarin initials/finals.
private enum InterruptionPronunciation {
    private static let dictionary: Result<[Substring: Substring], any Error> = Result {
        let path = try AgentConfigurations.roleAsset("SpeechPerception", "cmudict.dict")
        let text = try String(contentsOf: AgentConfigurations.assetURL(path), encoding: .utf8)
        var entries: [Substring: Substring] = [:]
        for line in text.split(separator: "\n") {
            guard let space = line.firstIndex(of: " ") else { continue }
            let word = line[..<space]
            if !word.contains("(") { entries[word] = line[line.index(after: space)...].prefix { $0 != "#" } }
        }
        return entries
    }
    private static let symbols = Result {
        let path = try AgentConfigurations.roleAsset("SpeechPerception", "ZipformerSymbols.txt")
        let text = try String(decoding: AgentConfigurations.data(path), as: UTF8.self)
        return Set(text.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    static func tokens(for phrase: String) throws -> [String] {
        var result: [String] = []
        var run = ""
        var chinese = false
        func flush() throws {
            guard !run.isEmpty else { return }
            defer { run = "" }
            if chinese {
                guard let latin = run.applyingTransform(.mandarinToLatin, reverse: false) else {
                    throw KeywordEditError.pronunciation
                }
                for syllable in latin.precomposedStringWithCanonicalMapping.split(separator: " ") {
                    let initials = [
                        "zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r",
                        "z", "c", "s", "w", "y",
                    ]
                    if let initial = initials.first(where: { syllable.hasPrefix($0) && syllable.count > $0.count }) {
                        result.append(initial)
                        result.append(String(syllable.dropFirst(initial.count)))
                    } else {
                        result.append(String(syllable))
                    }
                }
            } else {
                guard let phones = try dictionary.get()[run.lowercased()[...]] else {
                    throw KeywordEditError.pronunciation
                }
                result += phones.split(separator: " ").map(String.init)
            }
        }
        for char in phrase {
            if char.isWhitespace {
                try flush()
                continue
            }
            let isHan = char.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
            guard isHan || char.isASCII && (char.isLetter || char == "'") else { throw KeywordEditError.pronunciation }
            if chinese != isHan {
                try flush()
                chinese = isHan
            }
            run.append(char)
        }
        try flush()
        guard try !result.isEmpty && Set(result).isSubset(of: symbols.get()) else {
            throw KeywordEditError.pronunciation
        }
        return result
    }
}

/// One candidate feeds one bounded worker. Saturation retires the candidate instead of delaying ASR.
struct SpeechKeywordProbe {
    private static let log = Logger(subsystem: "dev.mobileharness", category: "SpeechKeyword")

    let id = UUID()
    let generation: String
    let onset: Duration
    struct Hit: Sendable {
        let result: KeywordSpottingMatch
        let audioEnd: Duration
    }
    var match: Hit?
    var delivered = false
    private struct Packet: Sendable {
        let samples: [Float]
        let capturedAt: Duration
    }
    private let input: AsyncStream<Packet>.Continuation
    private let worker: Task<Void, Never>

    init(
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

    func submit(_ samples: [Float], capturedAt: Duration) -> Bool {
        switch input.yield(Packet(samples: samples, capturedAt: capturedAt)) {
        case .enqueued, .terminated: return true
        case .dropped:
            Self.log.notice("Keyword probe queue full; deferring to the ASR transcript")
            return false
        @unknown default: return false
        }
    }

    func finished() async { await worker.value }

    func cancel() {
        worker.cancel()
        input.finish()
    }

    static func hasSilentTail(_ tail: [Float]) -> Bool {
        guard tail.count == 2560 else { return false }
        return stride(from: 0, to: tail.count, by: 160).allSatisfy { start in
            let energy = tail[start..<(start + 160)].reduce(Float(0)) { $0 + $1 * $1 }
            return energy < 160 * 0.006 * 0.006
        }
    }
}

/// A diagnostic capture re-arms the sealed decoder on the next voiced packet after every hit.
actor SpeechKeywordTest {
    struct Observation: Sendable {
        var audio: (samples: Int, rms: Float)?
        var hit: (phrase: String, silentTail: Bool)?
    }

    private var session: any KeywordSpottingSession
    private let reopen: @Sendable () async throws -> any KeywordSpottingSession
    private let lexicon: SpeechKeywordLexicon
    private var tail: [Float] = []
    private var finished = false
    private var sealed = false
    private var heardAudio = false
    private var quietSamples = 0
    private var receivedSamples = 0
    private var lastReportedSamples = 0
    private var peakRMS: Float = 0

    init(
        session: any KeywordSpottingSession, lexicon: SpeechKeywordLexicon,
        reopen: @escaping @Sendable () async throws -> any KeywordSpottingSession
    ) {
        self.session = session
        self.lexicon = lexicon
        self.reopen = reopen
    }

    func accept(_ samples: [Float]) async throws -> Observation {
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
        observation.hit = (lexicon.phrase(for: label) ?? label, silentTail)
        return observation
    }

    func stop() async {
        guard !finished else { return }
        finished = true
        tail.removeAll()
        await session.cancel()
    }
}
