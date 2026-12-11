import Foundation
import FunctionContracts

@State(fields: .reflected)
struct VimPositionFacts: ActionStateReflecting, Codable, Equatable {
    let line: Int
    let column: Int
}

@State(fields: .reflected)
struct VimBufferFacts: ActionStateReflecting, Codable, Equatable {
    let bufferID: String
    let path: String
    let lineCount: Int
    let revision: Int
    let dirty: Bool
}

@State(fields: .reflected)
struct VimSelectionFacts: ActionStateReflecting, Codable, Equatable {
    let start: VimPositionFacts
    let end: VimPositionFacts
    let kind: String
}

@State(fields: .reflected)
struct VimViewportFacts: ActionStateReflecting, Codable, Equatable {
    let firstLine: Int
    let lastLine: Int
    let clippedBefore: Bool
    let clippedAfter: Bool
    /// Numbered source lines: the line number, a tab, then the line text.
    let text: String
}

@State(fields: .reflected)
struct VimSearchFacts: ActionStateReflecting, Codable, Equatable {
    let pattern: String
    let forward: Bool
    let highlighted: Bool
    let wrapped: Bool
}

@State(fields: .reflected)
struct VimInsertFacts: ActionStateReflecting, Codable, Equatable {
    let editingID: String
    let chunkSequence: Int
}

@State(fields: .reflected)
struct VimBufferEntry: ActionStateReflecting, Codable, Equatable {
    let number: Int
    let bufferID: String
    let path: String
    let dirty: Bool
    let active: Bool
}

@State(fields: .reflected)
struct VimLayoutFacts: ActionStateReflecting, Codable, Equatable {
    let tabCount: Int
    let activeTab: Int
    let activeTabID: String?
    let windowIDs: [String]
    let activeWindowID: String?
}

@State(fields: .reflected)
struct VimRegisterFacts: ActionStateReflecting, Codable, Equatable {
    let name: String
    let kind: String
    let bytes: Int
}

@State(fields: .reflected)
struct VimUndoFacts: ActionStateReflecting, Codable, Equatable {
    let undoDepth: Int
    let redoDepth: Int
}

@State(fields: .reflected)
struct VimContext: ActionStateReflecting, Codable, Equatable {
    let sessionID: String
    let workspaceID: String
    let sequence: Int
    let treeRevision: Int
    let reference: String
    let mode: String
    let entry: String
    let buffer: VimBufferFacts?
    let cursor: VimPositionFacts?
    let selection: VimSelectionFacts?
    let viewport: VimViewportFacts?
    let search: VimSearchFacts?
    let insert: VimInsertFacts?
    let buffers: [VimBufferEntry]
    let layout: VimLayoutFacts
    let registers: [VimRegisterFacts]
    let undo: VimUndoFacts?
    let message: String?
    let tree: VimTreeOverview
}

@State(fields: .reflected)
struct VimWorkspaceFacts: ActionStateReflecting, Codable, Equatable {
    let workspaceID: String
    let title: String
    let entry: String
    let sessionID: String
    let sequence: Int
    let readOnly: Bool
    let dirtyBuffers: [String]
}

@State(fields: .reflected)
struct VimTreeRow: ActionStateReflecting, Codable, Equatable {
    let path: String
    let kind: String
    let depth: Int
    let bytes: Int?
    let expanded: Bool?
}

/// A bounded Explorer overview carried by `Vim.context`: indented rows, directories ending in `/`.
@State(fields: .reflected)
struct VimTreeOverview: ActionStateReflecting, Codable, Equatable {
    let treeRevision: Int
    let rows: [String]
    let truncated: Bool
}

@State(fields: .reflected)
struct VimTreeFacts: ActionStateReflecting, Codable, Equatable {
    let treeRevision: Int
    let root: String
    let selectedPath: String?
    let expandedPaths: [String]
    let rows: [VimTreeRow]
    let next: String?
}

