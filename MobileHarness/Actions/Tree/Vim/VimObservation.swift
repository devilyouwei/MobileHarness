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
struct VimPaneFacts: ActionStateReflecting, Codable, Equatable {
    let windowID: String
    let bufferID: String?
    let path: String?
    let revision: Int?
    let cursor: VimPositionFacts?
    let viewport: VimViewportFacts?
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
    let otherViewports: [VimPaneFacts]?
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
    /// One pane grows from its cursor toward the edges of its visible range.
    private struct Pane {
        let id: String
        let buffer: VimBufferState
        let cursor: VimPosition
        let visible: ClosedRange<Int>
        var first: Int
        var last: Int
        var rows: [String]
        var extraBytes = 0

        init(id: String, buffer: VimBufferState, window: VimWindowState) {
            self.id = id
            self.buffer = buffer
            let line = min(max(0, window.cursor.line), buffer.lineCount - 1)
            cursor = .init(line: line, column: min(window.cursor.column, buffer.lines[line].count))
            let top = max(line - VimLimits.viewportLines + 1, min(max(0, window.top), line))
            visible = top...min(top + VimLimits.viewportLines - 1, buffer.lineCount - 1)
            first = line
            last = line
            rows = [Self.render(buffer, line)]
        }

        static func render(_ buffer: VimBufferState, _ index: Int) -> String {
            let line = buffer.lines[index]
            let body = line.count > 400 ? String(line.prefix(400)) + "…(+\(line.count - 400) characters)" : line
            return "\(index + 1)\t" + body
        }

        var next: Int? {
            if first > visible.lowerBound && (last == visible.upperBound || cursor.line - first <= last - cursor.line) {
                return first - 1
            }
            return last < visible.upperBound ? last + 1 : nil
        }

        var viewport: VimViewportFacts {
            .init(
                firstLine: first + 1, lastLine: last + 1, clippedBefore: first > 0,
                clippedAfter: last + 1 < buffer.lineCount, text: rows.joined(separator: "\n"))
        }
    }

    private static func visiblePanes(_ state: VimEditorState, ids: [String]) -> [String: Pane] {
        var panes = ids.compactMap { id -> Pane? in
            guard let window = state.windows[id], let bufferID = window.bufferID, let buffer = state.buffers[bufferID]
            else { return nil }
            return Pane(id: id, buffer: buffer, window: window)
        }
        var remaining = VimLimits.viewportBytes
        // Short cursor lines release their unused reservations to longer ones.
        let shortestFirst = panes.indices.sorted { panes[$0].rows[0].utf8.count < panes[$1].rows[0].utf8.count }
        for (offset, index) in shortestFirst.enumerated() {
            let limit = remaining / (panes.count - offset)
            let row = panes[index].rows[0]
            if row.utf8.count > limit {
                let prefix = row.utf8.prefix(limit - "…".utf8.count)
                var end = prefix.endIndex
                while String.Index(end, within: row.unicodeScalars) == nil { end = row.utf8.index(before: end) }
                panes[index].rows[0] = String(row[..<end]) + "…"
            }
            remaining -= panes[index].rows[0].utf8.count
        }
        var pending = Set(panes.indices)
        while let index = pending.min(by: { a, b in
            let costA = panes[a].extraBytes * (panes[a].id == state.activeWindowID ? 1 : 2)
            let costB = panes[b].extraBytes * (panes[b].id == state.activeWindowID ? 1 : 2)
            return (costA, a) < (costB, b)
        }) {
            guard let line = panes[index].next else {
                pending.remove(index)
                continue
            }
            let row = Pane.render(panes[index].buffer, line)
            let cost = row.utf8.count + 1
            guard cost <= remaining else {
                pending.remove(index)
                continue
            }
            if line < panes[index].first {
                panes[index].first = line
                panes[index].rows.insert(row, at: 0)
            } else {
                panes[index].last = line
                panes[index].rows.append(row)
            }
            remaining -= cost
            panes[index].extraBytes += cost
        }
        return Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0) })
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
        let ids = tab?.layout?.windowIDs ?? []
        let panes = visiblePanes(state, ids: ids)
        let others = ids.filter { $0 != windowID }.map { id in
            let pane = panes[id]
            return VimPaneFacts(
                windowID: id, bufferID: pane?.buffer.id, path: pane?.buffer.path,
                revision: pane?.buffer.revision,
                cursor: pane.map { .init(line: $0.cursor.line + 1, column: $0.cursor.column + 1) },
                viewport: pane?.viewport)
        }
        return VimContext(
            sessionID: session.id, workspaceID: session.workspaceID, sequence: session.sequence,
            treeRevision: session.treeRevision, reference: reference, mode: state.mode.rawValue, entry: state.entry,
            buffer: buffer.map {
                .init(bufferID: $0.id, path: $0.path, lineCount: $0.lineCount, revision: $0.revision, dirty: $0.dirty)
            },
            cursor: buffer != nil ? window.map { .init(line: $0.cursor.line + 1, column: $0.cursor.column + 1) } : nil,
            selection: selection,
            viewport: windowID.flatMap { panes[$0]?.viewport }, otherViewports: others.isEmpty ? nil : others,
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
