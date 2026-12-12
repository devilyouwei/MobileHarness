import Foundation

enum VimOperator: Equatable {
    case delete, change, yank, shiftRight, shiftLeft, toggleCase, lowercase, uppercase, join, joinRaw
    case replaceCharacter

    var isChange: Bool { self != .yank }
}

extension VimMachine {
    static let shiftWidth = 2

    // MARK: Operators

    mutating func operatorName(_ character: Character) throws -> VimOperator? {
        switch character {
        case "d": return .delete
        case "c": return .change
        case "y": return .yank
        case ">": return .shiftRight
        case "<": return .shiftLeft
        case "g":
            guard let next = peek()?.character, ["~", "u", "U"].contains(next) else { return nil }
            _ = try self.next()
            return next == "~" ? .toggleCase : next == "u" ? .lowercase : .uppercase
        default: return nil
        }
    }

    private func operatorKeys(_ operation: VimOperator) -> [Character] {
        switch operation {
        case .delete: ["d"]
        case .change: ["c"]
        case .yank: ["y"]
        case .shiftRight: [">"]
        case .shiftLeft: ["<"]
        case .toggleCase: ["~"]
        case .lowercase: ["u"]
        case .uppercase: ["U"]
        default: []
        }
    }

    mutating func operatorCommand(
        _ operation: VimOperator, count: Int?, register: Character?, start: Int, dotStart: Int, prefix: [VimKey]
    ) throws {
        let second = try parseCount()
        let total: Int? = count == nil && second == nil ? nil : (count ?? 1) * (second ?? 1)
        let key = try next()
        let n = total ?? 1
        var range: VimRange
        let isCaseOperator = [.toggleCase, .lowercase, .uppercase].contains(operation)
        if let character = key.character,
            operatorKeys(operation).contains(character)
                || (isCaseOperator && character == "g" && operatorKeys(operation).contains(peek()?.character ?? " "))
        {
            if character == "g" { _ = try next() }
            let last = cursor.line + n - 1
            guard last < buffer.lineCount || operation == .yank || n == 1 else {
                throw VimError.motionFailed("count beyond the last line")
            }
            range = .init(
                start: .init(line: cursor.line, column: 0),
                end: .init(line: min(last, buffer.lineCount - 1), column: 0), linewise: true)
        } else if key == .character("i") || key == .character("a") {
            let object = try nextCharacter()
            range = try textObject(key.character!, object, count: n, visual: false)
        } else if key == .character("v") || key == .character("V") || key == .control("v") {
            throw VimError.unsupportedCommand("forced motion type", offset: index - 1)
        } else {
            let original = cursor
            var motionKey = key
            // "cw" on a non-blank changes to the end of the word, like "ce".
            if operation == .change, key == .character("w") || key == .character("W"),
                let character = buffer.character(at: original), !character.vimIsBlank
            {
                motionKey = key == .character("w") ? .character("e") : .character("E")
                var target = original
                for step in 0..<n {
                    let next = wordEnd(target, big: motionKey == .character("E"))
                    // On the last character of a word "ce" would jump to the next word.
                    if step == 0,
                        characterClass(original, big: key == .character("W"))
                            != characterClass(
                                .init(line: original.line, column: original.column + 1), big: key == .character("W"))
                    {
                        target = original
                        continue
                    }
                    target = next
                }
                range = .init(
                    start: original, end: .init(line: target.line, column: target.column + 1), linewise: false)
                try finishOperator(
                    operation, range: range, register: register, dotStart: dotStart, prefix: prefix, count: total)
                return
            }
            let motion = try self.motion(motionKey, count: total, operatorPending: true)
            if motion.jump { pushJump() }
            range = operatorRange(from: original, motion: motion)
        }
        try finishOperator(
            operation, range: range, register: register, dotStart: dotStart, prefix: prefix, count: total)
    }

    private mutating func finishOperator(
        _ operation: VimOperator, range: VimRange, register: Character?, dotStart: Int, prefix: [VimKey], count: Int?
    ) throws {
        if operation == .change {
            changeStart = dotStart
            changeCount = count
            changePrefix = prefix
        }
        try apply(operation, range: range, register: register, count: 1, replacement: " ")
        if operation.isChange, operation != .change { recordDot(from: dotStart, count: count, prefix: prefix) }
    }