/// Builds bounded observations from one session state.
enum VimObservation {
    static func viewport(_ buffer: VimBufferState, window: VimWindowState, height: Int = VimLimits.viewportLines)
        -> VimViewportFacts
    {
        let count = buffer.lineCount
        var first = max(0, min(window.top, window.cursor.line))
        if window.cursor.line >= first + height { first = window.cursor.line - height + 1 }
        var last = min(count - 1, first + height - 1)
        func render(_ line: Int) -> String {
            let text = buffer.lines[line]
            let limit = 400
            let body = text.count > limit ? String(text.prefix(limit)) + "…(+\(text.count - limit) characters)" : text
            return "\(line + 1)\t" + body
        }
        var rows = (first...last).map(render)
        // Trim from the side farther from the cursor until the projection fits its byte budget.
        while rows.reduce(0, { $0 + $1.utf8.count + 1 }) > VimLimits.viewportBytes, rows.count > 1 {
            if window.cursor.line - first > last - window.cursor.line {
                rows.removeFirst()
                first += 1
            } else {
                rows.removeLast()
                last -= 1
            }
        }
        return .init(
            firstLine: first + 1, lastLine: last + 1, clippedBefore: first > 0, clippedAfter: last < count - 1,
            text: rows.joined(separator: "\n"))
    }

    static func context(_ session: VimSession, reference: String) -> VimContext {
        let state = session.machineState
        let windowID = state.activeWindowID
        let window = windowID.flatMap { state.windows[$0] }
        let buffer = window?.bufferID.flatMap { state.buffers[$0] }
        var selection: VimSelectionFacts?
        if let anchor = state.visualAnchor, let window, state.mode == .visual || state.mode == .visualLine {
            let (start, end) = anchor <= window.cursor ? (anchor, window.cursor) : (window.cursor, anchor)
            selection = .init(
                start: .init(line: start.line + 1, column: start.column + 1),
                end: .init(line: end.line + 1, column: end.column + 1),
                kind: state.mode == .visualLine ? "linewise" : "characterwise")
        }
        let tab = state.tabs.indices.contains(state.activeTab) ? state.tabs[state.activeTab] : nil
        return VimContext(
            sessionID: session.id, workspaceID: session.workspaceID, sequence: session.sequence,
            treeRevision: session.treeRevision, reference: reference, mode: state.mode.rawValue, entry: state.entry,
            buffer: buffer.map {
                .init(bufferID: $0.id, path: $0.path, lineCount: $0.lineCount, revision: $0.revision, dirty: $0.dirty)
            },
            cursor: buffer != nil ? window.map { .init(line: $0.cursor.line + 1, column: $0.cursor.column + 1) } : nil,
            selection: selection,
            viewport: buffer.flatMap { buffer in window.map { viewport(buffer, window: $0) } },
            search: state.lastSearch.map {
                .init(
                    pattern: $0.pattern, forward: $0.forward, highlighted: state.highlightSearch,
                    wrapped: state.searchWrapped)
            },
            insert: session.insert.map { .init(editingID: $0.id, chunkSequence: $0.chunkSequence) },
            buffers: state.bufferOrder.prefix(VimLimits.buffers).enumerated().compactMap { offset, id in
                state.buffers[id].map {
                    .init(
                        number: offset + 1, bufferID: $0.id, path: $0.path, dirty: $0.dirty, active: $0.id == buffer?.id
                    )
                }
            },
            layout: .init(
                tabCount: state.tabs.count, activeTab: state.activeTab + 1, activeTabID: tab?.id,
                windowIDs: tab?.layout?.windowIDs ?? [], activeWindowID: windowID),
            registers: state.registers.sorted { $0.key < $1.key }.prefix(40).map {
                .init(name: String($0.key), kind: $0.value.kind.rawValue, bytes: $0.value.text.utf8.count)
            },
            undo: buffer.map { .init(undoDepth: $0.undo.count, redoDepth: $0.redo.count) },
            message: state.message, tree: treeOverview(session))
    }

