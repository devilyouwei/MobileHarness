import Foundation

/// Vim.Files operations: tree navigation, structural changes and cross-file search.
extension VimService {
    func files(_ function: String, args: [String: String], session: inout VimSession) async throws -> String {
        switch function {
        case "listFiles":
            let path = try directoryArgument(args["path"], in: session.state)
            var entries = VimObservation.children(of: path, in: session.state)
            if let after = args["after"], let index = entries.firstIndex(where: { $0.path == after }) {
                entries.removeFirst(index + 1)
            }
            let page = Array(entries.prefix(VimLimits.resultEntries))
            let rows = page.map { row -> [String: String] in
                var value = ["path": row.path, "kind": row.kind]
                if let bytes = row.bytes { value["bytes"] = String(bytes) }
                return value
            }
            var result: [String: AnyEncodable] = [
                "treeRevision": .init(session.treeRevision), "path": .init(path), "entries": .init(rows),
            ]
            if page.count < entries.count, let last = page.last { result["next"] = .init(last.path) }
            return try encode(result)
        case "showTree":
            let root = try directoryArgument(args["path"], in: session.state)
            let depth =
                try args["depth"].map { value -> Int in
                    guard let depth = Int(value), (1...8).contains(depth) else {
                        throw VimError.invalidArgument("depth must be between 1 and 8")
                    }
                    return depth
                } ?? 2
            func expand(_ directory: String, level: Int) {
                for child in VimObservation.children(of: directory, in: session.state) where child.kind == "directory" {
                    guard level + 1 < depth else { continue }
                    session.expanded.insert(child.path)
                    expand(child.path, level: level + 1)
                }
            }
            expand(root, level: 0)
            session.treeRoot = root
            session.selectedPath = root
            session.sequence += 1
            sessions[session.editorID] = session
            publish(session.editorID)
            return try encode(VimObservation.tree(session, after: args["after"]))
        case "setDirectoryExpanded":
            try checkTree(args, session)
            let path = try directoryArgument(args["path"], in: session.state)
            guard let raw = args["expanded"], let expanded = Bool(raw) else {
                throw VimError.invalidArgument("expanded must be true or false")
            }
            if expanded { session.expanded.insert(path) } else { session.expanded.remove(path) }
            session.selectedPath = path
            session.sequence += 1
            sessions[session.editorID] = session
            publish(session.editorID)
            return try encode(VimObservation.tree(session))
        case "createFile":
            try checkTree(args, session)
            let path = try VimMachine.path(try required(args, "path", limit: 1024))
            guard !exists(path, in: session.state) else { throw VimError.existingFile }
            try checkParents(path, in: session.state)
            var machine = session.machine()
            machine.state.files[path] = ""
            machine.state.changedPaths.insert(path)
            session.treeRevision += 1
            session.selectedPath = path
            return try await commit(&session, machine, operation: "createFile")
        case "createDirectory":
            try checkTree(args, session)
            let path = try directory(try required(args, "path", limit: 1024))
            guard !exists(path, in: session.state) else { throw VimError.existingFile }
            try checkParents(path, in: session.state)
            try await workspace.changeDirectories(editorID: session.editorID, create: [path], remove: [])
            session.generation += 1
            session.state.directories.insert(path)
            for parent in VimPaths.parents(path) { session.state.directories.insert(parent) }
            session.treeRevision += 1
            session.selectedPath = path
            return try await commit(&session, session.machine(), operation: "createDirectory")
        case "moveFile":
            try checkTree(args, session)
            let path = try VimMachine.path(try required(args, "path", limit: 1024))
            let destination = try VimMachine.path(try required(args, "destination", limit: 1024))
            guard session.state.binaryFiles[path] == nil else {
                throw VimError.invalidArgument("binary files cannot be moved by Vim")
            }
            guard let text = session.state.text(of: path) else { throw VimError.missingFile }
            guard !exists(destination, in: session.state) else { throw VimError.existingFile }
            try checkParents(destination, in: session.state)
            var machine = session.machine()
            machine.state.files[path] = nil
            machine.state.files[destination] = text
            if let id = machine.state.buffer(for: path)?.id { machine.state.buffers[id]?.path = destination }
            if machine.state.entry == path { machine.state.entry = destination }
            session.treeRevision += 1
            session.selectedPath = destination
            return try await commit(&session, machine, operation: "moveFile")
        case "moveDirectory":
            try checkTree(args, session)
            let path = try directoryArgument(try required(args, "path", limit: 1024), in: session.state)
            let destination = try directory(try required(args, "destination", limit: 1024))
            guard path != ".", !VimPaths.contains(path, destination) else {
                throw VimError.invalidArgument("cannot move a directory into itself")
            }
            guard !exists(destination, in: session.state) else { throw VimError.existingFile }
            try checkParents(destination, in: session.state)
            guard !session.state.binaryFiles.keys.contains(where: { VimPaths.contains(path, $0) }) else {
                throw VimError.invalidArgument("directories holding binary files cannot be moved by Vim")
            }
            var machine = session.machine()
            func moved(_ value: String) -> String { destination + value.dropFirst(path.count) }
            for (file, text) in machine.state.textFiles where VimPaths.contains(path, file) {
                machine.state.files[file] = nil
                machine.state.files[moved(file)] = text
                if let id = machine.state.buffer(for: file)?.id { machine.state.buffers[id]?.path = moved(file) }
            }
            if VimPaths.contains(path, machine.state.entry) { machine.state.entry = moved(machine.state.entry) }
            let subdirectories = machine.state.directories.filter { VimPaths.contains(path, $0) }
            let created = [destination] + subdirectories.filter { $0 != path }.map(moved)
            session.treeRevision += 1
            session.selectedPath = destination
            let receipt = try await commit(&session, machine, operation: "moveDirectory")
            session = sessions[session.editorID] ?? session
            try await workspace.changeDirectories(editorID: session.editorID, create: created, remove: [path])
            session.generation += 1
            session.state.directories.subtract(subdirectories)
            session.state.directories.formUnion(created)
            for parent in VimPaths.parents(destination) { session.state.directories.insert(parent) }
            expandedMove(&session, from: path, to: destination)
            sessions[session.editorID] = session
            publish(session.editorID)
            return receipt
        case "deleteFile":
            try checkTree(args, session)
            let path = try VimMachine.path(try required(args, "path", limit: 1024))
            guard path != session.state.entry else { throw VimError.protectedEntry }
            guard session.state.binaryFiles[path] == nil else {
                throw VimError.invalidArgument("binary files cannot be deleted by Vim")
            }
            guard session.state.text(of: path) != nil else { throw VimError.missingFile }
            var machine = session.machine()
            if let id = machine.state.buffer(for: path)?.id { machine.unloadBuffer(id) }
            machine.state.files[path] = nil
            session.treeRevision += 1
            session.selectedPath =
                (path as NSString).deletingLastPathComponent.isEmpty
                ? "." : (path as NSString).deletingLastPathComponent
            return try await commit(&session, machine, operation: "deleteFile")
        case "deleteTree":
            try checkTree(args, session)
            let path = try directoryArgument(try required(args, "path", limit: 1024), in: session.state)
            guard path != "." else { throw VimError.invalidArgument("the workspace root cannot be deleted") }
            guard !VimPaths.contains(path, session.state.entry) else { throw VimError.protectedEntry }
            guard !session.state.binaryFiles.keys.contains(where: { VimPaths.contains(path, $0) }) else {
                throw VimError.invalidArgument("directories holding binary files cannot be deleted by Vim")
            }
            var machine = session.machine()
            var removed: [String] = []
            for file in machine.state.textFiles.keys where VimPaths.contains(path, file) {
                if let id = machine.state.buffer(for: file)?.id { machine.unloadBuffer(id) }
                machine.state.files[file] = nil
                removed.append(file)
            }
            session.treeRevision += 1
            session.selectedPath = "."
            _ = try await commit(&session, machine, operation: "deleteTree")
            session = sessions[session.editorID] ?? session
            try await workspace.changeDirectories(editorID: session.editorID, create: [], remove: [path])
            session.generation += 1
            session.state.directories = session.state.directories.filter { !VimPaths.contains(path, $0) }
            session.expanded = session.expanded.filter { !VimPaths.contains(path, $0) }
            if VimPaths.contains(path, session.treeRoot) { session.treeRoot = "." }
            sessions[session.editorID] = session
            publish(session.editorID)
            return try encode([
                "operation": AnyEncodable("deleteTree"), "treeRevision": .init(session.treeRevision),
                "removed": .init(Array(removed.sorted().prefix(VimLimits.resultEntries))),
                "removedCount": .init(removed.count),
            ])
        case "viewLines":
            return try viewLines(args, session: &session)
        case "replaceText":
            return try await replaceText(args, session: &session)
        case "findText":
            let query = try required(args, "query", limit: 1024)
            switch args["type"] {
            case nil, "content": break
            case "filename": return try findFiles(query, args: args, session: session)
            default: throw VimError.invalidArgument("type must be content or filename")
            }
            let prefix = try args["path"].map { value -> String in
                let path = VimPaths.normalize(value) ?? ""
                guard path.isEmpty || path == "." || exists(path, in: session.state) else { throw VimError.missingFile }
                return path.isEmpty ? "." : path
            }
            let caseSensitive: Bool
            switch args["caseSensitive"] {
            case nil, "true": caseSensitive = true
            case "false": caseSensitive = false
            default: throw VimError.invalidArgument("caseSensitive must be true or false")
            }
            let offset =
                try args["after"].map { value -> Int in
                    guard let offset = Int(value), offset >= 0 else {
                        throw VimError.invalidArgument("after must be an offset")
                    }
                    return offset
                } ?? 0
            let machine = session.machine()
            let first = session.state.counters["vim_match"] ?? 0
            let found = try VimFileSearch.search(
                files: session.state.textFiles, query: query, path: prefix == "." ? nil : prefix,
                caseSensitive: caseSensitive, regex: false, revision: { machine.revisionToken(for: $0) },
                firstID: first, limit: offset + VimLimits.resultEntries)
            let page = Array(found.matches.dropFirst(offset))
            session.state.counters["vim_match"] = first + found.matches.count
            session.state.matches = page
            session.state.matchIndex = 0
            session.sequence += 1
            sessions[session.editorID] = session
            publish(session.editorID)
            var result: [String: AnyEncodable] = [
                "matches": .init(
                    page.map {
                        [
                            "matchID": $0.matchID, "path": $0.path, "line": String($0.line),
                            "column": String($0.column), "text": $0.text,
                        ]
                    }),
                "total": .init(found.total), "truncated": .init(found.truncated),
            ]
            if found.truncated || offset + page.count < found.total {
                result["next"] = .init(String(offset + page.count))
            }
            return try encode(result)
        case "openMatch":
            let id = try required(args, "matchID", limit: 64)
            guard let match = session.state.matches.first(where: { $0.matchID == id }) else {
                throw VimError.staleMatch
            }
            var machine = session.machine()
            try machine.openMatch(match)
            return try await commit(&session, machine, operation: "openMatch")
        default:
            throw VimError.unsupportedCommand(function, offset: nil)
        }
    }

