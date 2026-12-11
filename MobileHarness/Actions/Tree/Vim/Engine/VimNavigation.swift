import Foundation

struct VimMotion {
    enum Kind { case exclusive, inclusive, linewise }
    var target: VimPosition
    var kind: Kind
    var jump = false
    var curswant: Int?
    var keepCurswant = false
    /// The `w` and `W` operator rule: a word at the end of a line ends the operated text.
    var wordMotion = false
}

/// An operator range. Characterwise ranges have an exclusive end; linewise ranges include `end.line`.
struct VimRange {
    var start: VimPosition
    var end: VimPosition
    var linewise: Bool
    var lastCharacter: VimPosition { .init(line: end.line, column: max(0, end.column - 1)) }
}

extension VimMachine {
    mutating func motion(_ key: VimKey, count: Int?, operatorPending: Bool) throws -> VimMotion {
        let n = count ?? 1
        let position = cursor
        switch key {
        case .character("h"), .left, .control("h"):
            return .init(target: .init(line: position.line, column: max(0, position.column - n)), kind: .exclusive)
        case .backspace:
            return .init(target: stepCharacters(-n, wrap: true), kind: .exclusive)
        case .character("l"), .right:
            let limit =
                operatorPending || inVisual ? buffer.length(position.line) : max(0, buffer.length(position.line) - 1)
            return .init(target: .init(line: position.line, column: min(limit, position.column + n)), kind: .exclusive)
        case .character(" "):
            return .init(target: stepCharacters(n, wrap: true), kind: .exclusive)
        case .character("j"), .down, .control("j"), .control("n"):
            let line = min(buffer.lineCount - 1, position.line + n)
            if line == position.line, !operatorPending, n > 0, position.line == buffer.lineCount - 1 {
                return .init(target: position, kind: .linewise, keepCurswant: true)
            }
            return .init(target: .init(line: line, column: wantedColumn(line)), kind: .linewise, keepCurswant: true)
        case .character("k"), .up, .control("p"):
            let line = max(0, position.line - n)
            return .init(target: .init(line: line, column: wantedColumn(line)), kind: .linewise, keepCurswant: true)
        case .character("+"), .enter, .control("m"):
            let line = min(buffer.lineCount - 1, position.line + n)
            return .init(target: .init(line: line, column: buffer.firstNonBlank(line)), kind: .linewise)
        case .character("-"):
            let line = max(0, position.line - n)
            return .init(target: .init(line: line, column: buffer.firstNonBlank(line)), kind: .linewise)
        case .character("_"):
            let line = min(buffer.lineCount - 1, position.line + n - 1)
            return .init(target: .init(line: line, column: buffer.firstNonBlank(line)), kind: .linewise)
        case .character("0"), .home:
            return .init(target: .init(line: position.line, column: 0), kind: .exclusive)
        case .character("^"):
            return .init(
                target: .init(line: position.line, column: buffer.firstNonBlank(position.line)), kind: .exclusive)
        case .character("$"), .end:
            let line = min(buffer.lineCount - 1, position.line + n - 1)
            return .init(
                target: .init(line: line, column: max(0, buffer.length(line) - (inVisual ? 0 : 1))), kind: .inclusive,
                curswant: Int.max)
        case .character("|"):
            return .init(
                target: .init(line: position.line, column: min(n - 1, max(0, buffer.length(position.line) - 1))),
                kind: .exclusive)
        case .character("w"), .character("W"):
            var target = position
            for _ in 0..<n { target = wordForward(target, big: key == .character("W"), stopAtEnd: operatorPending) }
            return .init(target: target, kind: .exclusive, wordMotion: operatorPending)
        case .character("b"), .character("B"):
            var target = position
            for _ in 0..<n { target = wordBackward(target, big: key == .character("B")) }
            return .init(target: target, kind: .exclusive)
        case .character("e"), .character("E"):
            var target = position
            for _ in 0..<n { target = wordEnd(target, big: key == .character("E")) }
            return .init(target: target, kind: .inclusive)
        case .character("f"), .character("F"), .character("t"), .character("T"):
            let character = try nextCharacter()
            let forward = key == .character("f") || key == .character("t")
            let till = key == .character("t") || key == .character("T")
            state.lastFind = .init(character: character, forward: forward, till: till)
            return try find(character, forward: forward, till: till, count: n, repeating: false)
        case .character(";"), .character(","):
            guard let last = state.lastFind else { throw VimError.motionFailed("no previous f, t, F or T") }
            let forward = key == .character(";") ? last.forward : !last.forward
            return try find(last.character, forward: forward, till: last.till, count: n, repeating: true)
        case .character("G"):
            let line = count.map { max(0, min(buffer.lineCount - 1, $0 - 1)) } ?? buffer.lineCount - 1
            return .init(target: .init(line: line, column: buffer.firstNonBlank(line)), kind: .linewise, jump: true)
        case .character("H"), .character("L"), .character("M"):
            let bottom = min(buffer.lineCount - 1, window.top + viewportHeight - 1)
            let line: Int
            switch key {
            case .character("H"): line = min(bottom, window.top + n - 1)
            case .character("L"): line = max(window.top, bottom - n + 1)
            default: line = (window.top + bottom) / 2
            }
            return .init(target: .init(line: line, column: buffer.firstNonBlank(line)), kind: .linewise, jump: true)
        case .character("%"):
            if let count {
                guard count <= 100 else { throw VimError.motionFailed("count above 100%") }
                let line = (count * buffer.lineCount + 99) / 100 - 1
                return .init(
                    target: .init(line: max(0, line), column: buffer.firstNonBlank(max(0, line))), kind: .linewise,
                    jump: true)
            }
            return .init(target: try matchingBracket(), kind: .inclusive, jump: true)
        case .character("{"), .character("}"):
            var target = position
            for _ in 0..<n { target = paragraph(from: target, forward: key == .character("}")) }
            return .init(target: target, kind: .exclusive, jump: true)
        case .character("("), .character(")"):
            throw VimError.unsupportedCommand("sentence motion", offset: index - 1)
        case .character("/"), .character("?"):
            let forward = key == .character("/")
            let line = try readCommandLine()
            return try searchMotion(line, forward: forward, count: n)
        case .character("n"), .character("N"):
            guard var search = state.lastSearch else { throw VimError.patternNotFound("no previous search") }
            if key == .character("N") { search.forward.toggle() }
            state.highlightSearch = true
            return try self.search(search, count: n)
        case .character("*"), .character("#"):
            return try starSearch(forward: key == .character("*"), whole: true, count: n)
        case .character("'"), .character("`"):
            let name = try nextCharacter()
            let target = try markPosition(name)
            if key == .character("'") {
                return .init(
                    target: .init(line: target.line, column: buffer.firstNonBlank(target.line)), kind: .linewise,
                    jump: true)
            }
            return .init(target: target, kind: .exclusive, jump: true)
        case .character("g"):
            let second = try nextCharacter()
            switch second {
            case "g":
                let line = max(0, min(buffer.lineCount - 1, (count ?? 1) - 1))
                return .init(target: .init(line: line, column: buffer.firstNonBlank(line)), kind: .linewise, jump: true)
            case "e", "E":
                var target = position
                for _ in 0..<n { target = wordEndBackward(target, big: second == "E") }
                return .init(target: target, kind: .inclusive)
            case "_":
                let line = min(buffer.lineCount - 1, position.line + n - 1)
                let characters = buffer.characters(line)
                let last = characters.lastIndex { !$0.vimIsBlank } ?? 0
                return .init(target: .init(line: line, column: last), kind: .inclusive)
            case "j": return try motion(.character("j"), count: count, operatorPending: operatorPending)
            case "k": return try motion(.character("k"), count: count, operatorPending: operatorPending)
            case "0": return try motion(.character("0"), count: count, operatorPending: operatorPending)
            case "$": return try motion(.character("$"), count: count, operatorPending: operatorPending)
            case "*", "#": return try starSearch(forward: second == "*", whole: false, count: n)
            case ";", ",":
                return try changeListMotion(second == ";" ? n : -n)
            default: throw VimError.unsupportedCommand("g" + String(second), offset: index - 2)
            }
        default:
            throw VimError.unsupportedCommand(key.notation, offset: index - 1)
        }
    }

