import Foundation

/// Executes Vim keys against a candidate copy of one session's editor state.
struct VimMachine {
    var state: VimEditorState
    var viewportHeight = VimLimits.viewportLines
    private(set) var steps = 0
    var keys: [VimKey] = []
    var index = 0
    var replaying = false
    private var deadline: ContinuousClock.Instant
    /// Undo snapshot of the command in progress: buffer, content and cursor before the change.
    var pendingUndo: (bufferID: String, before: VimUndoState, revision: Int)?
    /// Start of the keys forming the current change, used for dot repeat.
    var changeStart: Int?
    var changeCount: Int?
    var changePrefix: [VimKey] = []
    var insertSession: VimInsertSession?
    var changedRanges: [String: ClosedRange<Int>] = [:]
    /// The unclamped address of the Ex command being executed.
    var rawAddress: Int?

    init(state: VimEditorState, viewportHeight: Int = VimLimits.viewportLines) {
        self.state = state
        self.viewportHeight = viewportHeight
        deadline = .now + VimLimits.duration
    }

    /// Start a fresh step and time budget, for a transaction that continues in a later call.
    mutating func renewBudget() {
        steps = 0
        deadline = .now + VimLimits.duration
    }

    // MARK: Active window and buffer

    var windowID: String? { state.activeWindowID }

    var window: VimWindowState {
        get { state.windows[windowID!]! }
        set { state.windows[windowID!] = newValue }
    }

    var bufferID: String? { windowID.flatMap { state.windows[$0]?.bufferID } }

    var buffer: VimBufferState {
        get { state.buffers[bufferID!]! }
        set { state.buffers[bufferID!] = newValue }
    }

    var cursor: VimPosition {
        get { window.cursor }
        set { window.cursor = newValue }
    }

    func requireBuffer() throws {
        guard let bufferID, state.buffers[bufferID] != nil else { throw VimError.missingBuffer }
    }

    var inVisual: Bool { state.mode == .visual || state.mode == .visualLine }

    // MARK: Keys

    mutating func tick() throws {
        steps += 1
        if steps > VimLimits.steps || (steps % 256 == 0 && ContinuousClock.now > deadline) {
            throw VimError.commandLimit
        }
        if steps % 1024 == 0, Task.isCancelled { throw VimError.cancelled }
    }

    mutating func next() throws -> VimKey {
        guard index < keys.count else { throw VimError.incompleteCommand }
        try tick()
        defer { index += 1 }
        return keys[index]
    }

    func peek() -> VimKey? { index < keys.count ? keys[index] : nil }

    mutating func nextCharacter() throws -> Character {
        switch try next() {
        case .character(let value): return value
        case .tab: return "\t"
        case .enter: return "\r"
        case .escape: throw VimError.motionFailed("cancelled by <Esc>")
        default: throw VimError.unsupportedCommand("non-character argument", offset: index - 1)
        }
    }

    mutating func parseCount() throws -> Int? {
        var value: Int?
        while let key = peek(), case .character(let character) = key, let digit = character.wholeNumberValue,
            character.isASCII, value != nil || digit != 0
        {
            _ = try next()
            value = min(999_999, (value ?? 0) * 10 + digit)
        }
        return value
    }

    /// Run a complete key sequence. Insert mode may stay open only when `allowInsert` is set.
    mutating func run(_ input: [VimKey], allowInsert: Bool = false) throws {
        keys = input
        index = 0
        while index < keys.count {
            try step()
        }
        if insertSession != nil, !allowInsert { throw VimError.incompleteCommand }
        try finishCommand()
    }

    mutating func step() throws {
        if insertSession != nil {
            try insertKey(try next())
            if insertSession == nil { try finishCommand() }
            return
        }
        if inVisual {
            try visualCommand()
        } else {
            try normalCommand()
        }
        try finishCommand()
    }

    // MARK: Undo and repeat bookkeeping

    mutating func beginChange() {
        guard pendingUndo == nil, let bufferID, let buffer = state.buffers[bufferID] else { return }
        var before = buffer.undoState
        before.cursor = cursor
        pendingUndo = (bufferID, before, buffer.revision)
    }

    /// Close the undo unit after a command, unless an insertion keeps it open.
    mutating func finishCommand() throws {
        guard insertSession == nil, let pending = pendingUndo else { return }
        pendingUndo = nil
        guard var buffer = state.buffers[pending.bufferID], buffer.revision != pending.revision else { return }
        var after = buffer.undoState
        after.cursor =
            state.windows.values.first { $0.bufferID == pending.bufferID && $0.id == windowID }?.cursor
            ?? pending.before.cursor
        buffer.undo.append(.init(before: pending.before, after: after))
        buffer.redo.removeAll()
        var bytes = 0
        var keep = 0
        for entry in buffer.undo.reversed() {
            bytes += entry.before.lines.reduce(0) { $0 + $1.utf8.count + 1 }
            if keep >= VimLimits.undoEntries || bytes > VimLimits.undoBytes { break }
            keep += 1
        }
        buffer.undo.removeFirst(buffer.undo.count - keep)
        state.buffers[pending.bufferID] = buffer
    }