    /// Files whose name (or whole path, when the query holds `/`) matches a case-insensitive glob.
    private func findFiles(_ query: String, args: [String: String], session: VimSession) throws -> String {
        let scope = try args["path"].map { value -> String in
            let path = VimPaths.normalize(value) ?? "."
            guard path == "." || exists(path, in: session.state) else { throw VimError.missingFile }
            return path
        }
        let offset =
            try args["after"].map { value -> Int in
                guard let offset = Int(value), offset >= 0 else {
                    throw VimError.invalidArgument("after must be an offset")
                }
                return offset
            } ?? 0
        let state = session.state
        let paths = Set(state.textFiles.keys).union(state.binaryFiles.keys).sorted().filter { path in
            (scope == nil || scope == "." || VimPaths.contains(scope!, path))
                && VimFileSearch.globMatches(query, path: path)
        }
        let page = Array(paths.dropFirst(offset).prefix(VimLimits.resultEntries))
        var result: [String: AnyEncodable] = [
            "files": .init(
                page.map { path -> [String: String] in
                    let binary = state.binaryFiles[path]
                    var row = ["path": path, "kind": binary == nil ? "file" : "binary"]
                    if let bytes = binary ?? state.textFiles[path]?.utf8.count { row["bytes"] = String(bytes) }
                    return row
                }),
            "total": .init(paths.count),
        ]
        if offset + page.count < paths.count { result["next"] = .init(String(offset + page.count)) }
        return try encode(result)
    }