    // MARK: Characters and words

    func stepCharacters(_ count: Int, wrap: Bool) -> VimPosition {
        var position = cursor
        for _ in 0..<abs(count) {
            if count > 0 {
                if position.column + 1 < buffer.length(position.line) {
                    position.column += 1
                } else if wrap, position.line + 1 < buffer.lineCount {
                    position = .init(line: position.line + 1, column: 0)
                }
            } else {
                if position.column > 0 {
                    position.column -= 1
                } else if wrap, position.line > 0 {
                    position = .init(line: position.line - 1, column: max(0, buffer.length(position.line - 1) - 1))
                }
            }
        }
        return position
    }

    func characterClass(_ position: VimPosition, big: Bool) -> VimCharacterClass? {
        guard let character = buffer.character(at: position) else { return nil }
        let value = character.vimClass
        return big && value != .blank ? .keyword : value
    }

    /// Advance one position; line ends yield `nil` class positions at column equal to length.
    func advance(_ position: VimPosition) -> VimPosition? {
        if position.column < buffer.length(position.line) - 1 {
            return .init(line: position.line, column: position.column + 1)
        }
        if position.line + 1 < buffer.lineCount { return .init(line: position.line + 1, column: 0) }
        return nil
    }

    func retreat(_ position: VimPosition) -> VimPosition? {
        if position.column > 0 {
            return .init(
                line: position.line, column: min(position.column - 1, max(0, buffer.length(position.line) - 1)))
        }
        if position.line > 0 {
            return .init(line: position.line - 1, column: max(0, buffer.length(position.line - 1) - 1))
        }
        return nil
    }