    mutating func recordDot(from start: Int, count: Int?, prefix: [VimKey] = []) {
        guard !replaying else { return }
        state.dot = (prefix + Array(keys[start..<index]), count)
    }

    // MARK: Normal mode

    mutating func normalCommand() throws {
        try requireBufferUnlessWindowCommand()
        let commandStart = index
        var count = try parseCount()
        var register: Character?
        var prefix: [VimKey] = []
        if peek() == .character("\"") {
            _ = try next()
            register = try nextCharacter()
            prefix = [.character("\""), .character(register!)]
            if let more = try parseCount() { count = (count ?? 1) * more }
        }
        let start = index
        let key = try next()
        let effective = count ?? 1
        switch key {
        case .character(":"):
            let line = try readCommandLine()
            let range = count.map { $0 == 1 ? ".," : ".,.+\($0 - 1)" } ?? ""
            try ex(range + line)
            return
        case .character("/"), .character("?"):
            try searchCommand(key == .character("/"), count: effective, operatorKey: nil)
            return
        case .character("."):
            guard let dot = state.dot else { return }
            try replayDot(dot.keys, count: count ?? dot.count)
            return
        case .character("u"):
            try undo(effective)
            return
        case .control("r"):
            try redo(effective)
            return
        case .character("v"), .character("V"):
            try requireBuffer()
            state.mode = key == .character("v") ? .visual : .visualLine
            state.visualAnchor = cursor
            return
        case .character("i"), .character("a"), .character("I"), .character("A"), .character("o"),
            .character("O"):
            try requireBuffer()
            beginChange()
            changeStart = start
            changeCount = count
            changePrefix = prefix
            try enterInsert(key.character!, count: effective)
            return
        case .character("R"):
            try requireBuffer()
            beginChange()
            changeStart = start
            changeCount = count
            changePrefix = prefix
            startInsert(replace: true, count: effective)
            return
        case .character("m"):
            let name = try nextCharacter()
            try setMark(name)
            return
        case .character("q"), .character("@"):
            throw VimError.unsupportedCommand("macros", offset: start)
        case .character("="), .character("!"):
            throw VimError.unsupportedCommand(String(key.character!), offset: start)
        case .control("w"):
            try windowCommand(try next(), count: count)
            return
        case .character("Z"):
            let second = try nextCharacter()
            switch second {
            case "Z": try ex("x")
            case "Q": try ex("q!")
            default: throw VimError.unsupportedCommand("Z" + String(second), offset: start)
            }
            return
        case .control("o"):
            try jumpOlder(effective)
            return
        case .control("i"), .tab:
            try jumpNewer(effective)
            return
        case .control("e"), .control("y"):
            try scrollLines(key == .control("e") ? effective : -effective)
            return
        case .control("d"), .control("u"), .control("f"), .control("b"):
            try scrollPage(key, count: count)
            return
        case .control("a"), .control("x"):
            beginChange()
            try increment(key == .control("a") ? effective : -effective)
            recordDot(from: start, count: count, prefix: prefix)
            return
        case .control("g"), .control("l"):
            return
        case .escape:
            return
        default: break
        }
        try requireBuffer()
        if let character = key.character {
            if let operatorName = try operatorName(character) {
                beginChange()
                try operatorCommand(
                    operatorName, count: count, register: register, start: commandStart, dotStart: start, prefix: prefix
                )
                return
            }
            if try simpleChange(character, count: count, register: register, start: start, prefix: prefix) { return }
            if character == "g",
                let handled = try gCommand(count: count, register: register, start: start, prefix: prefix),
                handled
            {
                return
            }
            if character == "z" {
                try zCommand(count: count)
                return
            }
        }
        index = start
        let motionKey = try next()
        let motion = try self.motion(motionKey, count: count, operatorPending: false)
        moveCursor(motion)
    }

    private mutating func requireBufferUnlessWindowCommand() throws {
        guard state.activeWindowID != nil else { throw VimError.missingWindow }
    }

    /// Read an Ex or search command line up to `<CR>`.
    mutating func readCommandLine() throws -> String {
        var text = ""
        while true {
            let key = try next()
            switch key {
            case .enter: return text
            case .escape: throw VimError.motionFailed("command line cancelled")
            case .backspace: if !text.isEmpty { text.removeLast() }
            case .tab: text.append("\t")
            case .character(let value): text.append(value)
            case .control("v"): text.append(try nextCharacter())
            default: throw VimError.unsupportedCommand(key.notation, offset: index - 1)
            }
        }
    }