    /// Numbered lines of one text file, including unsaved buffer text. Reading moves no cursor and needs no reference.
    private func viewLines(_ args: [String: String], session: inout VimSession) throws -> String {
        let state = session.machineState
        let path: String
        if let raw = args["path"] {
            path = try VimMachine.path(raw)
        } else if let active = state.tabs.indices.contains(state.activeTab)
            ? state.tabs[state.activeTab].activeWindowID.flatMap({ state.windows[$0]?.bufferID })
                .flatMap({ state.buffers[$0]?.path }) : nil
        {
            path = active
        } else {
            throw VimError.missingBuffer
        }
        guard let text = state.textFiles[path] else { throw VimError.missingFile }
        func integer(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
            guard let raw = args[key] else { return fallback }
            guard let value = Int(raw), range.contains(value) else {
                throw VimError.invalidArgument("\(key) must be between \(range.lowerBound) and \(range.upperBound)")
            }
            return value
        }
        var lines = (text as NSString).components(separatedBy: "\n")
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        let first = try integer("line", 1, 1...max(1, lines.count))
        // A larger count reads the ceiling; `next` tells the caller where to continue.
        let count = min(try integer("count", VimLimits.readLines, 1...Int.max), VimLimits.maximumReadLines)
        var rows: [String] = []
        var spans: [NSRange] = []
        var offset = lines.prefix(first - 1).reduce(0) { $0 + $1.utf16.count + 1 }
        var previousLineComplete = false
        var bytes = 0
        var last = first - 1
        for index in (first - 1)..<min(lines.count, first - 1 + count) {
            let line = lines[index]
            let limit = 400
            let body = line.count > limit ? String(line.prefix(limit)) + "…(+\(line.count - limit) characters)" : line
            let row = "\(index + 1)\t" + body
            guard rows.isEmpty || bytes + row.utf8.count + 1 <= VimLimits.readBytes else { break }
            let visible = line.prefix(limit).utf16.count
            if previousLineComplete, let previous = spans.popLast() {
                spans.append(NSRange(location: previous.location, length: offset + visible - previous.location))
            } else {
                spans.append(NSRange(location: offset, length: visible))
            }
            previousLineComplete = visible == line.utf16.count
            offset += line.utf16.count + 1
            rows.append(row)
            bytes += row.utf8.count + 1
            last = index + 1
        }
        var result: [String: AnyEncodable] = [
            "path": .init(path), "firstLine": .init(first), "lastLine": .init(last), "lineCount": .init(lines.count),
            "revision": .init(session.machine().revisionToken(for: path)), "text": .init(rows.joined(separator: "\n")),
        ]
        result["reference"] = .init(session.rememberRead(path: path, digest: VimMachine.digest(text), spans: spans))
        sessions[session.editorID] = session
        if last < lines.count { result["next"] = .init(last + 1) }
        return try encode(result)
    }

