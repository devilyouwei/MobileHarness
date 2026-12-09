import Foundation
import Observation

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
    let inserting: Bool
}

extension VimService {
    /// The surface projection of a caller's session, rendered around each window's cursor.
    func surfaceSnapshot(editorID: String, height: Int = 30) -> VimSurfaceSnapshot? {
        guard let session = sessions[editorID] else { return nil }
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
            if let buffer {
                first = max(0, min(window.top, window.cursor.line))
                if window.cursor.line >= first + height { first = window.cursor.line - height + 1 }
                let last = min(buffer.lineCount - 1, first + height - 1)
                lines = Array(buffer.lines[first...last])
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
                selectionLinewise: state.mode == .visualLine, dirty: buffer?.dirty ?? false, matches: matches)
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
            inserting: session.insert != nil)
    }
}

/// Follows one session: rereads the latest snapshot on each wake and records the applied sequence.
@MainActor @Observable final class VimSurfaceModel {
    enum Phase: String { case visible, hidden, detached, failed }

    let editorID: String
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

    init(editorID: String, service: VimService) {
        self.editorID = editorID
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
            let latest = await service.surfaceSnapshot(editorID: editorID)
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
            try await service.nativeKeys(editorID: editorID, keys: keys, sequence: appliedSequence)
            diagnostic = nil
        } catch {
            diagnostic = String(describing: error)
        }
        await wake()
    }
}
