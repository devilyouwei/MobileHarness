import Actions
import AgentCore
import Foundation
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

    var vocabulary: SpeechVocabulary {
        SpeechVocabulary(
            entries: keywords.map {
                .init(label: $0.label, phrase: $0.phrase, tokens: $0.tokens, standalone: $0.standalone)
            })
    }
    func keywords(threshold: Float = SpeechVocabulary.defaultThreshold) -> [SpeechVocabulary.Keyword] {
        vocabulary.keywords(threshold: threshold)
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
