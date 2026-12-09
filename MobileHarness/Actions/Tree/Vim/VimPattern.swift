import Foundation

/// A compiled Vim pattern. `\zs` and `\ze` select a capture group as the effective match.
struct VimPattern: @unchecked Sendable {
    let source: String
    let expression: NSRegularExpression
    /// User-visible capture groups `\1`…`\9` map to these expression groups.
    let groups: [Int]

    init(_ source: String, ignoreCase: Bool = false, previousReplacement: String? = nil) throws {
        self.source = source
        var translator = VimPatternTranslator(source)
        translator.previousReplacement = previousReplacement ?? ""
        let translated = try translator.translate()
        var options: NSRegularExpression.Options = []
        if translated.ignoreCase ?? ignoreCase { options.insert(.caseInsensitive) }
        do {
            expression = try NSRegularExpression(pattern: translated.pattern, options: options)
        } catch {
            throw VimError.unsupportedPattern(source)
        }
        groups = translated.groups
    }

    struct Match {
        var range: Range<Int>
        var captures: [String?]
        var whole: String
    }

    /// Matches in one line, as Character offsets.
    func matches(in line: String) -> [Match] {
        let string = line as NSString
        let characters = Array(line)
        var utf16Offsets: [Int] = [0]
        utf16Offsets.reserveCapacity(characters.count + 1)
        for character in characters { utf16Offsets.append(utf16Offsets.last! + character.utf16.count) }
        func column(_ utf16: Int) -> Int {
            var low = 0
            var high = utf16Offsets.count - 1
            while low < high {
                let middle = (low + high) / 2
                if utf16Offsets[middle] < utf16 { low = middle + 1 } else { high = middle }
            }
            return low
        }
        var result: [Match] = []
        var lastEnd = -1
        for item in expression.matches(in: line, range: NSRange(location: 0, length: string.length)) {
            let selected = item.range
            guard selected.location != NSNotFound else { continue }
            let range = column(selected.location)..<column(selected.location + selected.length)
            if range.isEmpty && range.lowerBound == lastEnd { continue }
            lastEnd = range.upperBound
            let captures: [String?] = groups.map { index in
                let value = item.range(at: index)
                return value.location == NSNotFound ? nil : string.substring(with: value)
            }
            result.append(.init(range: range, captures: captures, whole: string.substring(with: selected)))
        }
        return result
    }
}

private struct VimPatternTranslator {
    enum Magic { case very, magic, noMagic, veryNoMagic }

    let characters: [Character]
    var index = 0
    var magic = Magic.magic
    var output = ""
    var ignoreCase: Bool?
    var groupCount = 0
    var userGroups: [Int] = []
    var zsOffset: Int?
    var zeOpen = false
    var atStart = true
    var previousReplacement = ""

    init(_ source: String) { characters = Array(source) }

    mutating func translate() throws -> (pattern: String, ignoreCase: Bool?, groups: [Int]) {
        while index < characters.count {
            let character = characters[index]
            index += 1
            if character == "\\" {
                guard index < characters.count else {
                    output += "\\\\"
                    break
                }
                let next = characters[index]
                index += 1
                try escaped(next)
            } else {
                try plain(character)
            }
        }
        if zeOpen { output += ")" }
        if let zsOffset {
            // \zs consumes its prefix without including it: a bounded lookbehind keeps group numbers stable.
            let bytes = Array(output.utf8)
            output =
                "(?<=" + Self.bounded(String(decoding: bytes[..<zsOffset], as: UTF8.self)) + ")"
                + String(decoding: bytes[zsOffset...], as: UTF8.self)
        }
        return (output, ignoreCase, userGroups)
    }

    private var specialPlain: Set<Character> {
        switch magic {
        case .very: return ["(", ")", "|", "+", "?", "=", "{", "@", "<", ">", "%", ".", "*", "[", "~", "^", "$"]
        case .magic: return [".", "*", "[", "~", "^", "$"]
        case .noMagic: return ["^", "$"]
        case .veryNoMagic: return []
        }
    }

    private mutating func plain(_ character: Character) throws {
        if specialPlain.contains(character) {
            try special(character)
        } else {
            output += Self.literal(character)
            atStart = false
        }
    }