    mutating func replayDot(_ dot: [VimKey], count: Int?) throws {
        let savedKeys = keys
        let savedIndex = index
        let savedReplay = replaying
        var input: [VimKey] = []
        var prefix = dot
        if prefix.first == .character("\""), prefix.count >= 2 {
            input += prefix.prefix(2)
            prefix.removeFirst(2)
        }
        if let count { input = String(count).map { VimKey.character($0) } + input }
        keys = input + prefix
        index = 0
        replaying = true
        defer {
            keys = savedKeys
            index = savedIndex
            replaying = savedReplay
        }
        while index < keys.count { try step() }
        if insertSession != nil { try insertKey(.escape) }
        try finishCommand()
        if let count { state.dot?.count = count }
    }

    // MARK: Cursor

    mutating func clampCursor() {
        guard let bufferID, let buffer = state.buffers[bufferID] else { return }
        var position = cursor
        position.line = max(0, min(position.line, buffer.lineCount - 1))
        let length = buffer.length(position.line)
        let limit = state.mode == .insert || state.mode == .replace || inVisual ? length : max(0, length - 1)
        position.column = max(0, min(position.column, limit))
        cursor = position
        scrollIntoView()
    }

    mutating func scrollIntoView() {
        guard windowID != nil else { return }
        if cursor.line < window.top { window.top = cursor.line }
        if cursor.line >= window.top + viewportHeight { window.top = cursor.line - viewportHeight + 1 }
        window.top = max(0, window.top)
    }

    mutating func moveCursor(_ motion: VimMotion) {
        if motion.jump { pushJump() }
        cursor = motion.target
        if let curswant = motion.curswant {
            window.curswant = curswant
        } else if !motion.keepCurswant {
            window.curswant = motion.target.column
        }
        clampCursor()
    }

    /// Column for vertical motion with the window's desired column.
    func wantedColumn(_ line: Int) -> Int {
        let length = buffer.length(line)
        let limit = inVisual || state.mode == .insert ? length : max(0, length - 1)
        return min(window.curswant, limit)
    }

    // MARK: Marks and jumps

    mutating func setMark(_ name: Character) throws {
        let mark = buffer.mark(at: cursor)
        switch name {
        case "a"..."z", "'", "`", "[", "]", "<", ">":
            buffer.marks[name == "`" ? "'" : name] = mark
        case "A"..."Z":
            throw VimError.unsupportedCommand("file marks", offset: index - 1)
        default:
            throw VimError.missingMark(String(name))
        }
    }

    mutating func pushJump() {
        guard let bufferID else { return }
        let jump = VimJump(bufferID: bufferID, mark: buffer.mark(at: cursor))
        var list = window.jumps
        if window.jumpIndex < list.count { list.removeSubrange(window.jumpIndex...) }
        list.removeAll { $0.bufferID == bufferID && buffer.lineIndex(of: $0.mark.lineID) == cursor.line }
        list.append(jump)
        if list.count > VimLimits.jumps { list.removeFirst(list.count - VimLimits.jumps) }
        window.jumps = list
        window.jumpIndex = list.count
        buffer.marks["'"] = jump.mark
    }

    mutating func jumpOlder(_ count: Int) throws {
        guard window.jumpIndex - count >= 0, !window.jumps.isEmpty else { return }
        if window.jumpIndex == window.jumps.count {
            pushJump()
            window.jumpIndex = window.jumps.count - 1
        }
        let target = max(0, window.jumpIndex - count)
        try goToJump(target)
    }

    mutating func jumpNewer(_ count: Int) throws {
        let target = window.jumpIndex + count
        guard target < window.jumps.count else { return }
        try goToJump(target)
    }

    private mutating func goToJump(_ target: Int) throws {
        let jump = window.jumps[target]
        window.jumpIndex = target
        if jump.bufferID != bufferID {
            guard state.buffers[jump.bufferID] != nil else { return }
            try showBuffer(jump.bufferID, rememberJump: false)
        }
        if let position = buffer.resolve(jump.mark) {
            cursor = position
            window.curswant = position.column
            clampCursor()
        }
    }

    // MARK: Visual mode

    var visualRange: (start: VimPosition, end: VimPosition) {
        let anchor = state.visualAnchor ?? cursor
        return anchor <= cursor ? (anchor, cursor) : (cursor, anchor)
    }

    mutating func exitVisual() {
        guard inVisual, let anchor = state.visualAnchor, bufferID != nil else {
            state.mode = .normal
            return
        }
        let (start, end) = anchor <= cursor ? (anchor, cursor) : (cursor, anchor)
        buffer.lastVisual = (buffer.mark(at: start), buffer.mark(at: end), state.mode == .visualLine)
        buffer.marks["<"] = buffer.mark(at: start)
        buffer.marks[">"] = buffer.mark(at: end)
        state.mode = .normal
        state.visualAnchor = nil
        clampCursor()
    }

