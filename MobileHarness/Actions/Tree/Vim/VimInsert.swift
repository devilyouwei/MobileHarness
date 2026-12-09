import Foundation

/// An open Insert or Replace session inside a machine.
struct VimInsertSession: Sendable {
    var replace: Bool
    var count: Int
    var start: VimPosition
    var typed = ""
    /// Characters overwritten in Replace mode, restored by backspace.
    var overwritten: [Character?] = []
    var openedLine = false
    /// Literal text that starts on an empty line fills that line: its final newline is held back and dropped.
    var startedOnEmptyLine = false
    var heldNewline = false
}

extension VimMachine {
    mutating func enterInsert(_ command: Character, count: Int) throws {
        switch command {
        case "a":
            if buffer.length(cursor.line) > 0 { cursor.column += 1 }
        case "I":
            let characters = buffer.characters(cursor.line)
            cursor.column = characters.firstIndex { !$0.vimIsBlank } ?? characters.count
        case "A":
            cursor.column = buffer.length(cursor.line)
        case "o", "O":
            let line = command == "o" ? cursor.line + 1 : cursor.line
            buffer.replaceLines(line..<line, with: [""])
            noteChange(line, line)
            cursor = .init(line: line, column: 0)
            startInsert(replace: false, count: count)
            insertSession?.openedLine = true
            return
        default: break
        }
        startInsert(replace: false, count: count)
    }

    mutating func startInsert(replace: Bool, count: Int) {
        state.mode = replace ? .replace : .insert
        state.visualAnchor = nil
        cursor.column = min(cursor.column, buffer.length(cursor.line))
        var session = VimInsertSession(replace: replace, count: max(1, count), start: cursor)
        session.startedOnEmptyLine = buffer.length(cursor.line) == 0
        insertSession = session
        scrollIntoView()
    }

    mutating func insertKey(_ key: VimKey) throws {
        guard insertSession != nil else { return }
        switch key {
        case .escape, .control("c"):
            try leaveInsert()
        case .character(let character):
            insertCharacter(character)
        case .enter:
            insertCharacter("\n")
        case .tab:
            let column = displayColumn(cursor)
            insertText(String(repeating: " ", count: 8 - column % 8))
        case .backspace:
            backspace()
        case .delete:
            let length = buffer.length(cursor.line)
            if cursor.column < length {
                buffer.replace(from: cursor, to: .init(line: cursor.line, column: cursor.column + 1), with: "")
            } else if cursor.line + 1 < buffer.lineCount {
                buffer.replace(from: cursor, to: .init(line: cursor.line + 1, column: 0), with: "")
            }
            noteChange(cursor.line, cursor.line)
        case .control("w"):
            deleteWordBefore()
        case .control("u"):
            let session = insertSession!
            let lower =
                session.start.line == cursor.line && session.start.column < cursor.column ? session.start.column : 0
            guard cursor.column > lower else {
                backspace()
                return
            }
            let removed = cursor.column - lower
            buffer.replace(from: .init(line: cursor.line, column: lower), to: cursor, with: "")
            cursor.column = lower
            dropTyped(removed)
            noteChange(cursor.line, cursor.line)
        case .control("r"):
            let name = try nextCharacter()
            let value = try readRegister(name == "\"" ? nil : name)
            insertText(value.kind == .linewise && !value.text.hasSuffix("\n") ? value.text + "\n" : value.text)
        case .left, .right, .up, .down, .home, .end:
            moveInInsert(key)
        default:
            throw VimError.unsupportedCommand(key.notation + " in Insert mode", offset: index - 1)
        }
    }

    /// Insert literal source text; no key notation is interpreted.
    mutating func insertLiteral(_ text: String) {
        guard var session = insertSession else { return }
        var value = text.replacingOccurrences(of: "\r\n", with: "\n")
        if session.heldNewline, !value.isEmpty {
            value = "\n" + value
            session.heldNewline = false
        }
        if session.startedOnEmptyLine, value.hasSuffix("\n") {
            value.removeLast()
            session.heldNewline = true
        }
        insertSession = session
        insertText(value)
    }

    private mutating func insertText(_ text: String) {
        for character in text { insertCharacter(character) }
    }

    private mutating func insertCharacter(_ character: Character) {
        guard var session = insertSession else { return }
        if character == "\n" {
            buffer.replace(from: cursor, to: cursor, with: "\n")
            noteChange(cursor.line, cursor.line + 1)
            cursor = .init(line: cursor.line + 1, column: 0)
            session.overwritten = []
        } else if session.replace, cursor.column < buffer.length(cursor.line) {
            let original = buffer.character(at: cursor)
            buffer.replace(
                from: cursor, to: .init(line: cursor.line, column: cursor.column + 1), with: String(character))
            session.overwritten.append(original)
            cursor.column += 1
            noteChange(cursor.line, cursor.line)
        } else {
            buffer.replace(from: cursor, to: cursor, with: String(character))
            if session.replace { session.overwritten.append(nil) }
            cursor.column += 1
            noteChange(cursor.line, cursor.line)
        }
        session.typed.append(character)
        insertSession = session
        scrollIntoView()
    }