    private mutating func escaped(_ character: Character) throws {
        if "().|+?={@<>%*[~.".contains(character) || character == "^" || character == "$" {
            // A backslash toggles the special meaning of characters relative to the current magic level.
            if specialPlain.contains(character) {
                output += Self.literal(character)
                atStart = false
            } else {
                try special(character)
            }
            return
        }
        switch character {
        case "v": magic = .very
        case "m": magic = .magic
        case "M": magic = .noMagic
        case "V": magic = .veryNoMagic
        case "c": ignoreCase = true
        case "C": ignoreCase = ignoreCase == true ? true : false
        case "s": output += "[ \\t]"
        case "S": output += "[^ \\t]"
        case "d": output += "[0-9]"
        case "D": output += "[^0-9]"
        case "w": output += "[0-9A-Za-z_]"
        case "W": output += "[^0-9A-Za-z_]"
        case "a": output += "[A-Za-z]"
        case "A": output += "[^A-Za-z]"
        case "l": output += "[a-z]"
        case "L": output += "[^a-z]"
        case "u": output += "[A-Z]"
        case "U": output += "[^A-Z]"
        case "x": output += "[0-9A-Fa-f]"
        case "X": output += "[^0-9A-Fa-f]"
        case "o": output += "[0-7]"
        case "O": output += "[^0-7]"
        case "h": output += "[A-Za-z_]"
        case "H": output += "[^A-Za-z_]"
        case "k", "i", "f", "p": output += "[^\\s]"
        case "t": output += "\\t"
        case "e": output += "\\x{1B}"
        case "r": output += "\\r"
        case "\\": output += "\\\\"
        case "/": output += "/"
        case "?": output += "\\?"
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            let number = Int(String(character))!
            guard number <= userGroups.count else { throw VimError.unsupportedPattern(String(characters)) }
            output += "\\\(userGroups[number - 1])"
        case "z":
            guard index < characters.count, !zeOpen else { throw VimError.unsupportedPattern(String(characters)) }
            let next = characters[index]
            index += 1
            if next == "s", zsOffset == nil {
                zsOffset = output.utf8.count
            } else if next == "e" {
                output += "(?="
                zeOpen = true
            } else {
                throw VimError.unsupportedPattern(String(characters))
            }
            return
        case "n", "_":
            throw VimError.unsupportedPattern("Patterns cannot match line breaks: " + String(characters))
        default:
            output += Self.literal(character)
        }
        atStart = false
    }

    /// ICU lookbehind needs a bounded length.
    static func bounded(_ pattern: String) -> String {
        var result = ""
        var escaped = false
        var inClass = false
        for character in pattern {
            if escaped {
                result += "\\" + String(character)
                escaped = false
                continue
            }
            switch character {
            case "\\": escaped = true
            case "[":
                inClass = true
                result.append(character)
            case "]":
                inClass = false
                result.append(character)
            case "*" where !inClass: result += "{0,1000}"
            case "+" where !inClass: result += "{1,1000}"
            default: result.append(character)
            }
        }
        return result
    }

    private mutating func special(_ character: Character) throws {
        switch character {
        case ".": output += "."
        case "*": output += "*"
        case "[":
            try collection()
            atStart = false
            return
        case "~": output += previousReplacement.map { Self.literal($0) }.joined()
        case "^": output += atStart ? "^" : "\\^"
        case "$":
            let atEnd =
                index >= characters.count
                || (index + 1 < characters.count && characters[index] == "\\"
                    && ["|", ")"].contains(characters[index + 1]))
                || (magic == .very && index < characters.count && ["|", ")"].contains(characters[index]))
            output += atEnd ? "$" : "\\$"
        case "+": output += "+"
        case "?", "=": output += "?"
        case "{": try brace()
        case "(":
            groupCount += 1
            userGroups.append(groupCount)
            output += "("
            atStart = true
            return
        case "%":
            guard index < characters.count, characters[index] == "(" else {
                throw VimError.unsupportedPattern(String(characters))
            }
            index += 1
            output += "(?:"
            atStart = true
            return
        case ")": output += ")"
        case "|":
            output += "|"
            atStart = true
            return
        case "<": output += "\\b(?=[0-9A-Za-z_])"
        case ">": output += "\\b(?<=[0-9A-Za-z_])"
        case "@": throw VimError.unsupportedPattern(String(characters))
        default: output += Self.literal(character)
        }
        atStart = false
    }

