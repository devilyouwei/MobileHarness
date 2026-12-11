import Foundation
import FunctionContracts

/// Workspace-relative POSIX path rules shared by Vim tools and Ex commands.
enum VimPaths {
    static func isFile(_ path: String) -> Bool { ArtifactFilePath.isFile(path) }

    static func isDirectory(_ path: String) -> Bool {
        guard !path.isEmpty, path != "." else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && !part.hasPrefix(".")
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
        }
    }

    /// Resolve `.` and `..` without leaving the workspace root.
    static func normalize(_ path: String) -> String? {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            } else {
                parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }

    static func parents(_ path: String) -> [String] {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return [] }
        return (1..<parts.count).map { parts.prefix($0).joined(separator: "/") }
    }

    static func contains(_ directory: String, _ path: String) -> Bool {
        directory == "." || path == directory || path.hasPrefix(directory + "/")
    }
}

extension VimMachine {
    // MARK: Buffers

    mutating func openPath(_ path: String) throws {
        if let existing = state.buffer(for: path) {
            try showBuffer(existing.id)
            return
        }
        guard VimPaths.isFile(path) else { throw VimError.invalidPath }
        guard state.binaryFiles[path] == nil else { throw VimError.invalidArgument("\(path) is a binary file") }
        guard !state.directories.contains(path) else { throw VimError.invalidArgument("\(path) is a directory") }
        let id = try createBuffer(path: path, text: state.files[path] ?? "")
        try showBuffer(id)
    }

    @discardableResult
    mutating func createBuffer(path: String, text: String) throws -> String {
        guard state.buffers.count < VimLimits.buffers else { throw VimError.vimCapacity }
        let id = state.allocate("vim_buffer")
        state.buffers[id] = VimBufferState(id: id, path: path, text: text)
        if state.files[path] == nil { state.changedPaths.insert(path) }
        state.bufferOrder.append(id)
        return id
    }

    mutating func showBuffer(_ id: String, rememberJump: Bool = true) throws {
        if state.tabs.isEmpty { state.tabs = [.init(id: state.allocate("vim_tab"))] }
        if windowID == nil {
            let window = try createWindow()
            state.tabs[state.activeTab].layout = .window(window)
            state.tabs[state.activeTab].activeWindowID = window
        }
        if inVisual { exitVisual() }
        if let current = bufferID, current != id {
            if rememberJump { pushJump() }
            window.remembered[current] = buffer.mark(at: cursor)
            window.alternateBufferID = current
        } else if bufferID == id {
            return
        }
        window.bufferID = id
        let target = window.remembered[id].flatMap { state.buffers[id]!.resolve($0) } ?? .init(line: 0, column: 0)
        cursor = target
        window.curswant = target.column
        window.top = max(0, target.line - viewportHeight / 2)
        clampCursor()
    }

    mutating func createWindow(copying source: VimWindowState? = nil) throws -> String {
        guard state.windows.count < VimLimits.windows else { throw VimError.vimCapacity }
        let id = state.allocate("vim_window")
        var window = VimWindowState(id: id)
        if let source {
            window.bufferID = source.bufferID
            window.cursor = source.cursor
            window.curswant = source.curswant
            window.top = source.top
            window.jumps = source.jumps
            window.jumpIndex = source.jumpIndex
            window.remembered = source.remembered
            window.alternateBufferID = source.alternateBufferID
        }
        state.windows[id] = window
        return id
    }

    mutating func revertBuffer() throws {
        let saved = VimBufferState(id: "", path: buffer.path, text: buffer.savedText)
        buffer.replaceLines(0..<buffer.lineCount, with: saved.lines)
        buffer.finalNewline = saved.finalNewline
        noteChange(0, buffer.lineCount - 1)
        clampCursor()
    }

    func ordinal(of id: String) -> Int { (state.bufferOrder.firstIndex(of: id) ?? 0) + 1 }