    /// Convert a motion into an operator range using Vim's exclusive and linewise rules.
    func operatorRange(from origin: VimPosition, motion: VimMotion) -> VimRange {
        var start = min(origin, motion.target)
        var end = max(origin, motion.target)
        switch motion.kind {
        case .linewise:
            return .init(
                start: .init(line: start.line, column: 0), end: .init(line: end.line, column: 0), linewise: true)
        case .inclusive:
            end.column = min(end.column + 1, buffer.length(end.line))
            return .init(start: start, end: end, linewise: false)
        case .exclusive:
            if motion.wordMotion, end.line > start.line, buffer.length(start.line) > 0,
                buffer.characters(end.line).prefix(end.column).allSatisfy(\.vimIsBlank)
            {
                // The last word moved over ends the operated text at its line end.
                let line = end.line - 1
                start.column = min(start.column, buffer.length(start.line))
                return .init(start: start, end: .init(line: line, column: buffer.length(line)), linewise: false)
            }
            if end.line > start.line, end.column == 0 {
                let firstNonBlank = buffer.characters(start.line).prefix(start.column).allSatisfy(\.vimIsBlank)
                if firstNonBlank {
                    return .init(
                        start: .init(line: start.line, column: 0), end: .init(line: end.line - 1, column: 0),
                        linewise: true)
                }
                end = .init(line: end.line - 1, column: buffer.length(end.line - 1))
            }
            start.column = min(start.column, buffer.length(start.line))
            return .init(start: start, end: end, linewise: false)
        }
    }

    mutating func apply(
        _ operation: VimOperator, range: VimRange, register: Character?, count: Int, replacement: Character
    ) throws {
        switch operation {
        case .yank:
            try storeRegister(
                text(of: range), kind: range.linewise ? .linewise : .characterwise, register: register, deleting: false)
            cursor =
                range.linewise
                ? .init(
                    line: range.start.line,
                    column: min(cursor.column, range.start.line == cursor.line ? cursor.column : cursor.column))
                : range.start
            if range.linewise, cursor.line != range.start.line { cursor.line = range.start.line }
            clampCursor()
        case .delete:
            try delete(range, register: register)
        case .change:
            if range.linewise {
                try storeRegister(text(of: range), kind: .linewise, register: register, deleting: true)
                buffer.replaceLines(range.start.line..<(range.end.line + 1), with: [""])
                noteChange(range.start.line, range.start.line)
                cursor = .init(line: range.start.line, column: 0)
            } else {
                try storeRegister(
                    text(of: range), kind: .characterwise, register: register, deleting: true,
                    small: range.start.line == range.end.line)
                buffer.replace(from: range.start, to: range.end, with: "")
                noteChange(range.start.line, range.start.line)
                cursor = range.start
            }
            buffer.recordChange(at: cursor)
            startInsert(replace: false, count: 1)
        case .shiftRight, .shiftLeft:
            let lines =
                range.linewise || range.start.line != range.end.line
                ? range.start.line...range.end.line : range.start.line...range.start.line
            for line in lines { shift(line, by: (operation == .shiftRight ? 1 : -1) * count) }
            noteChange(lines.lowerBound, lines.upperBound)
            cursor = .init(line: lines.lowerBound, column: buffer.firstNonBlank(lines.lowerBound))
            buffer.recordChange(at: cursor)
            clampCursor()
        case .toggleCase, .lowercase, .uppercase:
            transformCase(range, operation)
            cursor =
                range.linewise
                ? .init(line: range.start.line, column: cursor.line == range.start.line ? cursor.column : 0)
                : range.start
            buffer.recordChange(at: cursor)
            clampCursor()
        case .join, .joinRaw:
            let lines = max(2, range.end.line - range.start.line + 1)
            try join(from: range.start.line, count: lines, spaces: operation == .join)
        case .replaceCharacter:
            for line in range.start.line...range.end.line {
                var characters = buffer.characters(line)
                let lower = range.linewise || line > range.start.line ? 0 : range.start.column
                let upper =
                    range.linewise || line < range.end.line ? characters.count : min(range.end.column, characters.count)
                guard lower < upper else { continue }
                for column in lower..<upper { characters[column] = replacement }
                buffer.setLine(line, String(characters))
            }
            noteChange(range.start.line, range.end.line)
            cursor = range.linewise ? .init(line: range.start.line, column: 0) : range.start
            buffer.recordChange(at: cursor)
            clampCursor()
        }
    }