    func isEmptyLine(_ position: VimPosition) -> Bool { buffer.length(position.line) == 0 }

    func wordForward(_ start: VimPosition, big: Bool, stopAtEnd: Bool) -> VimPosition {
        var position = start
        let startClass = characterClass(position, big: big)
        // Skip the rest of the current word.
        if let startClass, startClass != .blank {
            while true {
                guard let next = advance(position) else {
                    return stopAtEnd ? .init(line: position.line, column: buffer.length(position.line)) : position
                }
                let crossed = next.line != position.line
                position = next
                if crossed || characterClass(position, big: big) != startClass { break }
            }
        } else if isEmptyLine(position) {
            guard let next = advance(position) else { return position }
            position = next
        }
        // Skip blanks; an empty line is a word.
        while true {
            if isEmptyLine(position) && position != start { return position }
            if let value = characterClass(position, big: big), value != .blank { return position }
            guard let next = advance(position) else {
                return stopAtEnd ? .init(line: position.line, column: buffer.length(position.line)) : position
            }
            position = next
        }
    }

    func wordBackward(_ start: VimPosition, big: Bool) -> VimPosition {
        guard var position = retreat(start) else { return start }
        while true {
            if isEmptyLine(position) { return position }
            if let value = characterClass(position, big: big), value != .blank { break }
            guard let previous = retreat(position) else { return position }
            position = previous
        }
        let value = characterClass(position, big: big)
        while position.column > 0 {
            let previous = VimPosition(line: position.line, column: position.column - 1)
            guard characterClass(previous, big: big) == value else { break }
            position = previous
        }
        return position
    }

    func wordEnd(_ start: VimPosition, big: Bool) -> VimPosition {
        guard var position = advance(start) else { return start }
        while characterClass(position, big: big) == .blank || isEmptyLine(position) {
            guard let next = advance(position) else { return position }
            position = next
        }
        let value = characterClass(position, big: big)
        while position.column + 1 < buffer.length(position.line) {
            let next = VimPosition(line: position.line, column: position.column + 1)
            guard characterClass(next, big: big) == value else { break }
            position = next
        }
        return position
    }