    private mutating func brace() throws {
        var body = ""
        while index < characters.count, characters[index] != "}" {
            body.append(characters[index])
            index += 1
        }
        guard index < characters.count else { throw VimError.unsupportedPattern(String(characters)) }
        index += 1
        if body.hasSuffix("\\") { body.removeLast() }
        let lazy = body.hasPrefix("-")
        if lazy { body.removeFirst() }
        let parts = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, parts.allSatisfy({ $0.isEmpty || Int($0) != nil }) else {
            throw VimError.unsupportedPattern(String(characters))
        }
        let quantifier: String
        if parts.count == 1 {
            quantifier = parts[0].isEmpty ? "*" : "{\(parts[0])}"
        } else {
            quantifier = "{\(parts[0].isEmpty ? "0" : parts[0]),\(parts[1])}"
        }
        output += quantifier + (lazy ? "?" : "")
    }

    private mutating func collection() throws {
        var body = "["
        var position = index
        if position < characters.count, characters[position] == "^" {
            body += "^"
            position += 1
        }
        if position < characters.count, characters[position] == "]" {
            body += "\\]"
            position += 1
        }
        while position < characters.count, characters[position] != "]" {
            let character = characters[position]
            if character == "[", position + 1 < characters.count, characters[position + 1] == ":" {
                guard
                    let close = characters[position...].indices.first(where: {
                        characters[$0] == "]" && $0 > position + 2 && characters[$0 - 1] == ":"
                    })
                else { break }
                body += String(characters[position...close])
                position = close + 1
                continue
            }
            if character == "\\", position + 1 < characters.count {
                let next = characters[position + 1]
                switch next {
                case "e": body += "\\x{1B}"
                case "t": body += "\\t"
                case "r": body += "\\r"
                case "n": throw VimError.unsupportedPattern(String(characters))
                case "\\", "]", "^", "-": body += "\\" + String(next)
                default: body += "\\\\" + Self.literal(next)
                }
                position += 2
                continue
            }
            body +=
                character == "[" || character == "&" || character == "~" ? "\\" + String(character) : String(character)
            position += 1
        }
        guard position < characters.count else {
            // An unterminated collection is a literal bracket in Vim.
            output += "\\["
            return
        }
        index = position + 1
        output += body + "]"
    }

    static func literal(_ character: Character) -> String {
        "\\^$.|?*+()[]{}/".contains(character) ? "\\" + String(character) : String(character)
    }
}

extension VimPattern {
    /// Expand a Vim substitute replacement for one match.
    static func expand(_ replacement: String, match: Match, previous: String?) -> String {
        enum CaseMode { case none, upper, lower }
        var result = ""
        var once: CaseMode = .none
        var mode: CaseMode = .none
        func append(_ text: String) {
            for character in text {
                var value = String(character)
                if once != .none {
                    value = once == .upper ? value.uppercased() : value.lowercased()
                    once = .none
                } else if mode != .none {
                    value = mode == .upper ? value.uppercased() : value.lowercased()
                }
                result += value
            }
        }
        let characters = Array(replacement)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            index += 1
            if character == "&" {
                append(match.whole)
            } else if character == "~" {
                append(previous ?? "")
            } else if character == "\\", index < characters.count {
                let next = characters[index]
                index += 1
                switch next {
                case "0": append(match.whole)
                case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                    let number = Int(String(next))!
                    if number <= match.captures.count { append(match.captures[number - 1] ?? "") }
                case "n", "r": result += "\n"
                case "t": result += "\t"
                case "u": once = .upper
                case "l": once = .lower
                case "U": mode = .upper
                case "L": mode = .lower
                case "e", "E": mode = .none
                default: append(String(next))
                }
            } else {
                append(String(character))
            }
        }
        return result
    }

    /// Replace `~` with the previous replacement string, as Vim does before storing it.
    static func resolvingTilde(_ replacement: String, previous: String?) -> String {
        var result = ""
        var escaped = false
        for character in replacement {
            if escaped {
                result += "\\" + String(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "~" {
                result += previous ?? ""
            } else {
                result.append(character)
            }
        }
        if escaped { result += "\\" }
        return result
    }
}