    func text(of range: VimRange) -> String {
        if range.linewise { return buffer.lines[range.start.line...range.end.line].joined(separator: "\n") + "\n" }
        return buffer.text(from: range.start, to: range.end)
    }

    mutating func delete(_ range: VimRange, register: Character?) throws {
        if range.linewise {
            try storeRegister(text(of: range), kind: .linewise, register: register, deleting: true)
            buffer.replaceLines(range.start.line..<(range.end.line + 1), with: [])
            let line = min(range.start.line, buffer.lineCount - 1)
            noteChange(line, line)
            cursor = .init(line: line, column: buffer.firstNonBlank(line))
        } else {
            guard range.start < range.end else { return }
            try storeRegister(
                text(of: range), kind: .characterwise, register: register, deleting: true,
                small: range.start.line == range.end.line)
            buffer.replace(from: range.start, to: range.end, with: "")
            noteChange(range.start.line, range.start.line)
            cursor = range.start
        }
        buffer.recordChange(at: cursor)
        clampCursor()
        window.curswant = cursor.column
    }

    /// Record a changed line range for receipts and keep other windows on the buffer valid.
    mutating func noteChange(_ first: Int, _ last: Int) {
        guard let bufferID else { return }
        let path = buffer.path
        state.changedPaths.insert(path)
        let lower = min(first, last) + 1
        let upper = max(first, last) + 1
        if let existing = changedRanges[path] {
            changedRanges[path] = min(existing.lowerBound, lower)...max(existing.upperBound, upper)
        } else {
            changedRanges[path] = lower...upper
        }
        for (id, other) in state.windows where id != windowID && other.bufferID == bufferID {
            var value = other
            value.cursor.line = min(value.cursor.line, buffer.lineCount - 1)
            value.cursor.column = min(value.cursor.column, max(0, buffer.length(value.cursor.line) - 1))
            state.windows[id] = value
        }
    }

    // MARK: Registers

    mutating func storeRegister(
        _ text: String, kind: VimRegisterKind, register: Character?, deleting: Bool, small: Bool = false
    ) throws {
        guard text.utf8.count <= VimLimits.registerBytes else { throw VimError.vimCapacity }
        let value = VimRegister(text: text, kind: kind)
        switch register {
        case "_": return
        case let name? where name.isUppercase && name.isASCII && name.isLetter:
            let lower = Character(name.lowercased())
            if var existing = state.registers[lower] {
                if existing.kind == .linewise || kind == .linewise {
                    existing.text = (existing.kind == .linewise ? existing.text : existing.text + "\n") + text
                    if !existing.text.hasSuffix("\n") { existing.text += "\n" }
                    existing.kind = .linewise
                } else {
                    existing.text += text
                }
                state.registers[lower] = existing
            } else {
                state.registers[lower] = value
            }
            state.unnamed = lower
        case let name? where name.isLowercase && name.isASCII && name.isLetter:
            state.registers[name] = value
            state.unnamed = name
        case nil, "\"":
            if !deleting {
                state.registers["0"] = value
                state.unnamed = "0"
            } else if small && kind == .characterwise && !text.contains("\n") {
                state.registers["-"] = value
                state.unnamed = "-"
            } else {
                shiftNumbered(value)
                state.unnamed = "1"
            }
        case let name?:
            throw VimError.invalidArgument("register \(name) cannot be written")
        }
        let total = state.registers.values.reduce(0) { $0 + $1.text.utf8.count }
        guard total <= VimLimits.registerBytes else { throw VimError.vimCapacity }
    }

