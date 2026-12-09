import Foundation

extension VimMachine {
    /// Execute one Ex command line, without the leading colon or Enter.
    mutating func ex(_ input: String) throws {
        var line = Substring(input)
        while line.first == ":" || line.first?.isWhitespace == true { line = line.dropFirst() }
        guard line.utf8.count <= VimLimits.input else { throw VimError.vimCapacity }
        if !line.isEmpty { state.lastEx = String(line) }
        var parser = VimExParser(text: String(line))
        let hasBuffer = bufferID != nil && state.buffers[bufferID!] != nil
        let range = try hasBuffer ? parser.range(self) : nil
        rawAddress = parser.rawUpper
        if !hasBuffer, parser.hadRange { throw VimError.missingBuffer }
        let name = parser.commandName()
        let bang = parser.bang()
        let argument = parser.rest()
        if name.isEmpty {
            guard let range else {
                if !argument.isEmpty { throw VimError.unsupportedCommand(argument, offset: nil) }
                return
            }
            pushJump()
            cursor = .init(line: range.upperBound, column: buffer.firstNonBlank(range.upperBound))
            clampCursor()
            return
        }
        if hasBuffer { beginChange() }
        try dispatchEx(name, bang: bang, argument: argument, range: range, explicitRange: parser.hadRange)
    }

    private mutating func lines(_ range: ClosedRange<Int>?) throws -> ClosedRange<Int> {
        try requireBuffer()
        return range ?? cursor.line...cursor.line
    }