    /// Match within the source intervals actually returned by viewLines, including overlapping occurrences.
    private func replaceText(_ args: [String: String], session: inout VimSession) async throws -> String {
        let path = try VimMachine.path(try required(args, "path", limit: 1024))
        var machine = session.machine()
        guard !session.readOnly else { throw VimError.readOnly }
        guard let read = session.reads.first(where: { $0.id == args["reference"] }), read.path == path,
            let source = machine.state.text(of: path), read.digest == VimMachine.digest(source)
        else { throw VimError.staleReadReference }
        let old = try required(args, "oldText", limit: VimLimits.input)
        guard let new = args["newText"], new.utf8.count <= VimLimits.input else {
            throw VimError.invalidArgument("newText")
        }
        let text = source as NSString
        var match: NSRange?
        for span in read.spans {
            var remaining = span
            while remaining.length > 0 {
                let found = text.range(of: old, options: .literal, range: remaining)
                guard found.location != NSNotFound else { break }
                guard match == nil else { throw VimError.ambiguousMatch }
                match = found
                let next = found.location + 1
                remaining = NSRange(location: next, length: NSMaxRange(span) - next)
            }
        }
        guard let match else { throw VimError.notFound }
        let start = (text.substring(to: match.location) as NSString).components(separatedBy: "\n").count
        if !old.utf8.elementsEqual(new.utf8) {
            let updated = text.replacingCharacters(in: match, with: new)
            try machine.replaceBufferText(path: path, source: source, updated: updated, line: start)
        }
        let last =
            start
            + max(
                (old as NSString).components(separatedBy: "\n").count,
                (new as NSString).components(separatedBy: "\n").count) - 1
        machine.changedRanges[path] = start...last
        return try await commit(&session, machine, operation: "replaceText", target: path)
    }