    private mutating func shiftNumbered(_ value: VimRegister) {
        for number in stride(from: 9, to: 1, by: -1) {
            state.registers[Character(String(number))] = state.registers[Character(String(number - 1))]
        }
        state.registers["1"] = value
    }

    func readRegister(_ register: Character?) throws -> VimRegister {
        let name = register ?? "\""
        switch name {
        case "\"":
            guard let value = state.registers[state.unnamed] else { throw VimError.emptyRegister("\"") }
            return value
        case ".": return .init(text: state.lastInsertedText, kind: .characterwise)
        case ":": return .init(text: state.lastEx, kind: .characterwise)
        case "%": return .init(text: buffer.path, kind: .characterwise)
        case "+", "*": throw VimError.unsupportedCommand("system clipboard register", offset: nil)
        default:
            let key = Character(name.lowercased())
            guard let value = state.registers[key] else { throw VimError.emptyRegister(String(name)) }
            return value
        }
    }

    // MARK: Put

    mutating func put(register: Character?, count: Int, after: Bool, moveAfter: Bool) throws {
        let value = try readRegister(register)
        if value.kind == .linewise {
            var lines = value.text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            let block = Array(repeating: lines, count: count).flatMap { $0 }
            let at = after ? cursor.line + 1 : cursor.line
            buffer.replaceLines(at..<at, with: block)
            noteChange(at, at + block.count - 1)
            cursor =
                moveAfter
                ? .init(line: min(at + block.count, buffer.lineCount - 1), column: 0)
                : .init(line: at, column: buffer.firstNonBlank(at))
            buffer.marks["["] = buffer.mark(at: .init(line: at, column: 0))
            buffer.marks["]"] = buffer.mark(at: .init(line: at + block.count - 1, column: 0))
        } else {
            let text = String(repeating: value.text, count: count)
            var at = cursor
            if after, buffer.length(at.line) > 0 { at.column = min(at.column + 1, buffer.length(at.line)) }
            let end = buffer.replace(from: at, to: at, with: text)
            noteChange(at.line, end.line)
            if moveAfter {
                cursor = end
            } else if text.contains("\n") {
                cursor = at
            } else {
                cursor = .init(line: end.line, column: max(0, end.column - 1))
            }
            buffer.marks["["] = buffer.mark(at: at)
            buffer.marks["]"] = buffer.mark(at: end)
        }
        buffer.recordChange(at: cursor)
        if moveAfter {
            cursor.line = min(cursor.line, buffer.lineCount - 1)
            cursor.column = min(cursor.column, buffer.length(cursor.line))
            window.curswant = cursor.column
            scrollIntoView()
        } else {
            clampCursor()
            window.curswant = cursor.column
        }
    }

    mutating func putOver(_ range: VimRange, register: Character?, count: Int) throws {
        let value = try readRegister(register)
        let replaced = text(of: range)
        cursor = range.start
        if range.linewise {
            buffer.replaceLines(range.start.line..<(range.end.line + 1), with: [])
            if value.kind == .linewise {
                let at = range.start.line
                var lines = value.text.components(separatedBy: "\n")
                if lines.last == "" { lines.removeLast() }
                let block = Array(repeating: lines, count: count).flatMap { $0 }
                buffer.replaceLines(at..<min(at, buffer.lineCount), with: block)
                if buffer.lineCount > at + block.count, buffer.lines.last == "", range.end.line + 1 >= buffer.lineCount
                {
                }
                cursor = .init(line: at, column: buffer.firstNonBlank(at))
            } else {
                let at = min(range.start.line, buffer.lineCount)
                buffer.replaceLines(
                    at..<at, with: String(repeating: value.text, count: count).components(separatedBy: "\n"))
                cursor = .init(line: at, column: 0)
            }
        } else {
            buffer.replace(from: range.start, to: range.end, with: "")
            if value.kind == .linewise {
                let text = String(repeating: value.text, count: count)
                let end = buffer.replace(from: range.start, to: range.start, with: "\n" + text)
                _ = end
                cursor = .init(line: range.start.line + 1, column: 0)
            } else {
                let end = buffer.replace(
                    from: range.start, to: range.start, with: String(repeating: value.text, count: count))
                cursor = .init(line: end.line, column: max(0, end.column - 1))
            }
        }
        noteChange(range.start.line, max(range.start.line, cursor.line))
        try storeRegister(
            replaced, kind: range.linewise ? .linewise : .characterwise, register: nil, deleting: true,
            small: !range.linewise && range.start.line == range.end.line)
        buffer.recordChange(at: cursor)
        clampCursor()
    }

