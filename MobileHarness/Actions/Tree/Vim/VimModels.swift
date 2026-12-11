import Foundation

enum VimMode: String, Codable, Sendable { case normal, visual, visualLine, insert, replace }

enum VimSplitOrientation: String, Codable, Sendable { case horizontal, vertical }

indirect enum VimLayoutNode: Sendable, Equatable {
    case window(String)
    case split(VimSplitOrientation, [VimLayoutNode])

    var windowIDs: [String] {
        switch self {
        case .window(let id): [id]
        case .split(_, let children): children.flatMap(\.windowIDs)
        }
    }

    /// Insert `new` beside `target`, nesting a split when the orientation differs.
    func inserting(_ new: String, beside target: String, orientation: VimSplitOrientation, after: Bool) -> Self {
        switch self {
        case .window(let id) where id == target:
            return .split(orientation, after ? [.window(id), .window(new)] : [.window(new), .window(id)])
        case .window: return self
        case .split(let kind, var children):
            if kind == orientation, let index = children.firstIndex(of: .window(target)) {
                children.insert(.window(new), at: after ? index + 1 : index)
                return .split(kind, children)
            }
            return .split(
                kind, children.map { $0.inserting(new, beside: target, orientation: orientation, after: after) })
        }
    }

    func removing(_ target: String) -> Self? {
        switch self {
        case .window(let id): return id == target ? nil : self
        case .split(let kind, let children):
            let remaining = children.compactMap { $0.removing(target) }
            if remaining.isEmpty { return nil }
            return remaining.count == 1 ? remaining[0] : .split(kind, remaining)
        }
    }
}

struct VimJump: Sendable, Equatable {
    var bufferID: String
    var mark: VimMark
}

struct VimWindowState: Sendable {
    let id: String
    var bufferID: String?
    var cursor = VimPosition(line: 0, column: 0)
    /// Desired column for vertical motion; `Int.max` follows the end of line.
    var curswant = 0
    var top = 0
    var jumps: [VimJump] = []
    var jumpIndex = 0
    var remembered: [String: VimMark] = [:]
    var alternateBufferID: String?
}

struct VimTabState: Sendable {
    let id: String
    var layout: VimLayoutNode?
    var activeWindowID: String?
    var previousWindowID: String?
}

struct VimSearchState: Sendable, Equatable {
    var pattern: String
    var forward: Bool
    var offset: String
}

struct VimSubstituteState: Sendable {
    var pattern: String
    var replacement: String
    var flags: String
}

struct VimFindState: Sendable {
    var character: Character
    var forward: Bool
    var till: Bool
}

struct VimMatchItem: Sendable, Codable, Equatable {
    let matchID: String
    let path: String
    let line: Int
    let column: Int
    let text: String
    let revision: String
}

/// Effects that need the workspace owner after the candidate state commits.
enum VimEffect: Sendable, Equatable {
    case write
}

/// The complete editor state of one session. Commands run on a copy and commit it whole.
struct VimEditorState: Sendable {
    var buffers: [String: VimBufferState] = [:]
    var bufferOrder: [String] = []
    var windows: [String: VimWindowState] = [:]
    var tabs: [VimTabState] = []
    var activeTab = 0
    var mode = VimMode.normal
    var visualAnchor: VimPosition?
    var registers: [Character: VimRegister] = [:]
    var unnamed: Character = "0"
    var lastSearch: VimSearchState?
    var highlightSearch = false
    var searchWrapped = false
    var lastSubstitute: VimSubstituteState?
    var lastReplacement: String?
    var lastFind: VimFindState?
    var dot: (keys: [VimKey], count: Int?)?
    var lastInsertedText = ""
    var lastEx = ""
    var counters: [String: Int] = [:]
    /// Workspace text files that are not loaded as buffers, keyed by relative path.
    var files: [String: String] = [:]
    var binaryFiles: [String: Int] = [:]
    var directories: Set<String> = []
    var entry = ""
    var matches: [VimMatchItem] = []
    var matchIndex = 0
    var message: String?
    /// True when `message` reports an error, so the surface shows it as one.
    var messageIsError = false
    var effects: [VimEffect] = []
    var changedPaths: Set<String> = []

    mutating func allocate(_ prefix: String) -> String {
        let next = (counters[prefix] ?? 0) + 1
        counters[prefix] = next
        return "\(prefix)_\(next)"
    }

    var activeWindowID: String? { tabs.indices.contains(activeTab) ? tabs[activeTab].activeWindowID : nil }

    /// Text of a workspace file, from its buffer when loaded.
    func text(of path: String) -> String? {
        if let buffer = buffers.values.first(where: { $0.path == path }) { return buffer.text }
        return files[path]
    }

    func buffer(for path: String) -> VimBufferState? { buffers.values.first { $0.path == path } }

    /// All text files with loaded buffers overlaid.
    var textFiles: [String: String] {
        var result = files
        for buffer in buffers.values { result[buffer.path] = buffer.text }
        return result
    }
}