    func wordEndBackward(_ start: VimPosition, big: Bool) -> VimPosition {
        var position = start
        let value = characterClass(position, big: big)
        // Leave the current word.
        if let value, value != .blank {
            while let previous = retreat(position), previous.line == position.line,
                characterClass(previous, big: big) == value
            {
                position = previous
            }
        }
        guard var candidate = retreat(position) else { return .init(line: 0, column: 0) }
        while true {
            if isEmptyLine(candidate) { return candidate }
            if let kind = characterClass(candidate, big: big), kind != .blank { return candidate }
            guard let previous = retreat(candidate) else { return candidate }
            candidate = previous
        }
    }

    func find(_ character: Character, forward: Bool, till: Bool, count: Int, repeating: Bool) throws -> VimMotion {
        let characters = buffer.characters(cursor.line)
        var column = cursor.column
        var remaining = count
        var first = true
        while remaining > 0 {
            var probe = forward ? column + 1 : column - 1
            // Repeating a till search must move past the character already adjacent to the cursor.
            if first, till, repeating { probe = forward ? column + 2 : column - 2 }
            first = false
            var found: Int?
            while probe >= 0 && probe < characters.count {
                if characters[probe] == character {
                    found = probe
                    break
                }
                probe += forward ? 1 : -1
            }
            guard let found else { throw VimError.motionFailed("character not found: \(character)") }
            column = found
            remaining -= 1
        }
        if till { column += forward ? -1 : 1 }
        return .init(target: .init(line: cursor.line, column: column), kind: forward ? .inclusive : .exclusive)
    }

    func paragraph(from start: VimPosition, forward: Bool) -> VimPosition {
        var line = start.line
        if forward {
            while line < buffer.lineCount - 1, buffer.length(line) == 0 { line += 1 }
            while line < buffer.lineCount - 1 {
                line += 1
                if buffer.length(line) == 0 { return .init(line: line, column: 0) }
            }
            return .init(line: line, column: max(0, buffer.length(line) - 1))
        }
        while line > 0, buffer.length(line) == 0 { line -= 1 }
        while line > 0 {
            line -= 1
            if buffer.length(line) == 0 { return .init(line: line, column: 0) }
        }
        return .init(line: 0, column: 0)
    }

    func matchingBracket() throws -> VimPosition {
        let pairs: [Character: (Character, Bool)] = [
            "(": (")", true), "[": ("]", true), "{": ("}", true), ")": ("(", false), "]": ("[", false),
            "}": ("{", false),
        ]
        let characters = buffer.characters(cursor.line)
        guard let column = (cursor.column..<characters.count).first(where: { pairs[characters[$0]] != nil }) else {
            throw VimError.motionFailed("no bracket under or after the cursor")
        }
        let open = characters[column]
        let (close, forward) = pairs[open]!
        var depth = 0
        var position = VimPosition(line: cursor.line, column: column)
        while true {
            if let character = buffer.character(at: position) {
                if character == open { depth += 1 } else if character == close { depth -= 1 }
                if depth == 0 { return position }
            }
            guard let next = forward ? advance(position) : retreat(position) else {
                throw VimError.motionFailed("no matching bracket")
            }
            position = next
        }
    }

    func markPosition(_ name: Character) throws -> VimPosition {
        let key: Character = name == "`" ? "'" : name
        if key == "'", buffer.marks["'"] == nil { return .init(line: 0, column: 0) }
        guard let mark = buffer.marks[key], let position = buffer.resolve(mark) else {
            throw VimError.missingMark(String(name))
        }
        return position
    }

    mutating func changeListMotion(_ delta: Int) throws -> VimMotion {
        let changes = buffer.changes.compactMap { buffer.resolve($0) }
        guard !changes.isEmpty else { throw VimError.motionFailed("change list is empty") }
        let current = changes.lastIndex { $0.line == cursor.line } ?? changes.count
        let target = max(0, min(changes.count - 1, current + delta))
        return .init(target: changes[target], kind: .exclusive)
    }

    // MARK: Search