    private func checkTree(_ args: [String: String], _ session: VimSession) throws {
        guard let raw = args["treeRevision"], let revision = Int(raw), revision == session.treeRevision else {
            throw VimError.staleTree
        }
    }

    private func directory(_ raw: String) throws -> String {
        guard let path = VimPaths.normalize(raw.trimmingCharacters(in: .whitespaces)), VimPaths.isDirectory(path) else {
            throw VimError.invalidPath
        }
        return path
    }

    /// A directory path that exists, or the root for nil, empty or ".".
    private func directoryArgument(_ raw: String?, in state: VimEditorState) throws -> String {
        guard let raw, let path = VimPaths.normalize(raw.trimmingCharacters(in: .whitespaces)), !path.isEmpty,
            path != "."
        else {
            return "."
        }
        guard VimPaths.isDirectory(path), isDirectory(path, in: state) else { throw VimError.missingFile }
        return path
    }

    func isDirectory(_ path: String, in state: VimEditorState) -> Bool {
        state.directories.contains(path) || state.textFiles.keys.contains { $0.hasPrefix(path + "/") }
            || state.binaryFiles.keys.contains { $0.hasPrefix(path + "/") }
            || state.directories.contains { $0.hasPrefix(path + "/") }
    }

    func exists(_ path: String, in state: VimEditorState) -> Bool {
        state.text(of: path) != nil || state.binaryFiles[path] != nil || isDirectory(path, in: state)
    }

    /// A parent path must not be an existing file.
    private func checkParents(_ path: String, in state: VimEditorState) throws {
        for parent in VimPaths.parents(path) where state.text(of: parent) != nil || state.binaryFiles[parent] != nil {
            throw VimError.invalidPath
        }
    }

    private func expandedMove(_ session: inout VimSession, from path: String, to destination: String) {
        session.expanded = Set(
            session.expanded.map { VimPaths.contains(path, $0) ? destination + $0.dropFirst(path.count) : $0 })
        if VimPaths.contains(path, session.treeRoot) {
            session.treeRoot = destination + session.treeRoot.dropFirst(path.count)
        }
    }
}

/// Type-erased JSON value for heterogeneous results.
struct AnyEncodable: Encodable {
    private let encodeValue: (any Encoder) throws -> Void
    init<Value: Encodable>(_ value: Value) { encodeValue = value.encode }
    func encode(to encoder: any Encoder) throws { try encodeValue(encoder) }
}