    mutating func visualCommand() throws {
        try requireBuffer()
        let start = index
        var count = try parseCount()
        var register: Character?
        if peek() == .character("\"") {
            _ = try next()
            register = try nextCharacter()
            if let more = try parseCount() { count = (count ?? 1) * more }
        }
        let key = try next()
        let linewise = state.mode == .visualLine
        switch key {
        case .escape, .control("c"):
            exitVisual()
            return
        case .character("v"), .character("V"):
            let target: VimMode = key == .character("v") ? .visual : .visualLine
            if state.mode == target { exitVisual() } else { state.mode = target }
            return
        case .character("o"), .character("O"):
            if let anchor = state.visualAnchor {
                state.visualAnchor = cursor
                cursor = anchor
                window.curswant = anchor.column
            }
            return
        case .character(":"):
            let line = try readCommandLine()
            exitVisual()
            try ex("'<,'>" + line)
            return
        case .character("i"), .character("a"):
            if let objectKey = peek(), case .character = objectKey {
                _ = try next()
                let object = try textObject(key.character!, objectKey.character!, count: count ?? 1, visual: true)
                if state.visualAnchor == cursor || state.visualAnchor == nil {
                    state.visualAnchor = object.start
                } else if let anchor = state.visualAnchor, object.start < anchor {
                    state.visualAnchor = object.start
                }
                if object.linewise, objectKey.character == "p" {
                    cursor = .init(line: object.end.line, column: 0)
                    state.mode = .visualLine
                } else if object.linewise {
                    // A block whose brackets sit on their own lines selects whole lines characterwise.
                    state.visualAnchor = .init(line: object.start.line, column: 0)
                    cursor = .init(line: object.end.line, column: buffer.length(object.end.line))
                    state.mode = .visual
                } else {
                    cursor = object.lastCharacter
                }
                return
            }
            throw VimError.incompleteCommand
        case .character("I"), .character("A"):
            throw VimError.unsupportedCommand("blockwise Visual insert", offset: start)
        case .control("v"):
            throw VimError.unsupportedCommand("blockwise Visual mode", offset: start)
        case .character("g"):
            if peek() == .character("v") {
                _ = try next()
                return
            }
        default: break
        }
        if let character = key.character {
            var operatorName: VimOperator?
            var forceLinewise = linewise
            var changeKey: Character = character
            switch character {
            case "d", "x", "X", "D": operatorName = .delete
            case "c", "s": operatorName = .change
            case "y", "Y": operatorName = .yank
            case ">": operatorName = .shiftRight
            case "<": operatorName = .shiftLeft
            case "~": operatorName = .toggleCase
            case "u": operatorName = .lowercase
            case "U": operatorName = .uppercase
            case "J": operatorName = .join
            case "C", "S", "R": operatorName = .change
            case "r":
                changeKey = try nextCharacter()
                operatorName = .replaceCharacter
            case "p", "P":
                let range = visualOperatorRange(linewise: linewise)
                beginChange()
                exitVisual()
                try putOver(range, register: register, count: count ?? 1)
                state.dot = nil
                return
            case "g":
                let second = try nextCharacter()
                switch second {
                case "u": operatorName = .lowercase
                case "U": operatorName = .uppercase
                case "~": operatorName = .toggleCase
                case "J": operatorName = .joinRaw
                default: index -= 1
                }
            default: break
            }
            if ["X", "D", "Y", "C", "S", "R"].contains(character) { forceLinewise = true }
            if let operatorName {
                var range = visualOperatorRange(linewise: forceLinewise)
                if operatorName == .join || operatorName == .joinRaw, range.end.line == range.start.line {
                    range.end.line = min(buffer.lineCount - 1, range.start.line + 1)
                }
                beginChange()
                exitVisual()
                cursor = range.start
                try apply(operatorName, range: range, register: register, count: count ?? 1, replacement: changeKey)
                if operatorName != .yank { state.dot = nil }
                return
            }
        }
        index = start
        _ = try parseCount()
        let motionKey = try next()
        let motion = try self.motion(motionKey, count: count, operatorPending: false)
        moveCursor(motion)
    }

    func visualOperatorRange(linewise: Bool) -> VimRange {
        let (start, end) = visualRange
        if linewise {
            return .init(
                start: .init(line: start.line, column: 0), end: .init(line: end.line, column: 0), linewise: true)
        }
        // A selection ending on or past the last character includes the line break, as in Vim.
        if end.column >= buffer.length(end.line), end.line + 1 < buffer.lineCount {
            return .init(start: start, end: .init(line: end.line + 1, column: 0), linewise: false)
        }
        return .init(
            start: start, end: .init(line: end.line, column: min(end.column + 1, buffer.length(end.line))),
            linewise: false)
    }
}