    // MARK: Undo

    mutating func undo(_ count: Int) throws {
        try requireBuffer()
        for _ in 0..<count {
            guard let entry = buffer.undo.popLast() else {
                state.message = "Already at oldest change"
                return
            }
            buffer.redo.append(entry)
            let changed = firstDifference(buffer.lines, entry.before.lines)
            buffer.restore(entry.before)
            noteChange(changed, changed)
            cursor = entry.before.cursor
        }
        clampCursor()
    }

    mutating func redo(_ count: Int) throws {
        try requireBuffer()
        for _ in 0..<count {
            guard let entry = buffer.redo.popLast() else {
                state.message = "Already at newest change"
                return
            }
            buffer.undo.append(entry)
            let changed = firstDifference(buffer.lines, entry.after.lines)
            buffer.restore(entry.after)
            noteChange(changed, changed)
            cursor = .init(
                line: min(changed, buffer.lineCount - 1),
                column: entry.before.cursor.line == changed ? entry.before.cursor.column : 0)
        }
        clampCursor()
    }

    private func firstDifference(_ lhs: [String], _ rhs: [String]) -> Int {
        let common = zip(lhs, rhs).prefix { $0 == $1 }.count
        return min(common, max(0, rhs.count - 1))
    }

    // MARK: Line operations

    mutating func shift(_ line: Int, by amount: Int) {
        let characters = buffer.characters(line)
        guard !characters.isEmpty else { return }
        let indent = buffer.indentWidth(line)
        let body = characters.drop { $0.vimIsBlank }
        let width = max(0, indent + amount * Self.shiftWidth)
        buffer.setLine(line, String(repeating: " ", count: width) + String(body))
    }

    mutating func join(from line: Int, count: Int, spaces: Bool) throws {
        guard line + 1 < buffer.lineCount else { throw VimError.motionFailed("no line to join") }
        let last = min(buffer.lineCount - 1, line + count - 1)
        var result = buffer.lines[line]
        var column = 0
        for next in (line + 1)...last {
            var text = buffer.lines[next]
            if spaces {
                text = String(text.drop { $0.vimIsBlank })
                let insertSpace = !text.isEmpty && !result.isEmpty && !result.last!.vimIsBlank && text.first != ")"
                column = insertSpace || result.last?.vimIsBlank != true ? result.count : result.count - 1
                if insertSpace { result += " " }
            } else {
                column = result.count
            }
            result += text
        }
        buffer.replaceLines(line..<(last + 1), with: [result])
        noteChange(line, line)
        cursor = .init(line: line, column: column)
        buffer.recordChange(at: cursor)
        clampCursor()
    }

    mutating func transformCase(_ range: VimRange, _ operation: VimOperator) {
        for line in range.start.line...range.end.line {
            let characters = buffer.characters(line)
            let lower = range.linewise || line > range.start.line ? 0 : range.start.column
            let upper =
                range.linewise || line < range.end.line ? characters.count : min(range.end.column, characters.count)
            guard lower < upper else { continue }
            var changed = characters
            for column in lower..<upper {
                let value = String(characters[column])
                switch operation {
                case .lowercase: changed[column] = Character(value.lowercased())
                case .uppercase: changed[column] = Character(value.uppercased().count == 1 ? value.uppercased() : value)
                default:
                    let upperValue = value.uppercased()
                    changed[column] = Character(
                        value == upperValue ? value.lowercased() : (upperValue.count == 1 ? upperValue : value))
                }
            }
            buffer.setLine(line, String(changed))
        }
        noteChange(range.start.line, range.end.line)
    }