    mutating func switchBuffer(_ argument: String) throws {
        if argument.isEmpty { return }
        if argument == "#" {
            guard windowID != nil, let alternate = window.alternateBufferID, state.buffers[alternate] != nil else {
                throw VimError.unknownBuffer("#")
            }
            try showBuffer(alternate)
            return
        }
        if let number = Int(argument) {
            guard number >= 1, number <= state.bufferOrder.count else { throw VimError.unknownBuffer(argument) }
            try showBuffer(state.bufferOrder[number - 1])
            return
        }
        if state.buffers[argument] != nil {
            try showBuffer(argument)
            return
        }
        let candidates = state.bufferOrder.compactMap { state.buffers[$0] }.filter {
            $0.path == argument || $0.path.hasSuffix("/" + argument) || $0.path.contains(argument)
        }
        guard let first = candidates.first, candidates.count == 1 || candidates.contains(where: { $0.path == argument })
        else {
            throw VimError.unknownBuffer(argument)
        }
        try showBuffer(candidates.first { $0.path == argument }?.id ?? first.id)
    }

    mutating func cycleBuffer(_ delta: Int) throws {
        guard let bufferID, !state.bufferOrder.isEmpty else { throw VimError.missingBuffer }
        let current = state.bufferOrder.firstIndex(of: bufferID) ?? 0
        let count = state.bufferOrder.count
        let target = ((current + delta) % count + count) % count
        try showBuffer(state.bufferOrder[target])
    }

    mutating func deleteBuffer(_ argument: String) throws {
        let id: String
        if argument.isEmpty {
            guard let bufferID else { throw VimError.missingBuffer }
            id = bufferID
        } else if let number = Int(argument), number >= 1, number <= state.bufferOrder.count {
            id = state.bufferOrder[number - 1]
        } else if state.buffers[argument] != nil {
            id = argument
        } else if let match = state.buffer(for: argument) {
            id = match.id
        } else {
            throw VimError.unknownBuffer(argument)
        }
        unloadBuffer(id)
    }

    /// Unload a buffer; its text stays in the workspace mirror and windows fall back to another buffer.
    mutating func unloadBuffer(_ id: String) {
        guard let removed = state.buffers.removeValue(forKey: id) else { return }
        state.files[removed.path] = removed.text
        state.bufferOrder.removeAll { $0 == id }
        let fallback = state.bufferOrder.last
        for (windowID, var window) in state.windows {
            window.remembered[id] = nil
            if window.alternateBufferID == id { window.alternateBufferID = nil }
            window.jumps.removeAll { $0.bufferID == id }
            window.jumpIndex = min(window.jumpIndex, window.jumps.count)
            if window.bufferID == id {
                window.bufferID = window.alternateBufferID ?? fallback
                window.cursor =
                    window.bufferID.flatMap { window.remembered[$0] }.flatMap {
                        state.buffers[window.bufferID!]?.resolve($0)
                    }
                    ?? .init(line: 0, column: 0)
                window.top = 0
            }
            state.windows[windowID] = window
        }
        if state.mode != .normal, bufferID == nil { state.mode = .normal }
    }

    func bufferListing() -> String {
        state.bufferOrder.enumerated().compactMap { offset, id -> String? in
            guard let buffer = state.buffers[id] else { return nil }
            let active = id == bufferID ? "%a" : state.windows.values.contains { $0.bufferID == id } ? " a" : " h"
            return "\(offset + 1) \(active) \"\(buffer.path)\"\(buffer.dirty ? " [+]" : "") \(id)"
        }.joined(separator: "\n")
    }

    // MARK: Windows

    mutating func split(_ orientation: VimSplitOrientation, path: String?, empty: Bool) throws {
        if state.tabs.isEmpty { state.tabs = [.init(id: state.allocate("vim_tab"))] }
        guard let current = windowID else {
            let id = try createWindow()
            state.tabs[state.activeTab].layout = .window(id)
            state.tabs[state.activeTab].activeWindowID = id
            if let path { try openPath(path) }
            return
        }
        if inVisual { exitVisual() }
        let id = try createWindow(copying: empty ? nil : window)
        state.tabs[state.activeTab].layout = state.tabs[state.activeTab].layout?.inserting(
            id, beside: current, orientation: orientation == .horizontal ? .horizontal : .vertical, after: false)
        state.tabs[state.activeTab].previousWindowID = current
        state.tabs[state.activeTab].activeWindowID = id
        if let path { try openPath(path) }
    }

