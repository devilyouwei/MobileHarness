import Foundation
import FunctionContracts

struct VimReferenceTarget: Sendable {
    let windowID: String?
    let bufferID: String?
    let revision: Int
}

/// One prepared insertion: the machine stays in Insert mode until finish or cancel.
struct VimInsertTransaction: Sendable {
    let id: String
    var machine: VimMachine
    let entry: [VimKey]
    let count: Int?
    let path: String
    var chunkSequence = 0
    var lastChunk: String?
}

/// UTF-16 ranges cover source text, excluding the displayed labels and hidden suffixes.
struct VimReadReference: Sendable {
    let id: String
    let path: String
    let digest: UInt64
    let spans: [NSRange]
}

/// One caller's editing lifetime in a workspace.
struct VimSession: Sendable {
    let id: String
    let editorID: String
    var workspaceID: String
    var title: String
    var readOnly: Bool
    var generation: Int
    /// Text files as last committed to or read from the shared draft.
    var committedFiles: [String: String]
    var state: VimEditorState
    var sequence = 0
    var treeRevision = 1
    var treeRoot = "."
    var expanded: Set<String> = []
    var selectedPath: String?
    private var references: [String: VimReferenceTarget] = [:]
    private var referenceOrder: [String] = []
    private var referenceCounter = 0
    var reads: [VimReadReference] = []
    mutating func rememberRead(path: String, digest: UInt64, spans: [NSRange]) -> String {
        let id = "vim_read_" + UUID().uuidString
        if reads.count == VimLimits.references { reads.removeFirst() }
        reads.append(.init(id: id, path: path, digest: digest, spans: spans))
        return id
    }

    mutating func invalidateReads(changedFrom previous: [String: String], to files: [String: String]) {
        let paths = Set(reads.map(\.path)).filter { path in
            guard let old = previous[path], let new = files[path] else { return true }
            return !old.utf8.elementsEqual(new.utf8)
        }
        reads.removeAll { paths.contains($0.path) }
    }
    var insert: VimInsertTransaction?
    var receipts: [String: String] = [:]
    var receiptOrder: [String] = []
    var retired: Set<String> = []
    var lastOperation: String?

    init(id: String, editorID: String, draft: WorkspaceDraftSnapshot) {
        self.id = id
        self.editorID = editorID
        workspaceID = draft.workspaceID
        title = draft.title
        readOnly = draft.readOnly
        generation = draft.generation
        committedFiles = draft.files
        var state = VimEditorState()
        state.files = draft.files
        state.binaryFiles = draft.binaryFiles
        state.directories = Set(draft.directories)
        state.entry = draft.entry
        state.tabs = [.init(id: state.allocate("vim_tab"))]
        self.state = state
        // Start with the entry file in one window, as opening a workspace does in the Editor.
        if draft.files[draft.entry] != nil {
            var machine = VimMachine(state: state)
            if (try? machine.openPath(draft.entry)) != nil { self.state = machine.state }
        }
    }

    /// The state the caller observes, including a provisional insertion.
    var machineState: VimEditorState { insert?.machine.state ?? state }

    func machine() -> VimMachine {
        var machine = VimMachine(state: state)
        machine.state.message = nil
        machine.state.messageIsError = false
        machine.state.effects = []
        machine.state.changedPaths = []
        return machine
    }

    // MARK: References

    mutating func reference() -> String {
        referenceCounter += 1
        let id = "vim_ref_\(referenceCounter)"
        let current = machineState
        let windowID = current.activeWindowID
        let bufferID = windowID.flatMap { current.windows[$0]?.bufferID }
        references[id] = .init(
            windowID: windowID, bufferID: bufferID, revision: bufferID.flatMap { current.buffers[$0]?.revision } ?? 0)
        referenceOrder.append(id)
        if referenceOrder.count > VimLimits.references {
            references[referenceOrder.removeFirst()] = nil
        }
        return id
    }

    /// A reference stays valid while the same window shows the same buffer content.
    func validate(_ reference: String?) throws {
        guard let reference, let target = references[reference] else { throw VimError.staleReference }
        let windowID = state.activeWindowID
        let bufferID = windowID.flatMap { state.windows[$0]?.bufferID }
        guard target.windowID == windowID, target.bufferID == bufferID else { throw VimError.staleReference }
        if let bufferID, state.buffers[bufferID]?.revision != target.revision { throw VimError.staleReference }
    }

    mutating func retire(_ editingID: String, receipt: String) {
        retired.insert(editingID)
        receipts[editingID] = receipt
        receiptOrder.append(editingID)
        if receiptOrder.count > VimLimits.receipts { receipts[receiptOrder.removeFirst()] = nil }
    }

    // MARK: Reconciliation

    /// Apply a draft written by another client, such as Editor tools, a native save or a savepoint restore.
    mutating func reconcile(with draft: WorkspaceDraftSnapshot) {
        invalidateReads(changedFrom: committedFiles, to: draft.files)
        let previousPaths = Set(state.textFiles.keys).union(state.binaryFiles.keys).union(state.directories)
        title = draft.title
        readOnly = draft.readOnly
        state.files = draft.files
        state.binaryFiles = draft.binaryFiles
        state.directories = Set(draft.directories)
        state.entry = draft.entry
        var machine = VimMachine(state: state)
        for id in machine.state.bufferOrder {
            guard var buffer = machine.state.buffers[id] else { continue }
            guard let text = draft.files[buffer.path] else {
                machine.unloadBuffer(id)
                continue
            }
            if buffer.text != text {
                let loaded = VimBufferState(id: "", path: buffer.path, text: text)
                buffer.replaceLines(0..<buffer.lineCount, with: loaded.lines)
                buffer.finalNewline = loaded.finalNewline
                buffer.crlf = loaded.crlf
                buffer.undo.removeAll()
                buffer.redo.removeAll()
                machine.state.buffers[id] = buffer
            }
        }
        for (windowID, var window) in machine.state.windows {
            if let bufferID = window.bufferID, let buffer = machine.state.buffers[bufferID] {
                window.cursor.line = min(window.cursor.line, buffer.lineCount - 1)
                window.cursor.column = min(window.cursor.column, max(0, buffer.length(window.cursor.line) - 1))
            }
            machine.state.windows[windowID] = window
        }
        state = machine.state
        committedFiles = draft.files
        generation = draft.generation
        let paths = Set(draft.files.keys).union(draft.binaryFiles.keys).union(draft.directories)
        if paths != previousPaths { treeRevision += 1 }
        sequence += 1
    }
}