    mutating func increment(_ delta: Int) throws {
        let characters = buffer.characters(cursor.line)
        func isDigit(_ index: Int) -> Bool {
            characters.indices.contains(index) && characters[index].isASCII && characters[index].isNumber
        }
        func isHex(_ index: Int) -> Bool {
            characters.indices.contains(index) && characters[index].isASCII && characters[index].isHexDigit
        }
        func hexPrefix(_ index: Int) -> Bool {
            characters.indices.contains(index + 2) && characters[index] == "0" && "xX".contains(characters[index + 1])
                && isHex(index + 2)
        }
        // A hexadecimal literal around the cursor takes precedence, then the first number at or after it.
        var hexStart: Int?
        var probe = min(cursor.column, max(0, characters.count - 1))
        while probe >= 0, isHex(probe) || (characters.indices.contains(probe) && "xX".contains(characters[probe])) {
            if hexPrefix(probe) { hexStart = probe }
            probe -= 1
        }
        var column = cursor.column
        if hexStart == nil {
            while column < characters.count, !isDigit(column) { column += 1 }
            guard column < characters.count else { throw VimError.motionFailed("no number at or after the cursor") }
            if hexPrefix(column) { hexStart = column }
        }
        if let hexStart {
            var end = hexStart + 2
            while isHex(end) { end += 1 }
            let digits = String(characters[(hexStart + 2)..<end])
            let value = (UInt64(digits, radix: 16) ?? 0) &+ UInt64(bitPattern: Int64(delta))
            var text = String(value, radix: 16, uppercase: digits.contains { $0.isUppercase })
            if text.count < digits.count { text = String(repeating: "0", count: digits.count - text.count) + text }
            buffer.setLine(cursor.line, String(characters[..<(hexStart + 2)]) + text + String(characters[end...]))
            noteChange(cursor.line, cursor.line)
            cursor.column = hexStart + 1 + text.count
            buffer.recordChange(at: cursor)
            return
        }
        var begin = column
        while isDigit(begin - 1) { begin -= 1 }
        var end = column
        while isDigit(end) { end += 1 }
        let negative = begin > 0 && characters[begin - 1] == "-"
        let lower = negative ? begin - 1 : begin
        let value = (Int(String(characters[begin..<end])) ?? 0) * (negative ? -1 : 1) + delta
        let text = String(value)
        buffer.setLine(cursor.line, String(characters[..<lower]) + text + String(characters[end...]))
        noteChange(cursor.line, cursor.line)
        cursor.column = lower + text.count - 1
        buffer.recordChange(at: cursor)
    }

    // MARK: Simple changes