    /// The Explorer rows within a row and byte budget, so every request shows the project structure cheaply.
    static func treeOverview(_ session: VimSession) -> VimTreeOverview {
        let all = tree(session, limited: false)
        var rows: [String] = []
        var bytes = 0
        for row in all.rows {
            let text =
                String(repeating: "  ", count: row.depth) + row.path.split(separator: "/").last!
                + (row.kind == "directory" ? "/" : "")
            bytes += text.utf8.count + 1
            guard rows.count < VimLimits.overviewRows, bytes <= VimLimits.overviewBytes else {
                return .init(treeRevision: session.treeRevision, rows: rows, truncated: true)
            }
            rows.append(text)
        }
        return .init(treeRevision: session.treeRevision, rows: rows, truncated: false)
    }

    static func workspace(_ session: VimSession) -> VimWorkspaceFacts {
        .init(
            workspaceID: session.workspaceID, title: session.title, entry: session.state.entry, sessionID: session.id,
            sequence: session.sequence, readOnly: session.readOnly,
            dirtyBuffers: session.state.bufferOrder.compactMap { session.state.buffers[$0] }.filter(\.dirty).map(\.path)
        )
    }

    /// Visible tree rows under `root`, expanding the session's expanded directories.
    static func tree(_ session: VimSession, after: String? = nil, limited: Bool = true) -> VimTreeFacts {
        let state = session.state
        let root = session.treeRoot
        var rows: [VimTreeRow] = []
        func visit(_ directory: String, depth: Int) {
            for entry in children(of: directory, in: state) {
                rows.append(
                    entry.with(
                        depth: depth, expanded: entry.kind == "directory" ? session.expanded.contains(entry.path) : nil)
                )
                if entry.kind == "directory", session.expanded.contains(entry.path) {
                    visit(entry.path, depth: depth + 1)
                }
            }
        }
        visit(root, depth: 0)
        if let after, let index = rows.firstIndex(where: { $0.path == after }) { rows.removeFirst(index + 1) }
        var page: [VimTreeRow] = []
        var bytes = 0
        for row in rows {
            bytes += row.path.utf8.count + 40
            guard !limited || (page.count < VimLimits.resultEntries && bytes <= VimLimits.resultBytes) else { break }
            page.append(row)
        }
        return .init(
            treeRevision: session.treeRevision, root: root, selectedPath: session.selectedPath,
            expandedPaths: session.expanded.sorted(), rows: page, next: page.count < rows.count ? page.last?.path : nil)
    }

    /// Direct children of a directory: directories first, then files, each in path order.
    static func children(of directory: String, in state: VimEditorState) -> [VimTreeRow] {
        let prefix = directory == "." ? "" : directory + "/"
        var directories: Set<String> = []
        var files: [VimTreeRow] = []
        let texts = state.textFiles
        let all = Set(texts.keys).union(state.binaryFiles.keys)
        for path in all where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") {
                directories.insert(prefix + rest[..<slash])
            } else {
                let binary = state.binaryFiles[path]
                files.append(
                    .init(
                        path: path, kind: binary == nil ? "file" : "binary", depth: 0,
                        bytes: binary ?? texts[path]?.utf8.count, expanded: nil))
            }
        }
        for path in state.directories where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count)
            guard !rest.isEmpty else { continue }
            directories.insert(prefix + (rest.split(separator: "/").first.map(String.init) ?? String(rest)))
        }
        return directories.sorted().map { .init(path: $0, kind: "directory", depth: 0, bytes: nil, expanded: nil) }
            + files.sorted { $0.path < $1.path }
    }
}

extension VimTreeRow {
    func with(depth: Int, expanded: Bool?) -> Self {
        .init(path: path, kind: kind, depth: depth, bytes: bytes, expanded: expanded)
    }
}