    private mutating func dropTyped(_ count: Int) {
        guard var session = insertSession else { return }
        session.typed = String(session.typed.dropLast(min(count, session.typed.count)))
        insertSession = session
    }

    private mutating func backspace() {
        guard var session = insertSession else { return }
        if session.replace {
            guard cursor.column > 0 else { return }
            cursor.column -= 1
            if let original = session.overwritten.popLast() {
                let end = VimPosition(line: cursor.line, column: cursor.column + 1)
                buffer.replace(from: cursor, to: end, with: original.map { String($0) } ?? "")
                noteChange(cursor.line, cursor.line)
            }
            session.typed = String(session.typed.dropLast())
            insertSession = session
            return
        }
        if cursor.column > 0 {
            buffer.replace(from: .init(line: cursor.line, column: cursor.column - 1), to: cursor, with: "")
            cursor.column -= 1
        } else if cursor.line > 0 {
            let column = buffer.length(cursor.line - 1)
            buffer.replace(from: .init(line: cursor.line - 1, column: column), to: cursor, with: "")
            cursor = .init(line: cursor.line - 1, column: column)
        } else {
            return
        }
        noteChange(cursor.line, cursor.line)
        session.typed = String(session.typed.dropLast())
        insertSession = session
    }

    private mutating func deleteWordBefore() {
        guard cursor.column > 0 else {
            backspace()
            return
        }
        let characters = buffer.characters(cursor.line)
        var lower = cursor.column
        while lower > 0, characters[lower - 1].vimIsBlank { lower -= 1 }
        if lower > 0 {
            let kind = characters[lower - 1].vimClass
            while lower > 0, characters[lower - 1].vimClass == kind { lower -= 1 }
        }
        let removed = cursor.column - lower
        buffer.replace(from: .init(line: cursor.line, column: lower), to: cursor, with: "")
        cursor.column = lower
        dropTyped(removed)
        noteChange(cursor.line, cursor.line)
    }

    private mutating func moveInInsert(_ key: VimKey) {
        switch key {
        case .left: cursor.column = max(0, cursor.column - 1)
        case .right: cursor.column = min(buffer.length(cursor.line), cursor.column + 1)
        case .up: cursor.line = max(0, cursor.line - 1)
        case .down: cursor.line = min(buffer.lineCount - 1, cursor.line + 1)
        case .home: cursor.column = 0
        default: cursor.column = buffer.length(cursor.line)
        }
        cursor.column = min(cursor.column, buffer.length(cursor.line))
        let position = cursor
        insertSession?.start = position
        insertSession?.typed = ""
    }

    func displayColumn(_ position: VimPosition) -> Int {
        var column = 0
        for character in buffer.characters(position.line).prefix(position.column) {
            column += character == "\t" ? 8 - column % 8 : 1
        }
        return column
    }

    mutating func leaveInsert() throws {
        guard let session = insertSession else { return }
        if session.count > 1, !session.typed.isEmpty {
            for _ in 1..<session.count {
                if session.openedLine {
                    buffer.replace(
                        from: .init(line: cursor.line, column: buffer.length(cursor.line)),
                        to: .init(line: cursor.line, column: buffer.length(cursor.line)), with: "\n")
                    cursor = .init(line: cursor.line + 1, column: 0)
                }
                let replaceMode = session.replace
                insertSession?.replace = false
                insertText(session.typed)
                insertSession?.replace = replaceMode
            }
        }
        state.lastInsertedText = session.typed
        let position = cursor
        var mark = buffer.mark(at: position)
        mark.column = position.column
        buffer.lastInsert = mark
        buffer.marks["^"] = mark
        buffer.recordChange(at: .init(line: position.line, column: max(0, position.column - 1)))
        insertSession = nil
        state.mode = .normal
        if cursor.column > 0 { cursor.column -= 1 }
        window.curswant = cursor.column
        if let start = changeStart, index <= keys.count {
            if !replaying { state.dot = (changePrefix + Array(keys[start..<index]), changeCount) }
            changeStart = nil
        }
        clampCursor()
    }

    /// Dot record for an insertion whose text arrived outside the key stream.
    mutating func recordLiteralInsert(entry: [VimKey], text: String, count: Int?) {
        let literal = text.map { $0 == "\n" ? VimKey.enter : VimKey.character($0) }
        state.dot = (entry + literal + [.escape], count)
    }
}