    mutating func searchCommand(_ forward: Bool, count: Int, operatorKey: Character?) throws {
        let line = try readCommandLine()
        let motion = try searchMotion(line, forward: forward, count: count)
        moveCursor(motion)
    }

    mutating func searchMotion(_ line: String, forward: Bool, count: Int) throws -> VimMotion {
        let delimiter: Character = forward ? "/" : "?"
        var pattern = ""
        var offset = ""
        var escaped = false
        var inOffset = false
        for character in line {
            if inOffset {
                offset.append(character)
            } else if escaped {
                pattern += character == delimiter ? String(character) : "\\" + String(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == delimiter {
                inOffset = true
            } else {
                pattern.append(character)
            }
        }
        if escaped { pattern += "\\" }
        if pattern.isEmpty {
            guard let last = state.lastSearch else { throw VimError.patternNotFound("no previous search") }
            pattern = last.pattern
        }
        let search = VimSearchState(pattern: pattern, forward: forward, offset: offset)
        state.lastSearch = search
        state.registers["/"] = .init(text: pattern, kind: .characterwise)
        state.highlightSearch = true
        return try self.search(search, count: count)
    }

    mutating func starSearch(forward: Bool, whole: Bool, count: Int) throws -> VimMotion {
        let characters = buffer.characters(cursor.line)
        var column = cursor.column
        while column < characters.count, !characters[column].vimIsKeyword { column += 1 }
        let keyword = column < characters.count
        if !keyword {
            column = cursor.column
            while column < characters.count, characters[column].vimIsBlank { column += 1 }
            guard column < characters.count else { throw VimError.patternNotFound("no word under the cursor") }
        }
        var start = column
        var end = column
        let matches: (Character) -> Bool = keyword ? { $0.vimIsKeyword } : { !$0.vimIsBlank && !$0.vimIsKeyword }
        while start > 0, matches(characters[start - 1]) { start -= 1 }
        while end + 1 < characters.count, matches(characters[end + 1]) { end += 1 }
        let word = String(characters[start...end])
        let escapedWord = word.map { "\\/.*$^~[]".contains($0) ? "\\" + String($0) : String($0) }.joined()
        let pattern = whole && keyword ? "\\<" + escapedWord + "\\>" : escapedWord
        cursor = .init(line: cursor.line, column: start)
        let search = VimSearchState(pattern: pattern, forward: forward, offset: "")
        state.lastSearch = search
        state.registers["/"] = .init(text: pattern, kind: .characterwise)
        state.highlightSearch = true
        return try self.search(search, count: count)
    }

    func compiled(_ pattern: String) throws -> VimPattern {
        try VimPattern(pattern, previousReplacement: state.lastReplacement)
    }

    mutating func search(_ search: VimSearchState, count: Int) throws -> VimMotion {
        let pattern = try compiled(search.pattern)
        let offset = Self.searchOffset(search.offset)
        var position = cursor
        var span: MatchSpan?
        var wrapped = false
        for _ in 0..<count {
            guard let (match, didWrap) = try findMatch(pattern, from: position, forward: search.forward) else {
                throw VimError.patternNotFound(search.pattern)
            }
            wrapped = wrapped || didWrap
            position = match.lowerBound
            span = match
        }
        state.searchWrapped = wrapped
        state.message =
            wrapped
            ? (search.forward ? "search hit BOTTOM, continuing at TOP" : "search hit TOP, continuing at BOTTOM") : nil
        guard let span else { throw VimError.patternNotFound(search.pattern) }
        var target = span.lowerBound
        var kind = VimMotion.Kind.exclusive
        switch offset.kind {
        case "e":
            target = span.upperBoundInclusive
            target.column += offset.amount
            kind = .inclusive
        case "s":
            target.column += offset.amount
            kind = offset.amount > 0 ? .inclusive : .exclusive
        case "l":
            let line = max(0, min(buffer.lineCount - 1, target.line + offset.amount))
            target = .init(line: line, column: 0)
            kind = .linewise
        default: break
        }
        target.column = max(0, min(target.column, max(0, buffer.length(target.line) - 1)))
        return .init(target: target, kind: kind, jump: true)
    }

    /// Parse a search offset: `e[+-N]`, `s[+-N]`/`b[+-N]` or a line offset `[+-]N`.
    static func searchOffset(_ text: String) -> (kind: Character?, amount: Int) {
        guard let first = text.first else { return (nil, 0) }
        var kind: Character = "l"
        var rest = Substring(text)
        if first == "e" || first == "s" || first == "b" {
            kind = first == "e" ? "e" : "s"
            rest = rest.dropFirst()
        }
        if rest.isEmpty { return (kind, 0) }
        let sign = rest.first == "-" ? -1 : 1
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        let amount = rest.isEmpty ? 1 : Int(rest) ?? 0
        return (kind, sign * amount)
    }

    struct MatchSpan {
        var lowerBound: VimPosition
        var upperBound: VimPosition
        var upperBoundInclusive: VimPosition {
            .init(line: upperBound.line, column: max(lowerBound.column, upperBound.column - 1))
        }
    }

    /// Next match strictly after (or before) `position`, wrapping around the buffer.
    func findMatch(_ pattern: VimPattern, from position: VimPosition, forward: Bool, including: Bool = false) throws
        -> (MatchSpan, Bool)?
    {
        let count = buffer.lineCount
        for step in 0...count {
            let line = forward ? (position.line + step) % count : ((position.line - step) % count + count) % count
            let wrapped = forward ? position.line + step >= count : position.line - step < 0
            let matches = pattern.matches(in: buffer.lines[line])
            let candidates: [VimPattern.Match]
            if step == 0 {
                candidates = matches.filter {
                    forward
                        ? ($0.range.lowerBound > position.column
                            || (including && $0.range.lowerBound == position.column))
                        : $0.range.lowerBound < position.column
                }
            } else if step == count {
                candidates = matches.filter {
                    forward ? $0.range.lowerBound <= position.column : $0.range.lowerBound >= position.column
                }
            } else {
                candidates = matches
            }
            if let match = forward ? candidates.first : candidates.last {
                let span = MatchSpan(
                    lowerBound: .init(line: line, column: match.range.lowerBound),
                    upperBound: .init(line: line, column: match.range.upperBound))
                return (span, wrapped)
            }
        }
        return nil
    }

    // MARK: Text objects

    mutating func textObject(_ kind: Character, _ object: Character, count: Int, visual: Bool) throws -> VimRange {
        let inner = kind == "i"
        switch object {
        case "w", "W": return wordObject(inner: inner, big: object == "W", count: count)
        case "p": return paragraphObject(inner: inner, count: count)
        case "\"", "'", "`": return try quoteObject(object, inner: inner)
        case "(", ")", "b": return try bracketObject("(", ")", inner: inner, count: count)
        case "{", "}", "B": return try bracketObject("{", "}", inner: inner, count: count)
        case "[", "]": return try bracketObject("[", "]", inner: inner, count: count)
        case "<", ">": return try bracketObject("<", ">", inner: inner, count: count)
        case "t": return try tagObject(inner: inner, count: count)
        case "s": throw VimError.unsupportedCommand("sentence object", offset: index - 1)
        default: throw VimError.unsupportedCommand(String(kind) + String(object), offset: index - 2)
        }
    }

    func wordObject(inner: Bool, big: Bool, count: Int) -> VimRange {
        let characters = buffer.characters(cursor.line)
        let line = cursor.line
        guard !characters.isEmpty else {
            return .init(start: .init(line: line, column: 0), end: .init(line: line, column: 0), linewise: false)
        }
        func kind(_ column: Int) -> VimCharacterClass {
            let value = characters[column].vimClass
            return big && value != .blank ? .keyword : value
        }
        func runEnd(_ column: Int) -> Int {
            var end = column
            while end + 1 < characters.count, kind(end + 1) == kind(column) { end += 1 }
            return end
        }
        var start = min(cursor.column, characters.count - 1)
        while start > 0, kind(start - 1) == kind(cursor.column) { start -= 1 }
        var end = runEnd(cursor.column)
        var units = 1
        if !inner {
            if kind(cursor.column) == .blank {
                // "aw" on blanks: the blanks plus the following word.
                if end + 1 < characters.count { end = runEnd(end + 1) }
            } else if end + 1 < characters.count, kind(end + 1) == .blank {
                end = runEnd(end + 1)
            } else {
                while start > 0, kind(start - 1) == .blank { start -= 1 }
            }
        }
        while units < count, end + 1 < characters.count {
            end = runEnd(end + 1)
            if !inner, end + 1 < characters.count, kind(end + 1) == .blank, kind(end) != .blank {
                end = runEnd(end + 1)
            }
            units += 1
        }
        return .init(start: .init(line: line, column: start), end: .init(line: line, column: end + 1), linewise: false)
    }

    func paragraphObject(inner: Bool, count: Int) -> VimRange {
        let blank = buffer.length(cursor.line) == 0
        var start = cursor.line
        while start > 0, (buffer.length(start - 1) == 0) == blank { start -= 1 }
        var end = cursor.line
        var units = 0
        while true {
            let currentBlank = buffer.length(end) == 0
            while end + 1 < buffer.lineCount, (buffer.length(end + 1) == 0) == currentBlank { end += 1 }
            units += 1
            if !inner, units == 1, end + 1 < buffer.lineCount {
                end += 1
                let nextBlank = buffer.length(end) == 0
                while end + 1 < buffer.lineCount, (buffer.length(end + 1) == 0) == nextBlank { end += 1 }
            }
            if units >= count || end + 1 >= buffer.lineCount { break }
            end += 1
        }
        return .init(start: .init(line: start, column: 0), end: .init(line: end, column: 0), linewise: true)
    }

    func quoteObject(_ quote: Character, inner: Bool) throws -> VimRange {
        let characters = buffer.characters(cursor.line)
        var quotes: [Int] = []
        var escaped = false
        for (column, character) in characters.enumerated() {
            if escaped {
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
            } else if character == quote {
                quotes.append(column)
            }
        }
        var pair: (Int, Int)?
        if let current = quotes.firstIndex(of: cursor.column) {
            pair =
                current % 2 == 0
                ? (current + 1 < quotes.count ? (quotes[current], quotes[current + 1]) : nil)
                : (quotes[current - 1], quotes[current])
        } else {
            var index = 0
            while index + 1 < quotes.count {
                if quotes[index] < cursor.column, cursor.column < quotes[index + 1] {
                    pair = (quotes[index], quotes[index + 1])
                    break
                }
                index += 2
            }
            if pair == nil, let next = quotes.firstIndex(where: { $0 > cursor.column }), next + 1 < quotes.count {
                pair = (quotes[next], quotes[next + 1])
            }
        }
        guard let (open, close) = pair else { throw VimError.motionFailed("no quoted string") }
        let line = cursor.line
        if inner {
            return .init(
                start: .init(line: line, column: open + 1), end: .init(line: line, column: close), linewise: false)
        }
        var end = close + 1
        var start = open
        if end < characters.count, characters[end].vimIsBlank {
            while end < characters.count, characters[end].vimIsBlank { end += 1 }
        } else {
            while start > 0, characters[start - 1].vimIsBlank { start -= 1 }
        }
        return .init(start: .init(line: line, column: start), end: .init(line: line, column: end), linewise: false)
    }

    func bracketObject(_ open: Character, _ close: Character, inner: Bool, count: Int) throws -> VimRange {
        /// Scan backward from `position` (inclusive) for an opening bracket without a match.
        func unmatchedOpen(from position: VimPosition?) -> VimPosition? {
            var current = position
            var depth = 0
            while let value = current {
                if let character = buffer.character(at: value) {
                    if character == close {
                        depth += 1
                    } else if character == open {
                        if depth == 0 { return value }
                        depth -= 1
                    }
                }
                guard let previous = retreat(value), previous != value else { return nil }
                current = previous
            }
            return nil
        }
        var openPosition: VimPosition?
        switch buffer.character(at: cursor) {
        case open: openPosition = cursor
        case close: openPosition = unmatchedOpen(from: retreat(cursor))
        default: openPosition = unmatchedOpen(from: cursor)
        }
        if count > 1 {
            for _ in 1..<count { openPosition = openPosition.flatMap { unmatchedOpen(from: retreat($0)) } }
        }
        var depth = 0
        guard let start = openPosition else { throw VimError.motionFailed("no enclosing \(open)") }
        var cursorPosition = start
        depth = 0
        var endPosition: VimPosition?
        while let next = advance(cursorPosition) {
            cursorPosition = next
            guard let character = buffer.character(at: cursorPosition) else { continue }
            if character == open {
                depth += 1
            } else if character == close {
                if depth == 0 {
                    endPosition = cursorPosition
                    break
                }
                depth -= 1
            }
        }
        guard let end = endPosition else { throw VimError.motionFailed("no matching \(close)") }
        if !inner {
            return .init(start: start, end: .init(line: end.line, column: end.column + 1), linewise: false)
        }
        var innerStart = VimPosition(line: start.line, column: start.column + 1)
        var innerEnd = end
        if innerStart.column >= buffer.length(start.line), start.line < end.line {
            innerStart = .init(line: start.line + 1, column: 0)
        }
        let beforeClose = buffer.characters(end.line).prefix(end.column)
        if end.line > innerStart.line, beforeClose.allSatisfy(\.vimIsBlank) {
            innerEnd = .init(line: end.line - 1, column: buffer.length(end.line - 1))
            if innerStart.column == 0 {
                return .init(start: innerStart, end: .init(line: innerEnd.line, column: 0), linewise: true)
            }
        }
        return .init(start: innerStart, end: innerEnd, linewise: false)
    }

    func tagObject(inner: Bool, count: Int) throws -> VimRange {
        let text = buffer.lines.joined(separator: "\n")
        let characters = Array(text)
        var lineStarts: [Int] = [0]
        for (offset, character) in characters.enumerated() where character == "\n" { lineStarts.append(offset + 1) }
        let cursorOffset = lineStarts[cursor.line] + cursor.column
        struct Tag {
            let name: String
            let start: Int
            let end: Int
            let closing: Bool
        }
        var tags: [Tag] = []
        var offset = 0
        while offset < characters.count {
            guard characters[offset] == "<" else {
                offset += 1
                continue
            }
            guard let close = characters[offset...].firstIndex(of: ">") else { break }
            let body = String(characters[(offset + 1)..<close])
            let closing = body.hasPrefix("/")
            let name = String(body.drop { $0 == "/" }.prefix { !$0.isWhitespace && $0 != "/" && $0 != ">" })
            if !name.isEmpty, !body.hasSuffix("/"), !body.hasPrefix("!"), !body.hasPrefix("?") {
                tags.append(.init(name: name.lowercased(), start: offset, end: close + 1, closing: closing))
            }
            offset = close + 1
        }
        var pairs: [(Tag, Tag)] = []
        var stack: [Tag] = []
        for tag in tags {
            if !tag.closing {
                stack.append(tag)
            } else if let index = stack.lastIndex(where: { $0.name == tag.name }) {
                pairs.append((stack[index], tag))
                stack.removeSubrange(index...)
            }
        }
        let enclosing = pairs.filter { $0.0.start <= cursorOffset && cursorOffset < $0.1.end }
            .sorted { $0.0.start > $1.0.start }
        guard count <= enclosing.count else { throw VimError.motionFailed("no enclosing tag") }
        let (open, close) = enclosing[count - 1]
        let lower = inner ? open.end : open.start
        let upper = inner ? close.start : close.end
        func position(_ offset: Int) -> VimPosition {
            let line = (lineStarts.lastIndex { $0 <= offset }) ?? 0
            return .init(line: line, column: offset - lineStarts[line])
        }
        return .init(start: position(lower), end: position(upper), linewise: false)
    }
}
