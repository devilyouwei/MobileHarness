import Foundation
import Observation
import UI

/// A highlighted run of one visible line, in character columns.
struct VimHighlight: Sendable, Equatable {
    let columns: Range<Int>
    let kind: CodeTokenKind
}

/// One pane of the selected tab: a bounded projection of a window's buffer.
struct VimPaneSnapshot: Sendable, Equatable, Identifiable {
    let id: String
    let path: String?
    let active: Bool
    let firstLine: Int
    let lines: [String]
    let cursor: VimPosition?
    let selection: ClosedRange<VimPosition>?
    let selectionLinewise: Bool
    let dirty: Bool
    let matches: [VimPosition]
    /// Syntax highlighting of each visible line, parallel to `lines`.
    let highlights: [[VimHighlight]]
}

struct VimTabSnapshot: Sendable, Equatable, Identifiable {
    let id: String
    let title: String
    let active: Bool
}

/// Everything the native surface renders, captured from one committed session sequence.
struct VimSurfaceSnapshot: Sendable, Equatable {
    let sessionID: String
    let workspaceID: String
    let title: String
    let sequence: Int
    let mode: VimMode
    let layout: VimLayoutNode?
    let panes: [String: VimPaneSnapshot]
    let tabs: [VimTabSnapshot]
    let tree: [VimTreeRow]
    let selectedPath: String?
    let status: String
    let message: String?
    let messageIsError: Bool
    let inserting: Bool
}

extension VimService {
    /// The surface projection of one open workspace's session, rendered around each window's cursor.
    func surfaceSnapshot(_ key: VimSurfaceKey, height: Int = 30) -> VimSurfaceSnapshot? {
        guard let session = session(key) else { return nil }
        let state = session.machineState
        let tab = state.tabs.indices.contains(state.activeTab) ? state.tabs[state.activeTab] : nil
        let pattern = state.highlightSearch ? state.lastSearch.flatMap { try? VimPattern($0.pattern) } : nil
        var panes: [String: VimPaneSnapshot] = [:]
        for id in tab?.layout?.windowIDs ?? [] {
            guard let window = state.windows[id] else { continue }
            let buffer = window.bufferID.flatMap { state.buffers[$0] }
            var first = 0
            var lines: [String] = []
            var matches: [VimPosition] = []
            var selection: ClosedRange<VimPosition>?
            var highlights: [[VimHighlight]] = []
            if let buffer {
                first = max(0, min(window.top, window.cursor.line))
                if window.cursor.line >= first + height { first = window.cursor.line - height + 1 }
                let last = min(buffer.lineCount - 1, first + height - 1)
                lines = Array(buffer.lines[first...last])
                if let language = CodeHighlighter.language(forPath: buffer.path) {
                    highlights = Self.highlights(buffer.lines, visible: first...last, language: language)
                }
                if let pattern {
                    for line in first...last {
                        matches += pattern.matches(in: buffer.lines[line]).map {
                            .init(line: line, column: $0.range.lowerBound)
                        }
                    }
                }
                if id == tab?.activeWindowID, let anchor = state.visualAnchor,
                    state.mode == .visual || state.mode == .visualLine
                {
                    selection = min(anchor, window.cursor)...max(anchor, window.cursor)
                }
            }
            panes[id] = .init(
                id: id, path: buffer?.path, active: id == tab?.activeWindowID, firstLine: first, lines: lines,
                cursor: buffer == nil ? nil : window.cursor, selection: selection,
                selectionLinewise: state.mode == .visualLine, dirty: buffer?.dirty ?? false, matches: matches,
                highlights: highlights)
        }
        let tabs = state.tabs.enumerated().map { offset, tab in
            let path = tab.activeWindowID.flatMap { state.windows[$0]?.bufferID }.flatMap { state.buffers[$0]?.path }
            return VimTabSnapshot(
                id: tab.id, title: path.map { ($0 as NSString).lastPathComponent } ?? "[No Name]",
                active: offset == state.activeTab)
        }
        let active = tab?.activeWindowID.flatMap { panes[$0] }
        let position = active?.cursor.map { "\($0.line + 1):\($0.column + 1)" } ?? "-"
        let status =
            "-- \(state.mode.rawValue.uppercased()) -- " + (active?.path ?? "[No Name]")
            + (active?.dirty == true ? " [+]" : "")
            + "  " + position
        return .init(
            sessionID: session.id, workspaceID: session.workspaceID, title: session.title, sequence: session.sequence,
            mode: state.mode, layout: tab?.layout, panes: panes, tabs: tabs, tree: VimObservation.tree(session).rows,
            selectedPath: session.selectedPath ?? active?.path, status: status, message: state.message,
            messageIsError: state.messageIsError,
            inserting: session.insert != nil)
    }
}