    mutating func focusWindow(_ id: String) throws {
        guard let tab = state.tabs.firstIndex(where: { $0.layout?.windowIDs.contains(id) == true }) else {
            throw VimError.missingWindow
        }
        if inVisual { exitVisual() }
        if tab != state.activeTab { state.activeTab = tab }
        if state.tabs[tab].activeWindowID != id {
            state.tabs[tab].previousWindowID = state.tabs[tab].activeWindowID
            state.tabs[tab].activeWindowID = id
        }
        clampCursor()
    }

    mutating func closeWindow(force: Bool) throws {
        guard let current = windowID else {
            if state.tabs.count > 1 { try closeTab() }
            return
        }
        if inVisual { exitVisual() }
        var tab = state.tabs[state.activeTab]
        tab.layout = tab.layout?.removing(current)
        state.windows[current] = nil
        if let layout = tab.layout {
            let remaining = layout.windowIDs
            tab.activeWindowID = tab.previousWindowID.flatMap { remaining.contains($0) ? $0 : nil } ?? remaining.first
            tab.previousWindowID = nil
            state.tabs[state.activeTab] = tab
        } else if state.tabs.count > 1 {
            state.tabs.remove(at: state.activeTab)
            state.activeTab = min(state.activeTab, state.tabs.count - 1)
        } else {
            tab.activeWindowID = nil
            tab.previousWindowID = nil
            state.tabs[state.activeTab] = tab
        }
        if bufferID != nil { clampCursor() }
    }

    mutating func closeAllWindows() {
        if inVisual { exitVisual() }
        state.windows.removeAll()
        state.tabs = [.init(id: state.allocate("vim_tab"))]
        state.activeTab = 0
    }

    mutating func onlyWindow() throws {
        guard let current = windowID else { return }
        for id in state.tabs[state.activeTab].layout?.windowIDs ?? [] where id != current { state.windows[id] = nil }
        state.tabs[state.activeTab].layout = .window(current)
        state.tabs[state.activeTab].previousWindowID = nil
    }

    mutating func windowCommand(_ key: VimKey, count: Int?) throws {
        let ids =
            state.tabs.indices.contains(state.activeTab) ? state.tabs[state.activeTab].layout?.windowIDs ?? [] : []
        switch key {
        case .character("s"), .character("S"), .control("s"): try split(.horizontal, path: nil, empty: false)
        case .character("v"), .control("v"): try split(.vertical, path: nil, empty: false)
        case .character("n"), .control("n"): try split(.horizontal, path: nil, empty: true)
        case .character("c"), .character("q"), .control("q"): try closeWindow(force: false)
        case .character("o"), .control("o"): try onlyWindow()
        case .character("w"), .control("w"), .character("W"):
            guard let current = windowID, let position = ids.firstIndex(of: current), !ids.isEmpty else { return }
            let target: Int
            if let count {
                target = min(ids.count - 1, count - 1)
            } else {
                target = key == .character("W") ? (position - 1 + ids.count) % ids.count : (position + 1) % ids.count
            }
            try focusWindow(ids[target])
        case .character("p"), .control("p"):
            guard let previous = state.tabs[state.activeTab].previousWindowID, state.windows[previous] != nil else {
                return
            }
            try focusWindow(previous)
        case .character("t"), .control("t"): if let first = ids.first { try focusWindow(first) }
        case .character("b"), .control("b"): if let last = ids.last { try focusWindow(last) }
        case .character("h"), .character("j"), .character("k"), .character("l"), .left, .down, .up, .right,
            .control("h"), .control("j"), .control("k"), .control("l"):
            guard let current = windowID, let layout = state.tabs[state.activeTab].layout else { return }
            let direction: Character
            switch key {
            case .character("h"), .left, .control("h"): direction = "h"
            case .character("j"), .down, .control("j"): direction = "j"
            case .character("k"), .up, .control("k"): direction = "k"
            default: direction = "l"
            }
            var target = current
            for _ in 0..<(count ?? 1) {
                guard let next = Self.neighbor(of: target, in: layout, direction: direction) else { break }
                target = next
            }
            if target != current { try focusWindow(target) }
        default:
            throw VimError.unsupportedCommand("<C-w>" + key.notation, offset: index - 1)
        }
    }

