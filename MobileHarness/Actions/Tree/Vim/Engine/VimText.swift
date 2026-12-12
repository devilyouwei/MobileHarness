import Foundation

/// A zero-based buffer position. Columns count `Character` values.
struct VimPosition: Hashable, Comparable, Sendable {
    var line: Int
    var column: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.line != rhs.line ? lhs.line < rhs.line : lhs.column < rhs.column
    }
}

/// A mark keeps its line identity, so it follows insertions and deletions above it.
struct VimMark: Hashable, Sendable {
    var lineID: Int
    var column: Int
}

enum VimRegisterKind: String, Codable, Sendable { case characterwise, linewise }

struct VimRegister: Equatable, Sendable {
    var text: String
    var kind: VimRegisterKind
}

struct VimUndoState: Sendable {
    var finalNewline: Bool
    var crlf: Bool
    var lines: [String]
    var lineIDs: [Int]
    var cursor: VimPosition
}

struct VimUndoEntry: Sendable {
    var before: VimUndoState
    var after: VimUndoState
}

/// The loaded text of one workspace file with its line identities, history and marks.
struct VimBufferState: Sendable {
    let id: String
    var path: String
    private(set) var lines: [String]
    private(set) var lineIDs: [Int]
    private var nextLineID: Int
    var finalNewline: Bool
    var crlf: Bool
    /// Advances on every content change. References and match handles record it.
    var revision = 0
    var savedText: String
    var undo: [VimUndoEntry] = []
    var redo: [VimUndoEntry] = []
    var marks: [Character: VimMark] = [:]
    var changes: [VimMark] = []
    var lastInsert: VimMark?
    var lastVisual: (start: VimMark, end: VimMark, linewise: Bool)?

    init(id: String, path: String, text: String) {
        self.id = id
        self.path = path
        crlf = text.contains("\r\n") && !text.replacingOccurrences(of: "\r\n", with: "").contains("\n")
        let normalized = crlf ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        if normalized.isEmpty {
            lines = [""]
            finalNewline = true
        } else {
            var parts = normalized.components(separatedBy: "\n")
            finalNewline = normalized.hasSuffix("\n")
            if finalNewline { parts.removeLast() }
            lines = parts
        }
        lineIDs = Array(0..<lines.count)
        nextLineID = lines.count
        savedText = text
    }

    var text: String {
        if lines == [""] { return "" }
        let separator = crlf ? "\r\n" : "\n"
        return lines.joined(separator: separator) + (finalNewline ? separator : "")
    }

    var dirty: Bool { text != savedText }
    var lineCount: Int { lines.count }
    var byteCount: Int { lines.reduce(0) { $0 + $1.utf8.count + 1 } }

    func characters(_ line: Int) -> [Character] { Array(lines[line]) }
    func length(_ line: Int) -> Int { lines[line].count }

    func character(at position: VimPosition) -> Character? {
        guard position.line >= 0, position.line < lines.count else { return nil }
        let chars = characters(position.line)
        return position.column >= 0 && position.column < chars.count ? chars[position.column] : nil
    }

    func lineIndex(of id: Int) -> Int? { lineIDs.firstIndex(of: id) }

    func mark(at position: VimPosition) -> VimMark {
        let line = max(0, min(position.line, lines.count - 1))
        return .init(lineID: lineIDs[line], column: position.column)
    }

    func resolve(_ mark: VimMark) -> VimPosition? {
        guard let line = lineIndex(of: mark.lineID) else { return nil }
        return .init(line: line, column: max(0, min(mark.column, max(0, length(line) - 1))))
    }

    var undoState: VimUndoState {
        .init(finalNewline: finalNewline, crlf: crlf, lines: lines, lineIDs: lineIDs, cursor: .init(line: 0, column: 0))
    }

    mutating func restore(_ state: VimUndoState) {
        finalNewline = state.finalNewline
        crlf = state.crlf
        lines = state.lines
        lineIDs = state.lineIDs
        nextLineID = max(nextLineID, (state.lineIDs.max() ?? -1) + 1)
        revision += 1
    }

    /// Replace lines `range` with `replacement`. Positional line identities are kept for rewritten lines.
    mutating func replaceLines(_ range: Range<Int>, with replacement: [String]) {
        var ids: [Int] = []
        for index in 0..<replacement.count {
            if index < range.count {
                ids.append(lineIDs[range.lowerBound + index])
            } else {
                ids.append(nextLineID)
                nextLineID += 1
            }
        }
        lines.replaceSubrange(range, with: replacement)
        lineIDs.replaceSubrange(range, with: ids)
        if lines.isEmpty {
            lines = [""]
            lineIDs = [nextLineID]
            nextLineID += 1
        }
        revision += 1
    }

    mutating func setLine(_ line: Int, _ text: String) {
        guard lines[line] != text else { return }
        replaceLines(line..<(line + 1), with: [text])
    }

    /// Text between two positions; `end` is exclusive.
    func text(from start: VimPosition, to end: VimPosition) -> String {
        if start.line == end.line {
            let chars = characters(start.line)
            let lower = min(start.column, chars.count)
            let upper = min(max(end.column, lower), chars.count)
            return String(chars[lower..<upper])
        }
        var parts: [String] = [String(characters(start.line).dropFirst(start.column))]
        if end.line - start.line > 1 { parts += lines[(start.line + 1)..<end.line] }
        parts.append(String(characters(end.line).prefix(end.column)))
        return parts.joined(separator: "\n")
    }

    /// Replace the characters between `start` and exclusive `end`, returning the end of the inserted text.
    @discardableResult
    mutating func replace(from start: VimPosition, to end: VimPosition, with text: String) -> VimPosition {
        let head = String(characters(start.line).prefix(start.column))
        let tail = String(characters(end.line).dropFirst(end.column))
        var inserted = text.components(separatedBy: "\n")
        let lastLength = inserted.last!.count
        inserted[0] = head + inserted[0]
        inserted[inserted.count - 1] += tail
        replaceLines(start.line..<(end.line + 1), with: inserted)
        let line = start.line + inserted.count - 1
        return .init(line: line, column: inserted.count == 1 ? head.count + lastLength : lastLength)
    }

    func firstNonBlank(_ line: Int) -> Int {
        let chars = characters(line)
        return chars.firstIndex { $0 != " " && $0 != "\t" } ?? max(0, chars.count - 1)
    }

    /// Indentation width in screen columns with eight-column tab stops.
    func indentWidth(_ line: Int) -> Int {
        var width = 0
        for character in characters(line) {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 8 - width % 8
            } else {
                break
            }
        }
        return width
    }

    mutating func recordChange(at position: VimPosition) {
        let mark = mark(at: position)
        marks["."] = mark
        changes.append(mark)
        if changes.count > 100 { changes.removeFirst(changes.count - 100) }
    }
}

enum VimCharacterClass { case blank, keyword, punctuation }

extension Character {
    var vimIsBlank: Bool { self == " " || self == "\t" }
    var vimIsKeyword: Bool {
        if isLetter || isNumber || self == "_" { return true }
        guard let scalar = unicodeScalars.first?.value else { return false }
        return (192...255).contains(scalar)
    }
    var vimClass: VimCharacterClass {
        vimIsBlank ? .blank : vimIsKeyword ? .keyword : .punctuation
    }
}