    mutating func simpleChange(_ character: Character, count: Int?, register: Character?, start: Int, prefix: [VimKey])
        throws -> Bool
    {
        let n = count ?? 1
        switch character {
        case "x", "X":
            beginChange()
            let length = buffer.length(cursor.line)
            if character == "x" {
                guard length > 0 else { return true }
                let end = min(length, cursor.column + n)
                try delete(
                    .init(start: cursor, end: .init(line: cursor.line, column: end), linewise: false),
                    register: register)
            } else {
                guard cursor.column > 0 else { return true }
                let lower = max(0, cursor.column - n)
                try delete(
                    .init(start: .init(line: cursor.line, column: lower), end: cursor, linewise: false),
                    register: register)
            }
            recordDot(from: start, count: count, prefix: prefix)
        case "D", "C":
            beginChange()
            let last = min(buffer.lineCount - 1, cursor.line + n - 1)
            let end = VimPosition(line: last, column: buffer.length(last))
            let range = VimRange(
                start: .init(line: cursor.line, column: min(cursor.column, buffer.length(cursor.line))), end: end,
                linewise: false)
            if character == "D" {
                try delete(range, register: register)
                recordDot(from: start, count: count, prefix: prefix)
            } else {
                changeStart = start
                changeCount = count
                changePrefix = prefix
                try apply(.change, range: range, register: register, count: 1, replacement: " ")
            }
        case "s":
            beginChange()
            changeStart = start
            changeCount = count
            changePrefix = prefix
            let end = min(buffer.length(cursor.line), cursor.column + n)
            try apply(
                .change, range: .init(start: cursor, end: .init(line: cursor.line, column: end), linewise: false),
                register: register, count: 1, replacement: " ")
        case "S":
            beginChange()
            changeStart = start
            changeCount = count
            changePrefix = prefix
            let last = min(buffer.lineCount - 1, cursor.line + n - 1)
            try apply(
                .change,
                range: .init(
                    start: .init(line: cursor.line, column: 0), end: .init(line: last, column: 0), linewise: true),
                register: register, count: 1, replacement: " ")
        case "Y":
            let last = min(buffer.lineCount - 1, cursor.line + n - 1)
            let position = cursor
            try storeRegister(
                text(
                    of: .init(
                        start: .init(line: cursor.line, column: 0), end: .init(line: last, column: 0), linewise: true)),
                kind: .linewise, register: register, deleting: false)
            cursor = position
        case "p", "P":
            beginChange()
            try put(register: register, count: n, after: character == "p", moveAfter: false)
            recordDot(from: start, count: count, prefix: prefix)
        case "J":
            beginChange()
            try join(from: cursor.line, count: max(2, n), spaces: true)
            recordDot(from: start, count: count, prefix: prefix)
        case "r":
            let replacement = try next()
            let characters = buffer.characters(cursor.line)
            guard cursor.column + n <= characters.count else {
                throw VimError.motionFailed("not enough characters to replace")
            }
            beginChange()
            if replacement == .enter {
                let range = VimRange(
                    start: cursor, end: .init(line: cursor.line, column: cursor.column + n), linewise: false)
                buffer.replace(from: range.start, to: range.end, with: "\n")
                noteChange(cursor.line, cursor.line + 1)
                cursor = .init(line: cursor.line + 1, column: 0)
            } else {
                guard let value = replacement == .tab ? "\t" : replacement.character else {
                    if replacement == .escape { return true }
                    throw VimError.unsupportedCommand(replacement.notation, offset: index - 1)
                }
                var changed = characters
                for column in cursor.column..<(cursor.column + n) { changed[column] = value }
                buffer.setLine(cursor.line, String(changed))
                noteChange(cursor.line, cursor.line)
                cursor.column += n - 1
            }
            buffer.recordChange(at: cursor)
            recordDot(from: start, count: count, prefix: prefix)
        case "~":
            beginChange()
            let length = buffer.length(cursor.line)
            guard length > 0 else { return true }
            let end = min(length, cursor.column + n)
            transformCase(
                .init(start: cursor, end: .init(line: cursor.line, column: end), linewise: false), .toggleCase)
            buffer.recordChange(at: cursor)
            cursor.column = min(end, length - 1)
            window.curswant = cursor.column
            recordDot(from: start, count: count, prefix: prefix)
        case "&":
            try ex("s")
        default:
            return false
        }
        return true
    }

    /// Commands prefixed with `g` that are not motions. Returns nil to treat the key as a motion.
    mutating func gCommand(count: Int?, register: Character?, start: Int, prefix: [VimKey]) throws -> Bool? {
        guard let second = peek()?.character else { return nil }
        switch second {
        case "J":
            _ = try next()
            beginChange()
            try join(from: cursor.line, count: max(2, count ?? 1), spaces: false)
            recordDot(from: start, count: count, prefix: prefix)
        case "p", "P":
            _ = try next()
            beginChange()
            try put(register: register, count: count ?? 1, after: second == "p", moveAfter: true)
            recordDot(from: start, count: count, prefix: prefix)
        case "i", "I":
            _ = try next()
            beginChange()
            changeStart = start
            changeCount = count
            changePrefix = prefix
            if second == "i", let mark = buffer.lastInsert, let position = buffer.resolve(mark) {
                cursor = .init(line: position.line, column: min(mark.column, buffer.length(position.line)))
            } else if second == "I" {
                cursor.column = 0
            }
            startInsert(replace: false, count: count ?? 1)
        case "v":
            _ = try next()
            guard let last = buffer.lastVisual, let start = buffer.resolve(last.start),
                let end = buffer.resolve(last.end)
            else { throw VimError.motionFailed("no previous Visual selection") }
            state.mode = last.linewise ? .visualLine : .visual
            state.visualAnchor = start
            cursor = end
        case "t", "T":
            _ = try next()
            try ex(second == "t" ? (count.map { "tabnext \($0)" } ?? "tabnext") : "tabprevious")
        case "f":
            _ = try next()
            try openFileUnderCursor()
        case "&":
            _ = try next()
            try ex("%s//~/&")
        default:
            return nil
        }
        return true
    }