extension VimService {
    /// Highlights the visible lines, tokenizing from the buffer start so comments and strings opened above the
    /// viewport keep their color. A buffer above the highlighter's limit is tokenized from the first visible line.
    static func highlights(_ lines: [String], visible: ClosedRange<Int>, language: CodeLanguage) -> [[VimHighlight]] {
        var start = 0
        var offsets: [Int] = []
        var total = 0
        for line in lines[0...visible.upperBound] {
            offsets.append(total)
            total += line.utf16.count + 1
        }
        if total > CodeHighlighter.characterLimit {
            start = visible.lowerBound
            offsets = offsets.map { $0 - offsets[start] }
        }
        let text = lines[start...visible.upperBound].joined(separator: "\n")
        var result = Array(repeating: [VimHighlight](), count: visible.count)
        let visibleStart = offsets[visible.lowerBound]
        for token in CodeHighlighter.tokens(in: text, language: language) {
            let tokenStart = token.range.location
            let tokenEnd = NSMaxRange(token.range)
            guard tokenEnd > visibleStart else { continue }
            for line in visible {
                let lineStart = offsets[line]
                let lineEnd = lineStart + lines[line].utf16.count
                let lower = max(tokenStart, lineStart)
                let upper = min(tokenEnd, lineEnd)
                guard lower < upper else { continue }
                let text = lines[line]
                func column(_ offset: Int) -> Int {
                    text.distance(from: text.startIndex, to: String.Index(utf16Offset: offset - lineStart, in: text))
                }
                result[line - visible.lowerBound].append(
                    .init(columns: column(lower)..<column(upper), kind: token.kind))
            }
        }
        return result
    }
}

/// Follows one workspace session: rereads the latest snapshot on each wake and records the applied sequence.
@MainActor @Observable final class VimSurfaceModel {
    enum Phase: String { case visible, hidden, detached, failed }

    let key: VimSurfaceKey
    private let service: VimService
    private(set) var snapshot: VimSurfaceSnapshot?
    private(set) var appliedSequence = 0
    private(set) var phase = Phase.visible
    private(set) var diagnostic: String?
    /// Native view state: the key input being typed and the file tree visibility.
    var draftKeys = ""
    var showTree = true
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var pending = false

    init(key: VimSurfaceKey, service: VimService) {
        self.key = key
        self.service = service
    }

    /// Coalesce wakes: at most one reread runs and one more is pending.
    func wake() async {
        if refreshing {
            pending = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        repeat {
            pending = false
            let latest = await service.surfaceSnapshot(key)
            if let latest {
                if latest.sequence >= appliedSequence || latest.sessionID != snapshot?.sessionID {
                    snapshot = latest
                    appliedSequence = latest.sequence
                }
                if phase == .detached { phase = .visible }
            } else {
                phase = .detached
            }
        } while pending
    }

    func setVisible(_ visible: Bool) {
        guard phase != .detached else { return }
        phase = visible ? .visible : .hidden
    }

    /// Submit keys typed on the native surface against the displayed sequence.
    func submit(_ keys: String) async {
        guard !keys.isEmpty else { return }
        do {
            try await service.nativeKeys(key, keys: keys, sequence: appliedSequence)
            diagnostic = nil
        } catch {
            diagnostic = String(describing: error)
        }
        await wake()
    }
}
