import Foundation
import FunctionContracts

/// One Vim surface: the session an editor identity keeps for one open workspace.
public struct VimSurfaceKey: Hashable, Sendable {
    public let editorID: String
    public let workspaceID: String
}

/// How a surface changed: content only, selected by its caller (raise its window) or closed.
public enum VimSurfaceChange: Sendable { case changed, selected, closed }

/// Caller-scoped Vim sessions over the shared workspace draft. Model cognition never enters this owner.
/// Each open workspace keeps its own session; the selected workspace's session is the caller's active one.
public actor VimService: ArtifactStreaming {
    let workspace: any WorkspaceDraftAccess
    /// The active session of each editor identity, for its selected workspace.
    var sessions: [String: VimSession] = [:]
    /// Sessions of open but unselected workspaces, keeping buffers, layout, cursors and undo history.
    private var parked: [String: [String: VimSession]] = [:]
    private var busy: Set<String> = []
    private var admitted = 0
    private var closed = false
    private var sessionCounter = 0
    private var editingCounter = 0
    private var observers: [UUID: @Sendable (VimSurfaceKey, VimSurfaceChange) -> Void] = [:]

    public init(workspace: any WorkspaceDraftAccess) {
        self.workspace = workspace
    }

    static let lifecycle: Set<String> = [
        "createWorkspace", "resumeWorkspace", "renameWorkspace", "describeWorkspace", "saveWorkspace",
        "deselectWorkspace", "closeWorkspace", "createSavepoint", "compareWithSavepoint", "restoreSavepoint",
        "publishWorkspace",
    ]
    private static let readOnlyLifecycle: Set<String> = ["compareWithSavepoint", "describeWorkspace"]

    // MARK: Admission

    public func handle(_ invocation: any FunctionInput) async throws -> String {
        guard invocation.context.workspaceAccess != nil, let editorID = invocation.context.workspaceEditorID else {
            throw ActionExecutionError.invalidInvocation
        }
        let function = invocation.call.actionPath.function
        return try await admit(editorID) {
            try await self.dispatch(
                function, args: invocation.call.parameters, editorID: editorID, invocation: invocation)
        }
    }

    /// One operation per caller and eight overall, with no waiting queue.
    private func admit<Value: Sendable>(_ editorID: String, _ operation: () async throws -> Value) async throws -> Value
    {
        try Task.checkCancellation()
        guard !closed else { throw VimError.cancelled }
        guard !busy.contains(editorID), admitted < 8 else { throw VimError.vimBusy }
        busy.insert(editorID)
        admitted += 1
        defer {
            busy.remove(editorID)
            admitted -= 1
        }
        return try await operation()
    }

    // MARK: Observation

    /// Register a change observer. It receives the surface whose snapshot changed and how.
    public func observe(_ observer: @escaping @Sendable (VimSurfaceKey, VimSurfaceChange) -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        return id
    }

    public func stopObserving(_ id: UUID) { observers[id] = nil }

    /// Publishes the caller's active surface.
    func publish(_ editorID: String, change: VimSurfaceChange = .changed) {
        guard let session = sessions[editorID] else { return }
        notify(Self.key(session), change)
    }

    private func notify(_ key: VimSurfaceKey, _ change: VimSurfaceChange) {
        for observer in observers.values { observer(key, change) }
    }

    static func key(_ session: VimSession) -> VimSurfaceKey {
        .init(editorID: session.editorID, workspaceID: session.workspaceID)
    }

    func context(editorID: String) -> VimContext? {
        guard var session = sessions[editorID] else { return nil }
        let reference = session.reference()
        sessions[editorID] = session
        return VimObservation.context(session, reference: reference)
    }

    func workspaceFacts(editorID: String) -> VimWorkspaceFacts? {
        sessions[editorID].map(VimObservation.workspace)
    }

    func treeFacts(editorID: String) -> VimTreeFacts? {
        sessions[editorID].map { VimObservation.tree($0) }
    }

    func surface(editorID: String) -> VimSession? { sessions[editorID] }

    /// The session of one surface, active or parked.
    func session(_ key: VimSurfaceKey) -> VimSession? {
        if let active = sessions[key.editorID], active.workspaceID == key.workspaceID { return active }
        return parked[key.editorID]?[key.workspaceID]
    }

    public var surfaceKeys: [VimSurfaceKey] {
        sessions.values.map(Self.key) + parked.values.flatMap { $0.values.map(Self.key) }
    }

    private var sessionCount: Int { sessions.count + parked.values.reduce(0) { $0 + $1.count } }

    // MARK: Dispatch

    private func dispatch(_ function: String, args: [String: String], editorID: String, invocation: any FunctionInput)
        async throws -> String
    {
        if Self.lifecycle.contains(function) {
            return try await lifecycle(function, editorID: editorID, invocation: invocation)
        }
        var session = try await sync(editorID)
        if session.insert != nil,
            ![
                "inspect", "insertText", "finishInsert", "cancelInsert", "listBuffers", "listLayout", "listFiles",
                "showTree", "viewLines",
            ].contains(function)
        {
            throw VimError.editingBusy
        }
        let original = session
        do {
            return try await execute(function, args: args, session: &session)
        } catch let error as VimError where error.isEditorError {
            return try recordEditorError(error, in: original, operation: function)
        }
    }

    /// Runs one Vim Action against the caller's session.
    private func execute(_ function: String, args: [String: String], session: inout VimSession) async throws -> String {
        let editorID = session.editorID
        switch function {
        case "inspect":
            let reference = session.reference()
            sessions[editorID] = session
            return try encode(VimObservation.context(session, reference: reference))
        case "keys":
            try session.validate(args["reference"])
            let keys = try VimKeyNotation.parse(try required(args, "keys", limit: VimLimits.input))
            var machine = session.machine()
            try machine.run(keys)
            return try await commit(&session, machine, operation: "keys")
        case "ex":
            try session.validate(args["reference"])
            var command = try required(args, "command", limit: VimLimits.input)
            if command.hasSuffix("\n") { command.removeLast() }
            var machine = session.machine()
            try machine.ex(command)
            try machine.finishCommand()
            return try await commit(&session, machine, operation: "ex")
        case "insert":
            try session.validate(args["reference"])
            let entry = try VimKeyNotation.parse(try required(args, "entry", limit: 256))
            let text = try required(args, "text", limit: VimLimits.chunk, allowEmpty: true)
            var machine = session.machine()
            try machine.run(entry, allowInsert: true)
            guard let pending = machine.insertSession else {
                throw VimError.invalidArgument("entry must end in Insert or Replace mode, for example i, A, o or ciw")
            }
            machine.insertLiteral(text)
            let typed = machine.insertSession?.typed ?? pending.typed
            try machine.insertKey(.escape)
            try machine.finishCommand()
            machine.recordLiteralInsert(entry: entry, text: typed, count: nil)
            return try await commit(&session, machine, operation: "insert")
        case "prepareInsert":
            try session.validate(args["reference"])
            guard let instruction = args["instruction"], !instruction.isEmpty else {
                throw VimError.invalidArgument("instruction is required")
            }
            return try await beginInsert(
                &session, entryText: try required(args, "entry", limit: 256), instruction: instruction)
        case "beginInsert":
            try session.validate(args["reference"])
            return try await beginInsert(&session, entryText: try required(args, "entry", limit: 256))
        case "insertText":
            let id = try required(args, "editingID", limit: 64)
            guard let raw = args["chunkSequence"], let sequence = Int(raw) else {
                throw VimError.invalidArgument("chunkSequence must be a positive integer")
            }
            return try appendChunk(
                &session, id: id, sequence: sequence,
                text: try required(args, "text", limit: VimLimits.chunk, allowEmpty: true))
        case "finishInsert":
            return try await finishInsert(&session, id: try required(args, "editingID", limit: 64))
        case "cancelInsert":
            return try cancelInsert(&session, id: try required(args, "editingID", limit: 64))
        case "listBuffers":
            let state = session.machineState
            var rows = state.bufferOrder.enumerated().compactMap { offset, id -> [String: String]? in
                guard let buffer = state.buffers[id] else { return nil }
                let windows = state.windows.values.filter { $0.bufferID == id }.map(\.id).sorted()
                return [
                    "number": String(offset + 1), "bufferID": id, "path": buffer.path,
                    "revision": String(buffer.revision),
                    "dirty": String(buffer.dirty), "windowIDs": windows.joined(separator: ","),
                ]
            }
            if let after = args["after"], let index = rows.firstIndex(where: { $0["bufferID"] == after }) {
                rows.removeFirst(index + 1)
            }
            return try encode(["buffers": rows])
        case "openBuffer":
            try session.validate(args["reference"])
            let path = try VimMachine.path(try required(args, "path", limit: 1024))
            var machine = session.machine()
            try machine.openPath(path)
            return try await commit(&session, machine, operation: "openBuffer")
        case "closeBuffer":
            try session.validate(args["reference"])
            let id = try required(args, "bufferID", limit: 64)
            guard session.state.buffers[id] != nil else { throw VimError.unknownBuffer(id) }
            var machine = session.machine()
            if args["discard"] == "true" {
                let saved = VimBufferState(
                    id: id, path: machine.state.buffers[id]!.path, text: machine.state.buffers[id]!.savedText)
                machine.state.files[saved.path] = saved.text
                machine.state.buffers[id] = nil
                machine.state.buffers[id] = saved
            }
            machine.unloadBuffer(id)
            return try await commit(&session, machine, operation: "closeBuffer")
        case "writeBuffer":
            try session.validate(args["reference"])
            var machine = session.machine()
            machine.state.effects = [.write]
            return try await commit(&session, machine, operation: "writeBuffer")
        case "listLayout":
            return try encode(Self.layout(session.machineState))
        case "splitWindow":
            try session.validate(args["reference"])
            guard let orientation = VimSplitOrientation(rawValue: args["orientation"] ?? "") else {
                throw VimError.invalidArgument("orientation must be horizontal or vertical")
            }
            let path = try args["path"].map { try VimMachine.path($0) }
            var machine = session.machine()
            try machine.split(orientation, path: path, empty: false)
            if let rawLine = args["line"] {
                try machine.requireBuffer()
                guard let line = Int(rawLine), (1...machine.buffer.lineCount).contains(line) else {
                    throw VimError.invalidArgument("line must be between 1 and " + String(machine.buffer.lineCount))
                }
                machine.cursor = .init(line: line - 1, column: 0)
                machine.window.curswant = 0
                machine.window.top = max(0, line - 1 - machine.viewportHeight / 2)
            }
            return try await commit(&session, machine, operation: "splitWindow")
        case "focusWindow":
            try session.validate(args["reference"])
            var machine = session.machine()
            try machine.focusWindow(try required(args, "windowID", limit: 64))
            return try await commit(&session, machine, operation: "focusWindow")
        case "closeWindow":
            try session.validate(args["reference"])
            var machine = session.machine()
            try machine.closeWindow(force: true)
            return try await commit(&session, machine, operation: "closeWindow")
        case "openTab":
            try session.validate(args["reference"])
            let path = try args["path"].map { try VimMachine.path($0) }
            var machine = session.machine()
            try machine.openTab(path: path)
            return try await commit(&session, machine, operation: "openTab")
        case "focusTab":
            try session.validate(args["reference"])
            let id = try required(args, "tabID", limit: 64)
            guard let index = session.state.tabs.firstIndex(where: { $0.id == id }) else { throw VimError.missingTab }
            var machine = session.machine()
            try machine.focusTab(index: index)
            return try await commit(&session, machine, operation: "focusTab")
        case "closeTab":
            try session.validate(args["reference"])
            var machine = session.machine()
            try machine.closeTab()
            return try await commit(&session, machine, operation: "closeTab")
        default:
            return try await files(function, args: args, session: &session)
        }
    }

    /// A command that failed the way it does in Vim, such as a missing pattern or an unknown command, is an editor
    /// message and not an Action failure: the text stays as it was, the message line shows the error and the model
    /// receives it as the result.
    func recordEditorError(_ error: VimError, in original: VimSession, operation: String) throws -> String {
        var session = original
        session.state.message = error.editorMessage
        session.state.messageIsError = true
        session.sequence += 1
        session.lastOperation = operation
        let reference = session.reference()
        sessions[session.editorID] = session
        publish(session.editorID)
        let state = session.machineState
        let window = state.activeWindowID.flatMap { state.windows[$0] }
        let buffer = window?.bufferID.flatMap { state.buffers[$0] }
        return try encode(
            Receipt(
                operation: operation, sequence: session.sequence, outcome: "error", reference: reference,
                mode: state.mode.rawValue, path: buffer?.path,
                cursor: buffer != nil
                    ? window.map { .init(line: $0.cursor.line + 1, column: $0.cursor.column + 1) } : nil,
                changedRanges: [], saved: nil, message: error.editorMessage,
                note: "Nothing was changed. This is an editor message, as in Vim; choose another command.",
                errorCode: error.code))
    }

    // MARK: Workspace lifecycle

    private func lifecycle(_ function: String, editorID: String, invocation: any FunctionInput) async throws -> String {
        if let session = sessions[editorID], session.insert != nil, !Self.readOnlyLifecycle.contains(function) {
            throw VimError.editingBusy
        }
        let target = invocation.call.parameters["workspaceID"]
        let result = try await workspace.perform(invocation: invocation)
        switch function {
        case "createWorkspace", "resumeWorkspace":
            park(editorID)
            await prune(editorID)
            _ = try? await sync(editorID)
            publish(editorID, change: .selected)
        case "deselectWorkspace":
            park(editorID)
        case "closeWorkspace":
            if let id = target ?? sessions[editorID]?.workspaceID { close(.init(editorID: editorID, workspaceID: id)) }
            await prune(editorID)
        case "saveWorkspace", "publishWorkspace":
            if var session = sessions[editorID] {
                markSaved(&session)
                sessions[editorID] = session
                publish(editorID)
            }
        default: break
        }
        return result
    }

    private func markSaved(_ session: inout VimSession) {
        for id in session.state.bufferOrder {
            guard var buffer = session.state.buffers[id] else { continue }
            buffer.savedText = buffer.text
            session.state.buffers[id] = buffer
        }
    }

    /// Moves the caller's active session aside when its workspace is no longer selected.
    private func park(_ editorID: String) {
        guard let session = sessions.removeValue(forKey: editorID) else { return }
        parked[editorID, default: [:]][session.workspaceID] = session
        notify(Self.key(session), .changed)
    }

    private func close(_ key: VimSurfaceKey) {
        if sessions[key.editorID]?.workspaceID == key.workspaceID {
            sessions[key.editorID] = nil
        } else if parked[key.editorID]?.removeValue(forKey: key.workspaceID) == nil {
            return
        }
        if parked[key.editorID]?.isEmpty == true { parked[key.editorID] = nil }
        notify(key, .closed)
    }

    /// Drops sessions of workspaces the shared editing service no longer holds open for the caller.
    private func prune(_ editorID: String) async {
        let open = await workspace.openWorkspaceIDs(editorID: editorID)
        for id in parked[editorID].map({ Array($0.keys) }) ?? [] where !open.contains(id) {
            close(.init(editorID: editorID, workspaceID: id))
        }
        if let active = sessions[editorID], !open.contains(active.workspaceID) { close(Self.key(active)) }
    }

    /// Read the caller's draft and bring the session for the selected workspace up to date with it.
    private func sync(_ editorID: String) async throws -> VimSession {
        guard let draft = try await workspace.draft(editorID: editorID) else {
            park(editorID)
            throw VimError.missingWorkspace
        }
        if sessions[editorID]?.workspaceID != draft.workspaceID {
            park(editorID)
            if let resumed = parked[editorID]?.removeValue(forKey: draft.workspaceID) {
                if parked[editorID]?.isEmpty == true { parked[editorID] = nil }
                sessions[editorID] = resumed
            }
        }
        if var session = sessions[editorID] {
            if session.generation != draft.generation || session.readOnly != draft.readOnly {
                session.reconcile(with: draft)
                sessions[editorID] = session
                publish(editorID)
            }
            return session
        }
        guard sessionCount < VimLimits.sessions else { throw VimError.vimCapacity }
        sessionCounter += 1
        let session = VimSession(id: "vim_session_\(sessionCounter)", editorID: editorID, draft: draft)
        sessions[editorID] = session
        publish(editorID)
        return session
    }

    // MARK: Commit

    /// Commit a candidate machine state: persist changed files, run write effects and return a receipt.
    func commit(_ session: inout VimSession, _ machine: VimMachine, operation: String, target: String? = nil)
        async throws -> String
    {
        var state = machine.state
        let effects = state.effects
        state.effects = []
        let files = state.textFiles
        var saved = false
        let entry = state.entry
        // Swift String equality is canonically equivalent; a literal replacement can change only UTF-8 spelling.
        let textChanged =
            entry != session.state.entry || files != session.committedFiles
            || state.changedPaths.contains { path in
                guard let old = session.committedFiles[path], let new = files[path] else { return false }
                return !old.utf8.elementsEqual(new.utf8)
            }
        if textChanged {
            do {
                session.generation = try await workspace.commitDraft(
                    editorID: session.editorID, expecting: session.generation, files: files, entry: entry)
            } catch is WorkspaceDraftConflict {
                throw VimError.staleReference
            }
            session.invalidateReads(changedFrom: session.committedFiles, to: files)
            session.committedFiles = files
        }
        state.files = files
        session.state = state
        if effects.contains(.write) {
            try await workspace.saveDraft(editorID: session.editorID)
            markSaved(&session)
            saved = true
        }
        session.sequence += 1
        session.lastOperation = operation
        var receipt = receipt(
            &session, operation: operation, changes: machine.changedRanges, saved: saved, textChanged: textChanged)
        if let target {
            receipt.path = target
            receipt.revision = machine.revisionToken(for: target)
        }
        sessions[session.editorID] = session
        publish(session.editorID)
        return try encode(receipt)
    }

    struct Receipt: Encodable {
        let operation: String
        let sequence: Int
        let outcome: String
        let reference: String
        let mode: String
        var path: String?
        var revision: String? = nil
        let cursor: VimPositionFacts?
        let changedRanges: [[String: String]]
        let saved: Bool?
        let message: String?
        /// Present when a command touched lines but the text ended up identical to before.
        let note: String?
        /// Stable code of an editor error; the outcome is then `error`.
        var errorCode: String? = nil
    }

    private func receipt(
        _ session: inout VimSession, operation: String, changes: [String: ClosedRange<Int>], saved: Bool,
        textChanged: Bool
    )
        -> Receipt
    {
        let reference = session.reference()
        let state = session.machineState
        let window = state.activeWindowID.flatMap { state.windows[$0] }
        let buffer = window?.bufferID.flatMap { state.buffers[$0] }
        return .init(
            operation: operation, sequence: session.sequence, outcome: "completed", reference: reference,
            mode: state.mode.rawValue, path: buffer?.path,
            cursor: buffer != nil ? window.map { .init(line: $0.cursor.line + 1, column: $0.cursor.column + 1) } : nil,
            changedRanges: !textChanged
                ? []
                : changes.sorted { $0.key < $1.key }.map {
                    ["path": $0.key, "firstLine": String($0.value.lowerBound), "lastLine": String($0.value.upperBound)]
                },
            saved: saved ? true : nil, message: state.message,
            note: !textChanged && !changes.isEmpty
                ? "No net change: the text is identical to before. Read the line and choose a different edit." : nil)
    }

    // MARK: Insertion

    private func beginInsert(_ session: inout VimSession, entryText: String, instruction: String? = nil) async throws
        -> String
    {
        let entry = try VimKeyNotation.parse(entryText)
        var machine = session.machine()
        guard let bufferID = machine.bufferID, let original = machine.state.buffers[bufferID]?.text else {
            throw VimError.missingBuffer
        }
        try machine.run(entry, allowInsert: true)
        guard machine.insertSession != nil else {
            throw VimError.invalidArgument("entry must end in Insert or Replace mode, for example i, A, o or ciw")
        }
        machine.renewBudget()
        editingCounter += 1
        let id = "vim_editing_\(editingCounter)"
        let path = machine.buffer.path
        session.insert = .init(id: id, machine: machine, entry: entry, count: nil, path: path)
        session.sequence += 1
        sessions[session.editorID] = session
        publish(session.editorID)
        let current = machine.buffer.text
        let removed = Self.removedText(original, current)
        let cursor = machine.cursor
        let lines = machine.buffer.lines
        let before = (lines[..<cursor.line] + [String(lines[cursor.line].prefix(cursor.column))]).joined(
            separator: "\n")
        let after = ([String(lines[cursor.line].dropFirst(cursor.column))] + lines[(cursor.line + 1)...]).joined(
            separator: "\n")
        if let instruction {
            let line = cursor.line + 1
            return try encode(
                ArtifactEditPreparation(
                    streamID: id, path: path, instruction: instruction,
                    selection: .init(
                        start: line, end: line, before: String(before.suffix(3000)), selected: removed,
                        after: String(after.prefix(3000)))))
        }
        let result: [String: String] = [
            "editingID": id, "path": path, "line": String(cursor.line + 1), "column": String(cursor.column + 1),
            "mode": machine.state.mode.rawValue, "selected": removed,
            "before": String(before.suffix(3000)), "after": String(after.prefix(3000)),
            "beforeClipped": String(before.count > 3000), "afterClipped": String(after.count > 3000),
        ]
        return try encode(result)
    }

    /// Text removed by an entry such as `ciw`, from the common prefix and suffix of both versions.
    static func removedText(_ original: String, _ current: String) -> String {
        let old = Array(original)
        let new = Array(current)
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
            old[old.count - 1 - suffix] == new[new.count - 1 - suffix]
        {
            suffix += 1
        }
        return String(old[prefix..<(old.count - suffix)])
    }

    private func transaction(_ session: VimSession, _ id: String) throws -> VimInsertTransaction {
        guard let insert = session.insert, insert.id == id else { throw VimError.closedEditing }
        return insert
    }

    private func appendChunk(_ session: inout VimSession, id: String, sequence: Int, text: String) throws -> String {
        var insert = try transaction(session, id)
        if sequence == insert.chunkSequence, insert.lastChunk == text, sequence > 0 {
            return try encode(["editingID": id, "chunkSequence": String(sequence), "status": "accepted"])
        }
        guard sequence == insert.chunkSequence + 1 else { throw VimError.invalidChunkSequence }
        insert.machine.insertLiteral(text)
        insert.chunkSequence = sequence
        insert.lastChunk = text
        session.insert = insert
        session.sequence += 1
        sessions[session.editorID] = session
        publish(session.editorID)
        return try encode(["editingID": id, "chunkSequence": String(sequence), "status": "accepted"])
    }

    private func finishInsert(_ session: inout VimSession, id: String) async throws -> String {
        if session.insert?.id != id, let receipt = session.receipts[id] { return receipt }
        let insert = try transaction(session, id)
        var machine = insert.machine
        machine.renewBudget()
        let typed = machine.insertSession?.typed ?? ""
        try machine.insertKey(.escape)
        try machine.finishCommand()
        machine.recordLiteralInsert(entry: insert.entry, text: typed, count: insert.count)
        session.insert = nil
        do {
            let receipt = try await commit(&session, machine, operation: "finishInsert")
            session = sessions[session.editorID] ?? session
            session.retire(id, receipt: receipt)
            sessions[session.editorID] = session
            return receipt
        } catch {
            // A failed commit keeps the prepared insertion so the caller can retry or cancel it.
            session.insert = insert
            sessions[session.editorID] = session
            throw error
        }
    }

    private func cancelInsert(_ session: inout VimSession, id: String) throws -> String {
        if session.insert?.id != id, session.retired.contains(id) {
            return try encode(["editingID": id, "status": "closed"])
        }
        _ = try transaction(session, id)
        session.insert = nil
        let receipt = try encode(["editingID": id, "status": "cancelled"])
        session.retire(id, receipt: receipt)
        session.sequence += 1
        sessions[session.editorID] = session
        publish(session.editorID)
        return receipt
    }

    // MARK: ArtifactStreaming bridge for Writer source generation

    public func append(streamID: String, editorID: String, text: String) async throws {
        try await admit(editorID) {
            guard var session = self.sessions[editorID], let insert = session.insert, insert.id == streamID else {
                throw VimError.closedEditing
            }
            guard text.utf8.count <= VimLimits.chunk else { throw VimError.vimCapacity }
            _ = try self.appendChunk(&session, id: streamID, sequence: insert.chunkSequence + 1, text: text)
        }
    }

    public func complete(streamID: String, editorID: String) async throws -> String {
        try await admit(editorID) {
            guard var session = self.sessions[editorID] else { throw VimError.closedEditing }
            return try await self.finishInsert(&session, id: streamID)
        }
    }

    public func abort(streamID: String, editorID: String) async throws {
        guard var session = sessions[editorID], session.insert?.id == streamID else { return }
        _ = try cancelInsert(&session, id: streamID)
    }

    public func revoke(editorID: String) async {
        if var session = sessions[editorID], let insert = session.insert {
            _ = try? cancelInsert(&session, id: insert.id)
        }
        await workspace.revoke(editorID: editorID)
    }

    public func settle(editorID: String) async throws {
        if var session = sessions[editorID], let insert = session.insert {
            _ = try? cancelInsert(&session, id: insert.id)
            sessions[editorID] = session
            publish(editorID)
        }
        try await workspace.settle(editorID: editorID)
    }

    public func release(editorID: String) async throws {
        if var session = sessions[editorID], let insert = session.insert {
            _ = try? cancelInsert(&session, id: insert.id)
        }
        for key in surfaceKeys where key.editorID == editorID { close(key) }
        try await workspace.release(editorID: editorID)
    }

    public func shutdown() {
        closed = true
        sessions.removeAll()
        parked.removeAll()
        observers.removeAll()
    }

    // MARK: Native input

    /// Run keys typed on the native surface against the displayed sequence. Only the selected workspace accepts input.
    public func nativeKeys(_ key: VimSurfaceKey, keys: String, sequence: Int) async throws {
        let editorID = key.editorID
        try await admit(editorID) {
            var session = try await self.sync(editorID)
            guard session.workspaceID == key.workspaceID else { throw VimError.notSelected }
            guard session.insert == nil else { throw VimError.editingBusy }
            guard session.sequence == sequence else { throw VimError.staleReference }
            let original = session
            do {
                var machine = session.machine()
                try machine.run(try VimKeyNotation.parse(keys))
                _ = try await self.commit(&session, machine, operation: "nativeInput")
            } catch let error as VimError where error.isEditorError {
                _ = try self.recordEditorError(error, in: original, operation: "nativeInput")
            }
        }
    }

    // MARK: Helpers

    func required(_ args: [String: String], _ key: String, limit: Int, allowEmpty: Bool = false) throws -> String {
        guard let value = args[key], allowEmpty || !value.isEmpty else {
            throw VimError.invalidArgument("\(key) is required")
        }
        guard value.utf8.count <= limit else { throw VimError.vimCapacity }
        return value
    }

    func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func layout(_ state: VimEditorState) -> [String: [[String: String]]] {
        let tabs = state.tabs.enumerated().map { offset, tab in
            [
                "tabID": tab.id, "number": String(offset + 1), "active": String(offset == state.activeTab),
                "activeWindowID": tab.activeWindowID ?? "", "layout": tab.layout.map(describe) ?? "",
            ]
        }
        let windows = state.windows.values.sorted { $0.id < $1.id }.map { window in
            [
                "windowID": window.id, "bufferID": window.bufferID ?? "",
                "path": window.bufferID.flatMap { state.buffers[$0]?.path } ?? "",
                "line": String(window.cursor.line + 1), "column": String(window.cursor.column + 1),
            ]
        }
        return ["tabs": tabs, "windows": windows]
    }

    static func describe(_ node: VimLayoutNode) -> String {
        switch node {
        case .window(let id): id
        case .split(let orientation, let children):
            orientation.rawValue + "(" + children.map(describe).joined(separator: ", ") + ")"
        }
    }
}

extension VimMachine {
    static func path(_ raw: String) throws -> String {
        var path = raw.trimmingCharacters(in: .whitespaces)
        while path.hasPrefix("./") { path.removeFirst(2) }
        guard let normalized = VimPaths.normalize(path), VimPaths.isFile(normalized) else { throw VimError.invalidPath }
        return normalized
    }
}