    struct Frame {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    static func frames(_ node: VimLayoutNode, in frame: Frame = .init(x: 0, y: 0, width: 1, height: 1)) -> [String:
        Frame]
    {
        switch node {
        case .window(let id): return [id: frame]
        case .split(let orientation, let children):
            var result: [String: Frame] = [:]
            for (offset, child) in children.enumerated() {
                let share = 1 / Double(children.count)
                let part =
                    orientation == .horizontal
                    ? Frame(
                        x: frame.x, y: frame.y + frame.height * share * Double(offset), width: frame.width,
                        height: frame.height * share)
                    : Frame(
                        x: frame.x + frame.width * share * Double(offset), y: frame.y, width: frame.width * share,
                        height: frame.height)
                result.merge(frames(child, in: part)) { $1 }
            }
            return result
        }
    }

    static func neighbor(of id: String, in layout: VimLayoutNode, direction: Character) -> String? {
        let all = frames(layout)
        guard let current = all[id] else { return nil }
        let epsilon = 1e-9
        let candidates = all.filter { key, frame in
            guard key != id else { return false }
            switch direction {
            case "h":
                return abs(frame.x + frame.width - current.x) < epsilon && frame.y < current.y + current.height
                    && current.y < frame.y + frame.height
            case "l":
                return abs(current.x + current.width - frame.x) < epsilon && frame.y < current.y + current.height
                    && current.y < frame.y + frame.height
            case "k":
                return abs(frame.y + frame.height - current.y) < epsilon && frame.x < current.x + current.width
                    && current.x < frame.x + frame.width
            default:
                return abs(current.y + current.height - frame.y) < epsilon && frame.x < current.x + current.width
                    && current.x < frame.x + frame.width
            }
        }
        return candidates.min { lhs, rhs in
            direction == "h" || direction == "l" ? lhs.value.y < rhs.value.y : lhs.value.x < rhs.value.x
        }?.key
    }

    // MARK: Tabs

    mutating func openTab(path: String?) throws {
        guard state.tabs.count < VimLimits.tabs else { throw VimError.vimCapacity }
        if inVisual { exitVisual() }
        let source = windowID.flatMap { state.windows[$0] }
        let id = try createWindow(copying: path == nil ? source : nil)
        if path == nil, source == nil { state.windows[id]?.bufferID = nil }
        let tab = VimTabState(id: state.allocate("vim_tab"), layout: .window(id), activeWindowID: id)
        let position = state.tabs.isEmpty ? 0 : state.activeTab + 1
        state.tabs.insert(tab, at: position)
        state.activeTab = position
        if let path { try openPath(path) }
    }

    mutating func focusTab(index target: Int) throws {
        guard state.tabs.indices.contains(target) else { throw VimError.missingTab }
        if inVisual { exitVisual() }
        state.activeTab = target
    }

    mutating func cycleTab(_ delta: Int) throws {
        guard !state.tabs.isEmpty else { throw VimError.missingTab }
        let count = state.tabs.count
        try focusTab(index: ((state.activeTab + delta) % count + count) % count)
    }

    mutating func closeTab() throws {
        guard !state.tabs.isEmpty else { throw VimError.missingTab }
        if inVisual { exitVisual() }
        for id in state.tabs[state.activeTab].layout?.windowIDs ?? [] { state.windows[id] = nil }
        if state.tabs.count == 1 {
            state.tabs[0].layout = nil
            state.tabs[0].activeWindowID = nil
            state.tabs[0].previousWindowID = nil
            return
        }
        state.tabs.remove(at: state.activeTab)
        state.activeTab = min(max(0, state.activeTab - 1), state.tabs.count - 1)
    }

    mutating func onlyTab() {
        guard state.tabs.indices.contains(state.activeTab) else { return }
        let keep = state.tabs[state.activeTab]
        for tab in state.tabs where tab.id != keep.id {
            for id in tab.layout?.windowIDs ?? [] { state.windows[id] = nil }
        }
        state.tabs = [keep]
        state.activeTab = 0
    }
}