    private mutating func dispatchEx(
        _ name: String, bang: Bool, argument: String, range: ClosedRange<Int>?, explicitRange: Bool
    ) throws {
        func matches(_ full: String, _ minimum: Int) -> Bool {
            name.count >= minimum && full.hasPrefix(name)
        }
        if name == "&" || name == "&&" || name == "~" {
            try requireBuffer()
            guard let last = state.lastSubstitute else { throw VimError.patternNotFound("no previous substitute") }
            let pattern = name == "~" ? (state.lastSearch?.pattern ?? last.pattern) : last.pattern
            let flags = (name == "&&" ? last.flags : "") + argument.filter { "gciIne".contains($0) }
            try substitute(
                pattern: pattern, replacement: last.replacement, flags: flags, range: try lines(range), countText: "")
            return
        }
        if name == ">" || name == "<" {
            let amount = 1 + argument.prefix { $0 == Character(name) }.count
            let rest = argument.drop { $0 == Character(name) }.trimmingCharacters(in: .whitespaces)
            var target = try lines(range)
            if let count = Int(rest) {
                target = target.upperBound...min(buffer.lineCount - 1, target.upperBound + count - 1)
            }
            for line in target { shift(line, by: (name == ">" ? 1 : -1) * amount) }
            noteChange(target.lowerBound, target.upperBound)
            cursor = .init(line: target.upperBound, column: buffer.firstNonBlank(target.upperBound))
            return
        }
        if name == "s" || matches("substitute", 2) {
            try requireBuffer()
            try substituteCommand(argument, range: try lines(range))
            return
        }
        if name == "g" || matches("global", 1) || name == "v" || matches("vglobal", 1) {
            try global(argument, inverse: bang || name.hasPrefix("v"), range: range ?? 0...(buffer.lineCount - 1))
            return
        }
        if name == "d" || matches("delete", 1) {
            let (register, count) = try registerAndCount(argument)
            var target = try lines(range)
            if let count { target = target.upperBound...min(buffer.lineCount - 1, target.upperBound + count - 1) }
            try delete(
                .init(
                    start: .init(line: target.lowerBound, column: 0), end: .init(line: target.upperBound, column: 0),
                    linewise: true), register: register)
            return
        }
        if name == "y" || matches("yank", 1) {
            let (register, count) = try registerAndCount(argument)
            var target = try lines(range)
            if let count { target = target.upperBound...min(buffer.lineCount - 1, target.upperBound + count - 1) }
            try storeRegister(
                buffer.lines[target].joined(separator: "\n") + "\n", kind: .linewise, register: register,
                deleting: false)
            return
        }
        if name == "m" || matches("move", 1) {
            try moveLines(try lines(range), to: try address(argument))
            return
        }
        if name == "t" || name == "co" || matches("copy", 2) {
            let target = try lines(range)
            let destination = try address(argument)
            let copied = Array(buffer.lines[target])
            buffer.replaceLines((destination + 1)..<(destination + 1), with: copied)
            let last = destination + copied.count
            noteChange(destination + 1, last)
            cursor = .init(line: last, column: buffer.firstNonBlank(last))
            buffer.recordChange(at: cursor)
            return
        }
        if name == "j" || matches("join", 1) {
            var target = try lines(range)
            if let count = Int(argument.trimmingCharacters(in: .whitespaces)) {
                target = target.upperBound...min(buffer.lineCount - 1, target.upperBound + count - 1)
            }
            let count = target.count == 1 ? 2 : target.count
            try join(from: target.lowerBound, count: count, spaces: !bang)
            cursor.column = buffer.firstNonBlank(cursor.line)
            return
        }
        if matches("normal", 4) {
            try normalLines(argument, range: range)
            return
        }
        if matches("sort", 3) {
            try sort(range ?? 0...(buffer.lineCount - 1), options: argument, reverse: bang)
            return
        }
        if name == "r" || matches("read", 1) {
            let path = try workspacePath(argument)
            guard let text = state.text(of: path) else { throw VimError.missingFile }
            var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            let after = (range?.upperBound ?? cursor.line) + 1
            buffer.replaceLines(after..<after, with: lines)
            noteChange(after, after + max(0, lines.count - 1))
            cursor = .init(
                line: min(after, buffer.lineCount - 1), column: buffer.firstNonBlank(min(after, buffer.lineCount - 1)))
            return
        }
        if matches("put", 2) {
            let register = argument.trimmingCharacters(in: .whitespaces).first
            let value = try readRegister(register)
            var lines = value.text.components(separatedBy: "\n")
            if value.kind == .linewise, lines.last == "" { lines.removeLast() }
            let line = range == nil ? cursor.line : (rawAddress ?? range!.upperBound)
            let after = max(0, bang ? line : line + 1)
            buffer.replaceLines(after..<after, with: lines)
            let last = after + lines.count - 1
            noteChange(after, last)
            cursor = .init(line: last, column: buffer.firstNonBlank(last))
            return
        }
        if name == "k" || matches("mark", 2) {
            guard let mark = argument.trimmingCharacters(in: .whitespaces).first else {
                throw VimError.invalidArgument("mark name")
            }
            let line = try lines(range).upperBound
            let saved = cursor
            cursor = .init(line: line, column: 0)
            try setMark(mark)
            cursor = saved
            return
        }
        if name == "p" || matches("print", 1) || name == "nu" || matches("number", 2) || name == "#" {
            let target = try lines(range)
            state.message = Self.bounded(target.map { "\($0 + 1)\t" + buffer.lines[$0] }.joined(separator: "\n"))
            cursor = .init(line: target.upperBound, column: buffer.firstNonBlank(target.upperBound))
            return
        }
        if name == "=" {
            state.message = String((range?.upperBound ?? buffer.lineCount - 1) + 1)
            return
        }
        if name == "u" || matches("undo", 1) {
            try undo(1)
            return
        }
        if matches("redo", 3) {
            try redo(1)
            return
        }
        if matches("nohlsearch", 3) {
            state.highlightSearch = false
            return
        }
        if matches("marks", 4) {
            try requireBuffer()
            let rows = buffer.marks.compactMap { name, mark -> String? in
                guard let position = buffer.resolve(mark) else { return nil }
                return "\(name) \(position.line + 1) \(position.column)"
            }.sorted()
            state.message = Self.bounded(rows.joined(separator: "\n"))
            return
        }
        if matches("registers", 3) || matches("display", 2) {
            let rows = state.registers.sorted { $0.key < $1.key }.map { name, value in
                "\"\(name) \(value.kind.rawValue) "
                    + String(value.text.prefix(80)).replacingOccurrences(of: "\n", with: "^J")
            }
            state.message = Self.bounded(rows.joined(separator: "\n"))
            return
        }
        if matches("jumps", 2) {
            let rows = window.jumps.enumerated().map { offset, jump in
                let line = state.buffers[jump.bufferID]?.lineIndex(of: jump.mark.lineID).map { String($0 + 1) } ?? "-"
                return
                    "\(offset == window.jumpIndex ? ">" : " ") \(state.buffers[jump.bufferID]?.path ?? jump.bufferID):\(line)"
            }
            state.message = Self.bounded(rows.joined(separator: "\n"))
            return
        }
        if matches("changes", 7) {
            try requireBuffer()
            state.message = Self.bounded(
                buffer.changes.compactMap { buffer.resolve($0) }.map { "\($0.line + 1):\($0.column)" }.joined(
                    separator: "\n"))
            return
        }
        if name == "w" || matches("write", 1) {
            guard argument.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw VimError.unsupportedCommand(":write to another file", offset: nil)
            }
            state.effects.append(.write)
            return
        }
        if matches("wall", 2) || matches("wqall", 3) || matches("xall", 2) {
            state.effects.append(.write)
            if name.hasPrefix("wq") || name.hasPrefix("xa") { closeAllWindows() }
            return
        }
        if name == "wq" || name == "x" || matches("xit", 1) || matches("exit", 3) {
            state.effects.append(.write)
            try closeWindow(force: true)
            return
        }
        if name == "q" || matches("quit", 1) || matches("close", 3) {
            try closeWindow(force: bang)
            return
        }
        if matches("qall", 2) || matches("quitall", 5) {
            closeAllWindows()
            return
        }
        if matches("only", 2) {
            try onlyWindow()
            return
        }
        if name == "e" || matches("edit", 1) {
            let path = argument.trimmingCharacters(in: .whitespaces)
            if path.isEmpty {
                try requireBuffer()
                if bang { try revertBuffer() }
                return
            }
            try openPath(try workspacePath(path))
            return
        }
        if matches("enew", 3) {
            window.bufferID = nil
            return
        }
        if name == "b" || matches("buffer", 1) {
            try switchBuffer(argument.trimmingCharacters(in: .whitespaces))
            return
        }
        if matches("bnext", 2) || matches("bprevious", 2) || matches("bNext", 2) {
            let count = Int(argument.trimmingCharacters(in: .whitespaces)) ?? 1
            try cycleBuffer(name.hasPrefix("bn") ? count : -count)
            return
        }
        if matches("bdelete", 2) || matches("bwipeout", 2) || matches("bunload", 3) {
            try deleteBuffer(argument.trimmingCharacters(in: .whitespaces))
            return
        }
        if name == "ls" || matches("buffers", 7) || matches("files", 5) {
            state.message = Self.bounded(bufferListing())
            return
        }
        if name == "sp" || matches("split", 2) || name == "vs" || matches("vsplit", 2) || name == "new"
            || matches("vnew", 3)
        {
            let orientation: VimSplitOrientation = name.hasPrefix("v") ? .vertical : .horizontal
            let path = argument.trimmingCharacters(in: .whitespaces)
            try split(
                orientation, path: path.isEmpty ? nil : try workspacePath(path),
                empty: name.hasSuffix("new") && path.isEmpty)
            return
        }
        if matches("tabnew", 4) || matches("tabedit", 4) {
            let path = argument.trimmingCharacters(in: .whitespaces)
            try openTab(path: path.isEmpty ? nil : try workspacePath(path))
            return
        }
        if matches("tabnext", 4) || matches("tabprevious", 4) || matches("tabNext", 4) {
            let value = Int(argument.trimmingCharacters(in: .whitespaces))
            if name.hasPrefix("tabn"), let value {
                try focusTab(index: value - 1)
            } else {
                try cycleTab(name.hasPrefix("tabn") ? (value ?? 1) : -(value ?? 1))
            }
            return
        }
        if matches("tabclose", 4) {
            try closeTab()
            return
        }
        if matches("tabonly", 4) {
            onlyTab()
            return
        }
        if matches("grep", 2) || matches("vimgrep", 3) {
            try grep(argument, regex: name.hasPrefix("vim"))
            return
        }
        if matches("cnext", 2) || matches("cprevious", 2) || matches("cNext", 2) || name == "cc" {
            guard !state.matches.isEmpty else { throw VimError.patternNotFound("no match list") }
            let value = Int(argument.trimmingCharacters(in: .whitespaces))
            if name == "cc" {
                state.matchIndex = max(0, min(state.matches.count - 1, (value ?? state.matchIndex + 1) - 1))
            } else {
                let delta = (value ?? 1) * (name.hasPrefix("cn") ? 1 : -1)
                state.matchIndex = max(0, min(state.matches.count - 1, state.matchIndex + delta))
            }
            try openMatch(state.matches[state.matchIndex])
            return
        }
        if matches("set", 2) || matches("let", 3) || name == "!" || matches("source", 2) || matches("call", 3) {
            throw VimError.unsupportedCommand(":" + name, offset: nil)
        }
        throw VimError.unsupportedCommand(":" + name, offset: nil)
    }

    static func bounded(_ text: String) -> String {
        guard text.utf8.count > VimLimits.resultBytes else { return text }
        var bytes = Array(text.utf8.prefix(VimLimits.resultBytes))
        while String(bytes: bytes, encoding: .utf8) == nil { bytes.removeLast() }
        return String(decoding: bytes, as: UTF8.self) + "\n…(truncated)"
    }

    private func registerAndCount(_ argument: String) throws -> (Character?, Int?) {
        var text = Substring(argument.trimmingCharacters(in: .whitespaces))
        var register: Character?
        if let first = text.first, !first.isNumber {
            register = first
            text = text.dropFirst().drop { $0 == " " }
        }
        guard text.isEmpty || Int(text) != nil else { throw VimError.invalidArgument("trailing characters: " + text) }
        return (register, Int(text))
    }

    private mutating func address(_ text: String) throws -> Int {
        var parser = VimExParser(text: text.trimmingCharacters(in: .whitespaces))
        guard try parser.range(self) != nil, let value = parser.rawUpper else { throw VimError.invalidRange }
        return value
    }

    private mutating func moveLines(_ range: ClosedRange<Int>, to destination: Int) throws {
        guard destination < range.lowerBound - 1 || destination >= range.upperBound else {
            if destination >= range.lowerBound, destination < range.upperBound { throw VimError.invalidRange }
            cursor = .init(line: range.upperBound, column: buffer.firstNonBlank(range.upperBound))
            return
        }
        let moved = Array(buffer.lines[range])
        var lines = buffer.lines
        lines.removeSubrange(range)
        let insertion = destination >= range.upperBound ? destination - range.count + 1 : destination + 1
        lines.insert(contentsOf: moved, at: insertion)
        let first = min(range.lowerBound, insertion)
        let last = max(range.upperBound, insertion + moved.count - 1)
        buffer.replaceLines(first..<(last + 1), with: Array(lines[first...last]))
        noteChange(first, last)
        let line = insertion + moved.count - 1
        cursor = .init(line: line, column: buffer.firstNonBlank(line))
        buffer.recordChange(at: cursor)
    }

    // MARK: Substitute

    private mutating func substituteCommand(_ argument: String, range: ClosedRange<Int>) throws {
        let text = argument.trimmingCharacters(in: .whitespaces)
        guard let delimiter = text.first, !delimiter.isLetter, !delimiter.isNumber, !"\\\"| ".contains(delimiter) else {
            guard let last = state.lastSubstitute else { throw VimError.patternNotFound("no previous substitute") }
            let flags = text.hasPrefix("&") ? last.flags + text.dropFirst() : text
            try substitute(
                pattern: last.pattern, replacement: last.replacement,
                flags: String(flags.prefix { "gciIne&".contains($0) }), range: range,
                countText: String(flags.drop { "gciIne&".contains($0) }))
            return
        }
        var parts: [String] = [""]
        var escaped = false
        for character in text.dropFirst() {
            if escaped {
                parts[parts.count - 1] += character == delimiter ? String(character) : "\\" + String(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == delimiter, parts.count < 3 {
                parts.append("")
            } else {
                parts[parts.count - 1].append(character)
            }
        }
        if escaped { parts[parts.count - 1] += "\\" }
        var pattern = parts[0]
        let replacement = parts.count > 1 ? parts[1] : ""
        let tail = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespaces) : ""
        var flags = String(tail.prefix { "gciIne&".contains($0) })
        let countText = String(tail.dropFirst(flags.count)).trimmingCharacters(in: .whitespaces)
        if flags.hasPrefix("&") { flags = (state.lastSubstitute?.flags ?? "") + flags.dropFirst() }
        if pattern.isEmpty {
            guard let last = state.lastSearch?.pattern ?? state.lastSubstitute?.pattern else {
                throw VimError.patternNotFound("no previous pattern")
            }
            pattern = last
        }
        let resolved = VimPattern.resolvingTilde(replacement, previous: state.lastReplacement)
        try substitute(pattern: pattern, replacement: resolved, flags: flags, range: range, countText: countText)
    }

    mutating func substitute(
        pattern: String, replacement: String, flags: String, range: ClosedRange<Int>, countText: String
    ) throws {
        if flags.contains("c") { throw VimError.unsupportedCommand("confirm flag", offset: nil) }
        var target = range
        if !countText.isEmpty {
            guard let count = Int(countText), count > 0 else { throw VimError.invalidArgument("substitute count") }
            target = range.upperBound...min(buffer.lineCount - 1, range.upperBound + count - 1)
        }
        let ignoreCase = flags.contains("i") && !flags.contains("I")
        let compiled = try VimPattern(pattern, ignoreCase: ignoreCase, previousReplacement: state.lastReplacement)
        state.lastSubstitute = .init(
            pattern: pattern, replacement: replacement, flags: flags.replacingOccurrences(of: "&", with: ""))
        state.lastReplacement = replacement
        state.lastSearch = .init(pattern: pattern, forward: true, offset: "")
        state.registers["/"] = .init(text: pattern, kind: .characterwise)
        let ids = buffer.lineIDs[target]
        var total = 0
        var linesChanged = 0
        var lastLine: Int?
        for id in ids {
            try tick()
            guard let line = buffer.lineIndex(of: id) else { continue }
            let text = buffer.lines[line]
            var found = compiled.matches(in: text)
            if found.isEmpty { continue }
            if !flags.contains("g") { found = [found[0]] }
            total += found.count
            linesChanged += 1
            lastLine = line
            if flags.contains("n") { continue }
            var characters = Array(text)
            for match in found.reversed() {
                let value = VimPattern.expand(replacement, match: match, previous: nil)
                characters.replaceSubrange(match.range, with: Array(value))
            }
            let newLines = String(characters).components(separatedBy: "\n")
            buffer.replaceLines(line..<(line + 1), with: newLines)
            lastLine = line + newLines.count - 1
            noteChange(line, line + newLines.count - 1)
        }
        guard total > 0 else {
            if flags.contains("e") { return }
            throw VimError.patternNotFound(pattern)
        }
        state.message =
            flags.contains("n")
            ? "\(total) match\(total == 1 ? "" : "es") on \(linesChanged) line\(linesChanged == 1 ? "" : "s")"
            : "\(total) substitution\(total == 1 ? "" : "s") on \(linesChanged) line\(linesChanged == 1 ? "" : "s")"
        if let lastLine, !flags.contains("n") {
            cursor = .init(line: lastLine, column: buffer.firstNonBlank(lastLine))
            buffer.recordChange(at: cursor)
            clampCursor()
        }
    }

    // MARK: Global and normal

    private mutating func global(_ argument: String, inverse: Bool, range: ClosedRange<Int>) throws {
        try requireBuffer()
        let text = argument.trimmingCharacters(in: .whitespaces)
        guard let delimiter = text.first, !delimiter.isLetter, !delimiter.isNumber, delimiter != "\\", delimiter != "\""
        else {
            throw VimError.invalidArgument("expected :g/pattern/command")
        }
        var pattern = ""
        var command = ""
        var escaped = false
        var inCommand = false
        for character in text.dropFirst() {
            if inCommand {
                command.append(character)
            } else if escaped {
                pattern += character == delimiter ? String(character) : "\\" + String(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == delimiter {
                inCommand = true
            } else {
                pattern.append(character)
            }
        }
        if pattern.isEmpty, let last = state.lastSearch?.pattern { pattern = last }
        let compiled = try compiled(pattern)
        state.lastSearch = .init(pattern: pattern, forward: true, offset: "")
        let marked = range.filter { compiled.matches(in: buffer.lines[$0]).isEmpty == inverse }.map {
            buffer.lineIDs[$0]
        }
        guard !marked.isEmpty else { throw VimError.patternNotFound(pattern) }
        if command.trimmingCharacters(in: .whitespaces).isEmpty { command = "p" }
        var printed: [String] = []
        let activeBuffer = bufferID
        for id in marked {
            try tick()
            guard bufferID == activeBuffer, let line = buffer.lineIndex(of: id) else { continue }
            cursor = .init(line: line, column: 0)
            try ex(command)
            if let message = state.message, command.hasPrefix("p") || command.hasPrefix("nu") || command == "#" {
                printed.append(message)
            }
        }
        if !printed.isEmpty { state.message = Self.bounded(printed.joined(separator: "\n")) }
    }

    private mutating func normalLines(_ argument: String, range: ClosedRange<Int>?) throws {
        var text = Substring(argument)
        if text.first == " " { text = text.dropFirst() }
        let input = try VimKeyNotation.parse(String(text))
        let targets = range.map { Array($0).map { buffer.lineIDs[$0] } }
        func runOnce() throws {
            let savedKeys = keys
            let savedIndex = index
            let savedStart = changeStart
            keys = input
            index = 0
            defer {
                keys = savedKeys
                index = savedIndex
                changeStart = savedStart
            }
            while index < keys.count {
                if insertSession != nil {
                    try insertKey(try next())
                } else if inVisual {
                    try visualCommand()
                } else {
                    try normalCommand()
                }
            }
            if insertSession != nil { try leaveInsert() }
            if inVisual { exitVisual() }
        }
        guard let targets else {
            try runOnce()
            return
        }
        for id in targets {
            guard let line = buffer.lineIndex(of: id) else { continue }
            cursor = .init(line: line, column: 0)
            do { try runOnce() } catch let error as VimError where targets.count > 1 {
                if case .commandLimit = error { throw error }
                if insertSession != nil { try leaveInsert() }
                if inVisual { exitVisual() }
            }
        }
    }

    private mutating func sort(_ range: ClosedRange<Int>, options: String, reverse: Bool) throws {
        try requireBuffer()
        let flags = options.trimmingCharacters(in: .whitespaces)
        guard flags.allSatisfy({ "inu ".contains($0) }) else {
            throw VimError.unsupportedCommand(":sort " + flags, offset: nil)
        }
        var lines = Array(buffer.lines[range])
        let ignoreCase = flags.contains("i")
        if flags.contains("n") {
            func number(_ line: String) -> Int? {
                guard let match = line.range(of: "-?[0-9]+", options: .regularExpression) else { return nil }
                return Int(line[match])
            }
            lines = lines.enumerated().sorted { lhs, rhs in
                let left = number(lhs.element) ?? Int.min
                let right = number(rhs.element) ?? Int.min
                return left != right ? left < right : lhs.offset < rhs.offset
            }.map(\.element)
        } else {
            lines = lines.enumerated().sorted { lhs, rhs in
                let left = ignoreCase ? lhs.element.lowercased() : lhs.element
                let right = ignoreCase ? rhs.element.lowercased() : rhs.element
                if left != right {
                    return Array(left.unicodeScalars).lexicographicallyPrecedes(Array(right.unicodeScalars))
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
        if reverse { lines.reverse() }
        if flags.contains("u") {
            var unique: [String] = []
            for line in lines
            where unique.last.map({ ignoreCase ? $0.lowercased() != line.lowercased() : $0 != line }) ?? true {
                unique.append(line)
            }
            lines = unique
        }
        buffer.replaceLines(range.lowerBound..<(range.upperBound + 1), with: lines)
        noteChange(range.lowerBound, range.lowerBound + lines.count - 1)
        cursor = .init(line: range.lowerBound, column: 0)
        buffer.recordChange(at: cursor)
    }

    // MARK: Files and matches

    func workspacePath(_ raw: String) throws -> String {
        var path = raw.trimmingCharacters(in: .whitespaces)
        while path.hasPrefix("./") { path.removeFirst(2) }
        guard VimPaths.isFile(path) else { throw VimError.invalidPath }
        return path
    }

    mutating func grep(_ argument: String, regex: Bool) throws {
        var text = argument.trimmingCharacters(in: .whitespaces)
        var prefix: String?
        if regex, let delimiter = text.first, !delimiter.isLetter {
            let body = text.dropFirst()
            guard let close = body.firstIndex(of: delimiter) else {
                throw VimError.invalidArgument("expected :vimgrep /pattern/ [path]")
            }
            let rest = body[body.index(after: close)...].drop { "gj".contains($0) }.trimmingCharacters(in: .whitespaces)
            prefix = rest.isEmpty || rest == "**" || rest == "**/*" ? nil : rest
            text = String(body[..<close])
        }
        let first = state.counters["vim_match"] ?? 0
        let results = try VimFileSearch.search(
            files: state.textFiles, query: text, path: prefix, caseSensitive: true, regex: regex,
            revision: { revisionToken(for: $0) }, firstID: first)
        state.counters["vim_match"] = first + results.matches.count
        guard !results.matches.isEmpty else { throw VimError.patternNotFound(text) }
        state.matches = results.matches
        state.matchIndex = 0
        state.message =
            "\(results.total) match\(results.total == 1 ? "" : "es")" + (results.truncated ? " (list truncated)" : "")
        try openMatch(results.matches[0])
    }

    func revisionToken(for path: String) -> String {
        if let buffer = state.buffer(for: path) { return buffer.id + ":" + String(buffer.revision) }
        return "file:" + String(state.files[path]?.utf8.count ?? 0) + ":"
            + String(VimMachine.digest(state.files[path] ?? ""))
    }

    /// A stable FNV-1a digest; `hashValue` is randomized per process.
    static func digest(_ text: String) -> UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x100_0000_01b3
        }
        return value
    }

    mutating func openMatch(_ match: VimMatchItem) throws {
        guard state.text(of: match.path) != nil else { throw VimError.staleMatch }
        guard revisionToken(for: match.path) == match.revision else { throw VimError.staleMatch }
        try openPath(match.path)
        pushJump()
        cursor = .init(line: min(match.line - 1, buffer.lineCount - 1), column: match.column - 1)
        window.curswant = cursor.column
        clampCursor()
    }

    mutating func openFileUnderCursor() throws {
        let characters = buffer.characters(cursor.line)
        guard !characters.isEmpty else { throw VimError.missingFile }
        let allowed: (Character) -> Bool = { $0.isASCII && ($0.isLetter || $0.isNumber || "._-/".contains($0)) }
        var lower = min(cursor.column, characters.count - 1)
        var upper = lower
        guard allowed(characters[lower]) else { throw VimError.missingFile }
        while lower > 0, allowed(characters[lower - 1]) { lower -= 1 }
        while upper + 1 < characters.count, allowed(characters[upper + 1]) { upper += 1 }
        var name = String(characters[lower...upper])
        let directory = (buffer.path as NSString).deletingLastPathComponent
        if !directory.isEmpty, state.text(of: name) == nil { name = VimPaths.normalize(directory + "/" + name) ?? name }
        guard state.text(of: name) != nil else { throw VimError.missingFile }
        try openPath(name)
    }
}

/// Parses an Ex line incrementally: range, command name, bang and argument.
struct VimExParser {
    let characters: [Character]
    var index = 0
    var hadRange = false
    /// The last address before clamping; line 0 is -1 and means "before the first line".
    var rawUpper: Int?

    init(text: String) { characters = Array(text) }

    mutating func skipBlanks() { while index < characters.count, characters[index] == " " { index += 1 } }

    mutating func range(_ machine: VimMachine) throws -> ClosedRange<Int>? {
        skipBlanks()
        if index < characters.count, characters[index] == "%" {
            index += 1
            hadRange = true
            return 0...(machine.buffer.lineCount - 1)
        }
        var addresses: [Int] = []
        var current = machine.cursor.line
        while true {
            skipBlanks()
            guard var value = try addressValue(machine, current: current) else {
                if index < characters.count, characters[index] == "," || characters[index] == ";",
                    !addresses.isEmpty || true
                {
                    // A missing address in a range means the current line.
                    addresses.append(current)
                    hadRange = true
                    if characters[index] == ";" { current = addresses.last! }
                    index += 1
                    continue
                }
                break
            }
            value = try offsets(value)
            addresses.append(value)
            hadRange = true
            skipBlanks()
            if index < characters.count, characters[index] == "," || characters[index] == ";" {
                if characters[index] == ";" { current = value }
                index += 1
                if index >= characters.count || !(characters[index].isNumber || ".$'/?+-\\".contains(characters[index]))
                {
                    addresses.append(current)
                    break
                }
                continue
            }
            break
        }
        guard !addresses.isEmpty else { return nil }
        let lineCount = machine.buffer.lineCount
        let lower = addresses.count >= 2 ? addresses[addresses.count - 2] : addresses[addresses.count - 1]
        let upper = addresses[addresses.count - 1]
        rawUpper = upper
        guard lower >= -1, upper >= -1, lower < lineCount, upper < lineCount else { throw VimError.invalidRange }
        let first = max(0, min(lower, upper))
        let last = max(0, max(lower, upper))
        return first...last
    }

    private mutating func addressValue(_ machine: VimMachine, current: Int) throws -> Int? {
        guard index < characters.count else { return nil }
        let character = characters[index]
        switch character {
        case ".":
            index += 1
            return current
        case "$":
            index += 1
            return machine.buffer.lineCount - 1
        case "0"..."9":
            var value = 0
            while index < characters.count, let digit = characters[index].wholeNumberValue, characters[index].isASCII {
                value = value * 10 + digit
                index += 1
            }
            return value - 1
        case "'":
            guard index + 1 < characters.count else { throw VimError.invalidRange }
            let name = characters[index + 1]
            index += 2
            return try machine.markPosition(name).line
        case "/", "?":
            index += 1
            var pattern = ""
            var escaped = false
            while index < characters.count {
                let value = characters[index]
                index += 1
                if escaped {
                    pattern += value == character ? String(value) : "\\" + String(value)
                    escaped = false
                } else if value == "\\" {
                    escaped = true
                } else if value == character {
                    break
                } else {
                    pattern.append(value)
                }
            }
            if pattern.isEmpty, let last = machine.state.lastSearch?.pattern { pattern = last }
            let compiled = try VimPattern(pattern, previousReplacement: machine.state.lastReplacement)
            let count = machine.buffer.lineCount
            for step in 1...count {
                let line = character == "/" ? (current + step) % count : ((current - step) % count + count) % count
                if !compiled.matches(in: machine.buffer.lines[line]).isEmpty { return line }
            }
            throw VimError.patternNotFound(pattern)
        case "+", "-":
            return current
        default:
            return nil
        }
    }

    private mutating func offsets(_ value: Int) throws -> Int {
        var result = value
        while index < characters.count,
            characters[index] == "+" || characters[index] == "-" || characters[index].isNumber
        {
            if characters[index].isNumber {
                // A bare number after an address adds to it.
                var amount = 0
                while index < characters.count, let digit = characters[index].wholeNumberValue {
                    amount = amount * 10 + digit
                    index += 1
                }
                result += amount
                continue
            }
            let sign = characters[index] == "+" ? 1 : -1
            index += 1
            var amount = 0
            var digits = false
            while index < characters.count, let digit = characters[index].wholeNumberValue, characters[index].isASCII {
                amount = amount * 10 + digit
                index += 1
                digits = true
            }
            result += sign * (digits ? amount : 1)
        }
        return result
    }

    mutating func commandName() -> String {
        skipBlanks()
        guard index < characters.count else { return "" }
        let first = characters[index]
        if first == "&" {
            index += 1
            if index < characters.count, characters[index] == "&" {
                index += 1
                return "&&"
            }
            return "&"
        }
        if "<>~=#!".contains(first) {
            index += 1
            return String(first)
        }
        var name = ""
        while index < characters.count, characters[index].isLetter, characters[index].isASCII {
            name.append(characters[index])
            index += 1
            // "s", "g" and "v" accept a delimiter immediately after the name.
            if ["s", "g", "v", "k"].contains(name), index < characters.count,
                !characters[index].isLetter
                    || (name == "k" && characters[index].isLetter)
            {
                break
            }
        }
        return name
    }

    mutating func bang() -> Bool {
        guard index < characters.count, characters[index] == "!" else { return false }
        index += 1
        return true
    }

    mutating func rest() -> String {
        let value = String(characters[min(index, characters.count)...])
        index = characters.count
        return value.hasPrefix(" ") ? String(value.dropFirst()) : value
    }
}