    mutating func zCommand(count: Int?) throws {
        let second = try next()
        if let count { cursor.line = max(0, min(buffer.lineCount - 1, count - 1)) }
        switch second {
        case .character("z"), .character("."): window.top = max(0, cursor.line - viewportHeight / 2)
        case .character("t"), .enter: window.top = cursor.line
        case .character("b"), .character("-"): window.top = max(0, cursor.line - viewportHeight + 1)
        default: throw VimError.unsupportedCommand("z" + second.notation, offset: index - 1)
        }
        if second == .enter || second == .character(".") || second == .character("-") {
            cursor.column = buffer.firstNonBlank(cursor.line)
        }
    }

    mutating func scrollLines(_ delta: Int) throws {
        try requireBuffer()
        window.top = max(0, min(buffer.lineCount - 1, window.top + delta))
        if cursor.line < window.top { cursor.line = window.top }
        if cursor.line >= window.top + viewportHeight { cursor.line = window.top + viewportHeight - 1 }
        cursor.column = wantedColumn(cursor.line)
        clampCursor()
    }

    mutating func scrollPage(_ key: VimKey, count: Int?) throws {
        try requireBuffer()
        let half = max(1, viewportHeight / 2)
        let amount: Int
        switch key {
        case .control("d"): amount = count ?? half
        case .control("u"): amount = -(count ?? half)
        case .control("f"): amount = (count ?? 1) * max(1, viewportHeight - 2)
        default: amount = -(count ?? 1) * max(1, viewportHeight - 2)
        }
        let line = max(0, min(buffer.lineCount - 1, cursor.line + amount))
        window.top = max(0, min(buffer.lineCount - 1, window.top + amount))
        cursor = .init(line: line, column: buffer.firstNonBlank(line))
        clampCursor()
    }
}

extension VimMachine {
    /// Apply a file edit directly to its buffer, including when it is hidden. Keep unaffected line identities.
    mutating func replaceBufferText(path: String, source: String, updated: String, line: Int) throws {
        let id = try state.buffer(for: path)?.id ?? createBuffer(path: path, text: source)
        guard var target = state.buffers[id] else { throw VimError.missingBuffer }
        var before = target.undoState
        before.cursor = state.windows.values.first { $0.bufferID == id }?.cursor ?? .init(line: line - 1, column: 0)
        let rewritten = VimBufferState(id: id, path: path, text: updated)
        var lines = rewritten.lines
        var finalNewline = rewritten.finalNewline
        if lines == [""] && !updated.isEmpty {
            lines.append("")
            finalNewline = false
        }
        var first = 0
        while first < min(lines.count, target.lines.count), lines[first].utf8.elementsEqual(target.lines[first].utf8) {
            first += 1
        }
        var commonEnd = 0
        while commonEnd < min(lines.count, target.lines.count) - first,
            lines[lines.count - 1 - commonEnd].utf8.elementsEqual(target.lines[target.lines.count - 1 - commonEnd].utf8)
        { commonEnd += 1 }
        pendingUndo = (id, before, target.revision)
        target.replaceLines(
            first..<(target.lineCount - commonEnd), with: Array(lines[first..<(lines.count - commonEnd)]))
        target.crlf = rewritten.crlf
        target.finalNewline = finalNewline
        target.recordChange(at: .init(line: min(line - 1, target.lineCount - 1), column: 0))
        state.buffers[id] = target
        state.changedPaths.insert(path)
        for (windowID, var window) in state.windows where window.bufferID == id {
            window.cursor.line = min(window.cursor.line, target.lineCount - 1)
            window.cursor.column = min(window.cursor.column, max(0, target.length(window.cursor.line) - 1))
            state.windows[windowID] = window
        }
        try finishCommand()
    }
}
