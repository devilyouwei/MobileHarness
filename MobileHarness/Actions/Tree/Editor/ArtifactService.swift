import Foundation
import FunctionContracts
import StorageCore
import StorageDatabase
import StorageFiles
import UI

enum ArtifactText: String {
    case project = "Project"
    case saved = "Project saved"

    func localized(in language: AppLanguage) -> String {
        let table: ActionDocTable = "Editor"
        return table.text(rawValue, language: language.rawValue) ?? rawValue
    }
}

public protocol ArtifactCapability: Sendable {
    func perform(invocation: any FunctionInput) async throws -> String
}

/// Deterministic editing scoped to the authenticated delegation. Model cognition never enters this owner.
public actor ArtifactService: ArtifactCapability, WorkspaceDraftAccess {
    /// Shows or refreshes a workspace's source window and returns its window facts.
    public typealias Present = @Sendable (WorkspaceID, String, String, [String: String]) async throws -> String
    private struct Session {
        let id: WorkspaceID
        let access: WorkspaceAccess
        let nativeSessionID: String?
        var title: String
        var entry: String
        let editor: ArtifactEditing
        var revision: UUID?
        var readOnly = false
        /// A read-only view opened by `openWorkspace`, not an editing session.
        var viewing = false
        var tabs: [String] = []
        var stream: UUID?
        var lastCheckpoint = ContinuousClock.now
        var savepoints: [String: (ArtifactDraft, String)] = [:]
        var editBase: ArtifactDraft?
        var generation = 0
    }
    private let recoveryDisk: DiskFileStore?
    private let workspace: ArtifactWorkspace
    private let language: @Sendable () -> AppLanguage
    private let sourceSaved: @Sendable (WorkspaceID, String, String, [String: String]) async -> Void
    private let present: Present
    private let prepare: @Sendable (WorkspaceID, Bool) async throws -> Void
    private let describe: @Sendable (WorkspaceID, String?, String?) async throws -> Void
    private let closeWindow: @Sendable (WorkspaceID) async throws -> Void
    private let timeZone: @Sendable () -> TimeZone
    /// The selected session of each editor identity.
    private var sessions: [String: Session] = [:]
    /// Open but unselected sessions by editor identity. They hold no write lease and keep their editor state.
    private var parked: [String: [WorkspaceID: Session]] = [:]
    /// Open workspaces per editor identity, keeping their source and render windows within the Home window limit.
    static let openLimit = 6
    private static let sessionLimit = 12
    private let sourceWindow: @Sendable (String, WorkspaceID) async -> String?
    /// Directory views by caller. A caller without an entry observes the default first page.
    private var catalogViews: [String: WorkspaceCatalogView] = [:]
    private static let catalogViewLimit = 16
    private var admitting: Set<String> = []
    private var lockedProjects: Set<WorkspaceID> = []
    private enum Lane { case mutation, observation }
    private struct Work {
        let editorID: String?
        let lane: Lane
        let cleanup: Bool
        let cancel: @Sendable () -> Void
        let join: @Sendable () async -> Void
    }
    private var work: [UUID: Work] = [:]
    private var revoked: Set<String> = []
    private var releases: [String: Task<Void, any Error>] = [:]
    private var shutdownTask: Task<Void, any Error>?
    private var closed = false
    private var cleanupFailure: (any Error)?
    public init(
        workspace: ArtifactWorkspace, recoveryDisk: DiskFileStore? = nil,
        language: @escaping @Sendable () -> AppLanguage = { .english },
        prepare: @escaping @Sendable (WorkspaceID, Bool) async throws -> Void = { _, _ in },
        closeWindow: @escaping @Sendable (WorkspaceID) async throws -> Void = { _ in },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        sourceWindow: @escaping @Sendable (String, WorkspaceID) async -> String? = { _, _ in nil },
        describe: @escaping @Sendable (WorkspaceID, String?, String?) async throws -> Void = { _, _, _ in },
        sourceSaved: @escaping @Sendable (WorkspaceID, String, String, [String: String]) async -> Void = { _, _, _, _ in
        },
        present: @escaping Present
    ) {
        self.recoveryDisk = recoveryDisk
        self.prepare = prepare
        self.workspace = workspace
        self.language = language
        self.present = present
        self.sourceSaved = sourceSaved
        self.closeWindow = closeWindow
        self.timeZone = timeZone
        self.sourceWindow = sourceWindow
        self.describe = describe
    }
    public func perform(invocation: any FunctionInput) async throws -> String {
        if let request = invocation.attachment as? EditorSaveRequest {
            guard invocation.context.workspaceAccess == .nativeWindow,
                invocation.call.actionPath.description == "Editor.saveWorkspace",
                let id = WorkspaceID(rawValue: request.workspaceID)
            else { throw ActionExecutionError.invalidInvocation }
            return try await run(editorID: "window/" + id.rawValue) {
                if request.recoveryOnly {
                    guard let disk = self.recoveryDisk else { throw ArtifactWorkspaceError.closed }
                    try await EditorRecovery.store(request.changes, id: id, disk: disk)
                    return ""
                }
                let result = try await self.saveUserChanges(request.changes, id: id)
                if let disk = self.recoveryDisk { try await EditorRecovery.store([], id: id, disk: disk) }
                return result
            }
        }
        let owner = invocation.context.workspaceEditorID
        if let owner, let session = sessions[owner] {
            guard session.access == invocation.context.workspaceAccess,
                session.nativeSessionID == nil || session.nativeSessionID == invocation.context.sessionID
            else { throw ActionExecutionError.invalidInvocation }
        }
        // Catalog reads and window labels never change the draft, so they do not wait behind content intake.
        let lane: Lane =
            ["searchWorkspaceCatalog", "pageWorkspaceCatalog", "describeWorkspace"].contains(
                invocation.call.actionPath.function)
            ? .observation : .mutation
        return try await run(editorID: owner, lane: lane) {
            try await self.performAdmitted(invocation: invocation)
        }
    }
    private func performAdmitted(invocation: any FunctionInput) async throws -> String {
        let args = invocation.call.parameters
        let command = invocation.call.actionPath.function
        if command == "prepareEdit", invocation.context.workspaceAccess != .delegatedEdit {
            throw ActionExecutionError.invalidInvocation
        }
        guard let access = invocation.context.workspaceAccess, let editorID = invocation.context.workspaceEditorID
        else {
            throw ActionExecutionError.invalidInvocation
        }
        if command == "searchWorkspaceCatalog" || command == "pageWorkspaceCatalog" {
            let native = invocation.context.workspaceAccess == .nativeWindow
            return command == "searchWorkspaceCatalog"
                ? try await searchCatalog(args, owner: editorID, native: native)
                : try await pageCatalog(args, owner: editorID, native: native)
        }
        if command == "openWorkspace" || command == "deleteWorkspace" {
            guard let raw = args["workspaceID"], let id = WorkspaceID(rawValue: raw) else {
                throw ArtifactWorkspaceError.invalidPath
            }
            if command == "openWorkspace" {
                if invocation.context.workspaceAccess == .browse, let current = sessions[editorID],
                    current.id != id && !current.readOnly
                {
                    throw ArtifactWorkspaceError.busy
                }
                let evidence = try await openWorkspace(id)
                try await workspace.markOpened(id)
                if invocation.context.workspaceAccess == .browse, sessions[editorID]?.id != id {
                    guard sessions[editorID] != nil || sessions.count < 8 else { throw ArtifactWorkspaceError.busy }
                    let base = try await sourceSnapshot(id)
                    sessions[editorID] = Session(
                        id: id, access: access,
                        nativeSessionID: access == .nativeWindow ? invocation.context.sessionID : nil,
                        title: base.title, entry: base.entry, editor: ArtifactEditing(draft: base.draft),
                        revision: base.revision, readOnly: true, viewing: true)
                }
                return evidence
            }
            guard !isOpen(id), lockedProjects.insert(id).inserted else { throw ArtifactWorkspaceError.busy }
            defer { lockedProjects.remove(id) }
            try await prepare(id, true)
            try await workspace.delete(id)
            return try encode(["workspaceID": id.rawValue, "status": "deleted"])
        }
        switch command {
        case "createWorkspace", "resumeWorkspace":
            guard !admitting.contains(editorID) else { throw ArtifactWorkspaceError.busy }
            let requested = args["workspaceID"].flatMap(WorkspaceID.init(rawValue:))
            if let requested {
                guard invocation.context.source == requested.agent || invocation.context.workspaceAccess == .browse
                else {
                    throw ArtifactWorkspaceError.invalidPath
                }
                if sessions[editorID]?.id == requested || parked[editorID]?[requested] != nil {
                    return try await select(
                        requested, editorID: editorID, subtitle: args["subtitle"],
                        presenting: invocation.call.actionPath.description.hasPrefix("Editor."))
                }
            }
            guard openCount(editorID) < Self.openLimit else {
                throw ActionExecutionFailure(
                    code: .resourceBusy,
                    message:
                        "openLimit: \(Self.openLimit) workspaces are open. Close one that is no longer needed first.")
            }
            guard sessionCount + admitting.count < Self.sessionLimit else { throw ArtifactWorkspaceError.busy }
            try park(editorID)
            admitting.insert(editorID)
            defer { admitting.remove(editorID) }
            let id: WorkspaceID
            if let requested {
                id = requested
            } else {
                guard args["workspaceID"] == nil, command == "createWorkspace",
                    invocation.context.workspaceAccess == .browse
                        || invocation.context.workspaceAccess == .nativeWindow,
                    let title = args["title"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    ArtifactFilePath.isFile(args["entry"] ?? "index.html")
                else { throw ArtifactWorkspaceError.invalidPath }
                id = try await workspace.allocateWorkspace(title: title)
            }
            guard !lockedProjects.contains(id) else { throw ArtifactWorkspaceError.busy }
            lockedProjects.insert(id)
            do {
                let original = try await workspace.published(id)
                let checkpoint = try await workspace.checkpoint(for: id)
                let creating = args["createWorkspace"].map { $0 == "true" } ?? (command == "createWorkspace")
                guard creating || original != nil || checkpoint != nil
                else {
                    throw ArtifactWorkspaceError.missingProject
                }
                let entry = args["entry"] ?? checkpoint?.entry ?? original?.entry ?? "index.html"
                guard ArtifactFilePath.isFile(entry) else {
                    throw ArtifactWorkspaceError.invalidPath
                }
                let title =
                    args["title"] ?? checkpoint?.title ?? original?.title
                    ?? ArtifactText.project.localized(in: language())
                guard !title.isEmpty else { throw ArtifactWorkspaceError.invalidTitle }
                var draft = try checkpoint?.draft ?? ArtifactDraft(files: original?.files ?? [:])
                if creating, draft.files[entry] == nil {
                    try draft.create(entry, content: "")
                    try await workspace.checkpoint(
                        .init(
                            workspaceID: id, baseRevision: original?.revision, title: title, entry: entry, draft: draft,
                            interrupted: true))
                }
                sessions[editorID] = Session(
                    id: id, access: access,
                    nativeSessionID: access == .nativeWindow ? invocation.context.sessionID : nil,
                    title: title, entry: entry, editor: ArtifactEditing(draft: draft),
                    revision: original?.revision)
                if command == "createWorkspace" { try await prepare(id, false) }
                // A second editing App such as Vim presents its own source window.
                let presentation =
                    invocation.call.actionPath.description.hasPrefix("Editor.")
                    ? try await present(id, title, entry, draft.files) : "{}"
                try await describe(id, title, args["subtitle"])
                try await workspace.markOpened(id)
                if invocation.context.workspaceAccess == .nativeWindow { try await releaseAdmitted(editorID: editorID) }
                return try workspaceEvidence(
                    id, title: title, entry: entry, entryContent: draft.files[entry], presentation: presentation)
            } catch {
                sessions.removeValue(forKey: editorID)
                lockedProjects.remove(id)
                throw error
            }
        default: break
        }
        if command == "closeWorkspace", let raw = args["workspaceID"], sessions[editorID]?.id.rawValue != raw {
            // An unselected workspace releases its parked session, if any, and its source window.
            guard let id = WorkspaceID(rawValue: raw) else { throw ArtifactWorkspaceError.invalidPath }
            if let session = parked[editorID]?.removeValue(forKey: id) {
                if parked[editorID]?.isEmpty == true { parked[editorID] = nil }
                await session.editor.close()
            }
            try await closeWindow(id)
            return try encode(["workspaceID": id.rawValue, "status": "closed"])
        }
        guard var session = sessions[editorID] else { throw ArtifactWorkspaceError.missingProject }
        if session.readOnly && command != "closeWorkspace" && command != "deselectWorkspace" {
            let reading = ["listFiles", "openFile", "closeFile", "viewLines", "findText", "compareWithSavepoint"]
                .contains(command)
            if !reading {
                guard lockedProjects.insert(session.id).inserted else { throw ArtifactWorkspaceError.busy }
            }
            do {
                let latest = try await sourceSnapshot(session.id)
                try await session.editor.restore(latest.draft)
                session.title = latest.title
                session.entry = latest.entry
                session.revision = latest.revision
                session.readOnly = reading
                if !reading { session.viewing = false }
                sessions[editorID] = session
            } catch {
                if !reading { lockedProjects.remove(session.id) }
                throw error
            }
        }
        if command == "describeWorkspace" {
            try await describe(session.id, nil, args["subtitle"])
            return "Presentation metadata accepted; closed windows remain closed."
        }
        if command == "renameWorkspace" || command == "prepareEdit", let title = args["title"] {
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ArtifactWorkspaceError.invalidTitle
            }
            if command == "renameWorkspace" {
                session.title = title
                let draft = await session.editor.snapshot()
                try await workspace.checkpoint(
                    .init(
                        workspaceID: session.id, baseRevision: session.revision, title: title, entry: session.entry,
                        draft: draft,
                        interrupted: true))
                sessions[editorID] = session
                try await describe(session.id, title, nil)
                return "Title updated: " + title
            }
        }
        guard session.stream == nil else { throw ArtifactWorkspaceError.busy }
        switch command {
        case "listFiles":
            let files = await session.editor.snapshot().files
            let prefix = args["path"] ?? ""
            let paths = files.keys.sorted().filter { prefix.isEmpty || $0 == prefix || $0.hasPrefix(prefix + "/") }
            let others = try await workspace.indexedFiles(session.id).filter {
                files[$0.path] == nil && (prefix.isEmpty || $0.path == prefix || $0.path.hasPrefix(prefix + "/"))
            }
            return try encode(
                paths.map { ["path": $0, "bytes": String(files[$0]?.utf8.count ?? 0)] }
                    + others.map { ["path": $0.path, "bytes": String($0.bytes), "kind": "binary"] })
        case "openFile", "closeFile":
            guard let path = args["path"], await session.editor.snapshot().files[path] != nil else {
                throw ArtifactWorkspaceError.missingFile
            }
            session.tabs.removeAll { $0 == path }
            if command == "openFile" {
                guard session.tabs.count < 64 else { throw ArtifactWorkspaceError.busy }
                session.tabs.append(path)
            }
            sessions[editorID] = session
            return ""
        case "saveWorkspace":
            let draft = await session.editor.snapshot()
            let saved = try await workspace.saveSource(
                id: session.id, expecting: session.revision,
                title: session.title, draft: draft, entry: session.entry)
            sessions[editorID]?.revision = saved.revision
            await sourceSaved(saved.id, saved.title, saved.entry, saved.files)
            try await updateDescription(args["description"], id: saved.id)
            return ""
        case "createFile", "applyEdits":
            var candidate: ArtifactDraft
            if command == "createFile" {
                guard let path = args["path"] else { throw ArtifactWorkspaceError.invalidPath }
                candidate = await session.editor.snapshot()
                try candidate.create(path, content: args["content"] ?? "")
            } else {
                guard let raw = args["edits"] else { throw ArtifactWorkspaceError.invalidInstruction }
                let edits = try JSONDecoder().decode([ArtifactEditing.TextEdit].self, from: Data(raw.utf8))
                candidate = try await session.editor.applyingEdits(edits)
            }
            try await save(session, candidate)
            try await session.editor.restore(candidate)
            session.generation += 1
            sessions[editorID] = session
            return ""
        case "deselectWorkspace":
            try park(editorID)
            return try encode(["workspaceID": session.id.rawValue, "status": "deselected"])
        case "closeWorkspace":
            try await releaseAdmitted(editorID: editorID)
            try await closeWindow(session.id)
            return try encode(["workspaceID": session.id.rawValue, "status": "closed"])
        case "viewLines":
            guard let path = args["path"] ?? session.tabs.last else { throw ArtifactWorkspaceError.invalidPath }
            if let raw = args["line"] {
                guard let line = Int(raw) else { throw ArtifactWorkspaceError.invalidPath }
                return try encode(
                    await session.editor.readLines(
                        path: path, line: line, count: min(200, try integer(args, "limit", 60))))
            }
            return try encode(
                await session.editor.read(
                    path: path, offset: try integer(args, "offset", 0),
                    limit: min(12000, try integer(args, "limit", 2500))))
        case "findText":
            guard let query = args["query"], !query.isEmpty else {
                throw ArtifactWorkspaceError.invalidQuery
            }
            let offset = try integer(args, "offset", 0)
            guard offset >= 0 else { throw ArtifactWorkspaceError.invalidReadRange }
            let files = await session.editor.snapshot().files
            let prefix = args["path"] ?? ""
            switch args["type"] {
            case nil, "content": break
            case "filename":
                let paths = files.keys.sorted().filter {
                    (prefix.isEmpty || $0 == prefix || $0.hasPrefix(prefix + "/")) && Self.globMatches(query, path: $0)
                }
                let page = paths.dropFirst(offset).prefix(16)
                return try encode(
                    SearchResult(
                        matches: page.map { ["path": $0, "bytes": String(files[$0]?.utf8.count ?? 0)] },
                        total: paths.count,
                        nextOffset: offset + page.count < paths.count ? offset + page.count : nil))
            default: throw ArtifactWorkspaceError.invalidQuery
            }
            let flags: String.CompareOptions
            switch args["caseSensitive"] {
            case nil, "true": flags = [.literal]
            case "false": flags = [.literal, .caseInsensitive]
            default: throw ArtifactWorkspaceError.invalidQuery
            }
            var matches: [[String: String]] = []
            var total = 0
            for (path, content) in files.sorted(by: { $0.key < $1.key })
            where prefix.isEmpty || path == prefix || path.hasPrefix(prefix + "/") {
                for (line, text) in content.components(separatedBy: "\n").enumerated()
                where text.range(of: query, options: flags) != nil {
                    if total >= offset, matches.count < 16 {
                        matches.append([
                            "path": path, "line": String(line + 1), "text": String(text.prefix(120)),
                            "textTruncated": String(text.count > 120),
                        ])
                    }
                    total += 1
                }
            }
            return try encode(
                SearchResult(
                    matches: matches, total: total,
                    nextOffset: offset + matches.count < total ? offset + matches.count : nil))
        case "moveFile", "deleteTree":
            guard let path = args["path"] else { throw ArtifactWorkspaceError.invalidPath }
            let movingEntry = session.entry == path || session.entry.hasPrefix(path + "/")
            let destination = command == "moveFile" ? args["destination"] : nil
            guard command != "moveFile" || destination != nil, command != "deleteTree" || !movingEntry else {
                throw ArtifactWorkspaceError.invalidPath
            }
            if movingEntry, let destination {
                let nextEntry = destination + session.entry.dropFirst(path.count)
                guard ArtifactFilePath.isFile(nextEntry) else {
                    throw ArtifactWorkspaceError.invalidPath
                }
            }
            let draft = try await session.editor.relocate(path: path, destination: destination)
            if movingEntry, let destination { session.entry = destination + session.entry.dropFirst(path.count) }
            session.generation += 1
            sessions[editorID] = session
            try await save(session, draft)
            return "Draft updated. Repair affected links/imports, then render the complete change set."
        case "compareWithSavepoint":
            guard let id = args["savepoint"], let (base, _) = session.savepoints[id] else {
                throw ArtifactWorkspaceError.missingFile
            }
            let latest = await session.editor.snapshot()
            let paths = Set(base.files.keys).union(latest.files.keys).sorted().filter {
                base.files[$0] != latest.files[$0] && (args["path"] == nil || args["path"] == $0)
            }
            let offset = try integer(args, "offset", 0)
            guard offset >= 0 else { throw ArtifactWorkspaceError.invalidReadRange }
            let changes = paths.dropFirst(offset).prefix(2).map { path in
                let before = (base.files[path] ?? "").components(separatedBy: "\n")
                let after = (latest.files[path] ?? "").components(separatedBy: "\n")
                let common = zip(before, after).prefix { $0 == $1 }.count
                return [
                    "path": path, "firstChangedLine": String(common + 1),
                    "before": String(before.dropFirst(common).joined(separator: "\n").prefix(300)),
                    "after": String(after.dropFirst(common).joined(separator: "\n").prefix(300)),
                    "note": "Excerpts capped at 300 characters; read files for complete contents.",
                ]
            }
            return try encode(
                SearchResult(
                    matches: changes, total: paths.count,
                    nextOffset: offset + changes.count < paths.count ? offset + changes.count : nil))
        case "createSavepoint":
            guard session.stream == nil else { throw ArtifactWorkspaceError.busy }
            let id = "savepoint_\(session.savepoints.count + 1)"
            session.savepoints[id] = (await session.editor.snapshot(), session.entry)
            sessions[editorID] = session
            return try encode(["savepoint": id])
        case "restoreSavepoint":
            guard let id = args["savepoint"], let (draft, entry) = session.savepoints[id] else {
                throw ArtifactWorkspaceError.missingFile
            }
            try await session.editor.restore(draft)
            session.entry = entry
            session.generation += 1
            sessions[editorID] = session
            try await save(session, draft)
            return "Savepoint restored. Render before finishing."
        case "prepareEdit":
            guard let path = args["path"] else { throw ArtifactWorkspaceError.invalidPath }
            guard let instruction = args["instruction"], !instruction.isEmpty else {
                throw ArtifactWorkspaceError.invalidInstruction
            }
            var reference = args["reference"]
            let rawRefs = (args["contextReferences"] ?? "").split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            let related = try await session.editor.relatedFiles(rawRefs)
            let lower = try optionalInteger(args, "start")
            let upper = try optionalInteger(args, "end")
            let base = await session.editor.snapshot()
            if reference == nil, path == session.entry, base.files[path] == "", lower == nil, upper == nil {
                reference = try await session.editor.read(path: path).reference
            }
            let id = try await session.editor.begin(
                path: path, reference: reference,
                start: lower, end: upper)
            if let title = args["title"] { session.title = title }
            session.stream = id
            // The first chunk of a stream checkpoints at once so previews show it; later chunks wait 200 ms.
            session.lastCheckpoint = ContinuousClock.now.advanced(by: .milliseconds(-200))
            session.editBase = base
            session.generation += 1
            sessions[editorID] = session
            if let title = args["title"] { try await describe(session.id, title, nil) }
            return try await encode(
                session.editor.preparedEdit(for: id, instruction: instruction, relatedFiles: related))
        case "replaceText":
            guard let path = args["path"], let raw = args["reference"], let reference = Optional(raw),
                let old = args["oldText"], let new = args["newText"]
            else { throw ArtifactWorkspaceError.readRequired }
            let before = await session.editor.snapshot()
            let draft = try await session.editor.replace(path: path, reference: reference, old: old, new: new)
            session.generation += 1
            sessions[editorID] = session
            try await workspace.checkpoint(
                .init(
                    workspaceID: session.id, baseRevision: session.revision,
                    title: session.title, entry: session.entry, draft: draft, interrupted: true))
            return try encode(Self.changes(before: before.files, after: draft.files))
        case "deleteFile":
            guard let path = args["path"], path != session.entry,
                let raw = args["reference"], let reference = Optional(raw)
            else { throw ArtifactWorkspaceError.readRequired }
            let draft = try await session.editor.remove(path: path, reference: reference)
            session.generation += 1
            sessions[editorID] = session
            try await workspace.checkpoint(
                .init(
                    workspaceID: session.id, baseRevision: session.revision,
                    title: session.title, entry: session.entry, draft: draft, interrupted: true))
            return "File removed from draft."
        case "publishWorkspace":
            let draft = await session.editor.snapshot()
            let project = try await workspace.publish(
                id: session.id, expecting: session.revision, title: session.title, draft: draft, entry: session.entry)
            session.revision = project.revision
            sessions[editorID] = session
            await sourceSaved(project.id, project.title, project.entry, project.files)
            try await updateDescription(args["description"], id: project.id)
            return try encode([
                "workspaceID": project.id.rawValue,
                "summary": String((args["summary"] ?? ArtifactText.saved.localized(in: language())).prefix(512)),
            ])
        default: throw ArtifactWorkspaceError.invalidPath
        }
    }
    // MARK: Workspace catalog

    private func searchCatalog(_ args: [String: String], owner: String, native: Bool) async throws -> String {
        let view: WorkspaceCatalogView
        do { view = try WorkspaceCatalogView.parse(args, timeZone: timeZone()) } catch let error
            as WorkspaceCatalogError
        {
            throw ActionExecutionFailure(code: .invalidArguments, message: error.description)
        }
        return try await selectCatalog(view, owner: owner, native: native)
    }

    /// Changes only the page of the caller's current view, keeping its query, order, type and dates.
    private func pageCatalog(_ args: [String: String], owner: String, native: Bool) async throws -> String {
        do {
            guard let raw = args["number"], let number = Int(raw) else {
                throw WorkspaceCatalogError.invalidArgument("number")
            }
            let view = try (catalogViews[owner] ?? WorkspaceCatalogView()).page(number)
            return try await selectCatalog(view, owner: owner, native: native)
        } catch let error as WorkspaceCatalogError {
            throw ActionExecutionFailure(code: .invalidArguments, message: error.description)
        }
    }

    /// Reads the view's page and keeps the view only when the page exists.
    private func selectCatalog(_ view: WorkspaceCatalogView, owner: String, native: Bool) async throws -> String {
        let zone = timeZone()
        let page = try await workspace.catalogPage(view.query)
        let status: String
        if page.entries.isEmpty {
            status = view.query.page > 1 ? "pageOutOfRange" : (view.isDefault ? "empty" : "noMatches")
        } else {
            status = "ready"
        }
        if status != "pageOutOfRange", !native {
            guard catalogViews[owner] != nil || catalogViews.count < Self.catalogViewLimit else {
                throw ActionExecutionFailure(code: .resourceBusy, message: WorkspaceCatalogError.capacity.description)
            }
            catalogViews[owner] = view.isDefault && view.query.page == 1 ? nil : view
        }
        var receipt = WorkspaceCatalogReceipt(
            status: status, page: view.query.page, totalPages: page.totalPages, totalItems: page.totalItems,
            resultCount: page.entries.count)
        if native { receipt.items = page.entries.map { WorkspaceCatalogFormat.item($0, timeZone: zone) } }
        return try encode(receipt)
    }

    /// The caller's selected directory page, sampled live. A vanished page reports `pageOutOfRange`.
    func catalogFacts(owner: String) async -> WorkspaceCatalogFacts {
        let view = catalogViews[owner] ?? WorkspaceCatalogView()
        let zone = timeZone()
        let filter = WorkspaceCatalogFormat.filter(view)
        func unavailable(_ error: String) -> WorkspaceCatalogFacts {
            .init(status: "unavailable", error: error, totalWorkspaces: nil, page: nil, filter: filter, items: [])
        }
        do {
            let page = try await workspace.catalogPage(view.query)
            if page.entries.isEmpty, view.query.page > 1 { return unavailable("pageOutOfRange") }
            // A workspace is busy while another session holds its write lease; the caller's own selection is not.
            let own = sessions[owner].flatMap { $0.readOnly ? nil : $0.id }
            return .init(
                status: "ready", error: nil, totalWorkspaces: page.totalWorkspaces,
                page: .init(
                    current: view.query.page, size: WorkspaceCatalogQuery.pageSize, totalPages: page.totalPages,
                    totalItems: page.totalItems),
                filter: filter,
                items: page.entries.map {
                    WorkspaceCatalogFormat.item(
                        $0, timeZone: zone, busy: lockedProjects.contains($0.id) && $0.id != own)
                })
        } catch {
            return unavailable("readFailed")
        }
    }

    func contextFacts() async -> WorkspaceContextFacts {
        let zone = timeZone()
        let now = WorkspaceCatalogFormat.timestamp(Date(), timeZone: zone)
        do {
            let opened = try await workspace.latestOpened()
            let edited = try await workspace.latestEdited()
            return .init(
                currentTime: now, timeZone: zone.identifier,
                lastOpened: opened.map { .init(workspaceID: $0.id.rawValue, title: $0.title) },
                lastEdited: edited.map { .init(workspaceID: $0.id.rawValue, title: $0.title) }, error: nil)
        } catch {
            return .init(
                currentTime: now, timeZone: zone.identifier, lastOpened: nil, lastEdited: nil, error: "readFailed")
        }
    }

    /// The caller's selected workspace. Content identity matches `ContentFingerprint.workspace` of its text files.
    func selectedFacts(editorID: String) async -> SelectedWorkspaceFacts? {
        guard let session = sessions[editorID] else { return nil }
        let files = await session.editor.snapshot().files
        let checkpoint = try? await workspace.catalogEntry(session.id)
        return .init(
            workspaceID: session.id.rawValue, title: session.title, entry: session.entry,
            entryExists: files[session.entry] != nil, entryEmpty: files[session.entry]?.isEmpty == true,
            fingerprint: ContentFingerprint.workspace(files), hasDraft: checkpoint?.hasDraft ?? false,
            streaming: session.stream != nil)
    }

    /// Every workspace open for the caller, ordered by workspace number, and the selected one.
    func openFacts(editorID: String) async -> OpenWorkspacesFacts {
        var open = parked[editorID].map { Array($0.values) } ?? []
        if let selected = sessions[editorID] { open.append(selected) }
        open.sort { $0.id.rawValue.compare($1.id.rawValue, options: .numeric) == .orderedAscending }
        var items: [OpenWorkspaceItem] = []
        for session in open {
            let entry = try? await workspace.catalogEntry(session.id)
            items.append(
                .init(
                    workspaceID: session.id.rawValue, title: session.title, entry: session.entry,
                    selected: session.id == sessions[editorID]?.id, hasDraft: entry?.hasDraft ?? false,
                    sourceWindowID: await sourceWindow(editorID, session.id)))
        }
        return .init(
            selectedWorkspaceID: sessions[editorID]?.id.rawValue, count: items.count, limit: Self.openLimit,
            items: items)
    }

    // MARK: Selection

    private var sessionCount: Int { sessions.count + parked.values.reduce(0) { $0 + $1.count } }
    private func openCount(_ editorID: String) -> Int {
        (sessions[editorID] == nil ? 0 : 1) + (parked[editorID]?.count ?? 0)
    }
    private func isOpen(_ id: WorkspaceID) -> Bool {
        sessions.values.contains { $0.id == id && !$0.viewing } || parked.values.contains { $0[id] != nil }
    }

    /// Clears the caller's selection, keeping its session open without the write lease.
    private func park(_ editorID: String) throws {
        guard var session = sessions[editorID] else { return }
        guard session.stream == nil else { throw ArtifactWorkspaceError.busy }
        if !session.readOnly {
            lockedProjects.remove(session.id)
            session.readOnly = true
        }
        sessions[editorID] = nil
        parked[editorID, default: [:]][session.id] = session
    }

    /// Selects an open workspace, refreshing a parked draft from storage and raising its source window.
    private func select(_ id: WorkspaceID, editorID: String, subtitle: String?, presenting: Bool) async throws
        -> String
    {
        if sessions[editorID]?.id != id {
            guard let next = parked[editorID]?[id] else { throw ArtifactWorkspaceError.missingProject }
            try park(editorID)
            parked[editorID]?[id] = nil
            if parked[editorID]?.isEmpty == true { parked[editorID] = nil }
            sessions[editorID] = next
        }
        guard var session = sessions[editorID] else { throw ArtifactWorkspaceError.missingProject }
        if session.readOnly {
            let latest = try await sourceSnapshot(id)
            if await session.editor.snapshot().files != latest.draft.files {
                try await session.editor.restore(latest.draft)
                session.generation += 1
            }
            session.title = latest.title
            session.entry = latest.entry
            session.revision = latest.revision
            sessions[editorID] = session
        }
        let files = await session.editor.snapshot().files
        try await prepare(id, false)
        let presentation =
            presenting ? try await present(id, session.title, session.entry, files) : "{}"
        try await describe(id, session.title, subtitle)
        try await workspace.markOpened(id)
        return try workspaceEvidence(
            id, title: session.title, entry: session.entry, entryContent: files[session.entry],
            presentation: presentation)
    }

    /// Read activation and open sessions together without loading catalog entries or file contents.
    func selection(editorID: String) -> (selected: String?, open: Set<String>) {
        (sessions[editorID]?.id.rawValue, openWorkspaceIDs(editorID: editorID))
    }

    public func openWorkspaceIDs(editorID: String) -> Set<String> {
        Set((parked[editorID]?.keys.map(\.rawValue) ?? []) + (sessions[editorID].map { [$0.id.rawValue] } ?? []))
    }

    private func updateDescription(_ description: String?, id: WorkspaceID) async throws {
        guard let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try await workspace.updateDescription(id, description: description)
    }

    // MARK: Shared draft access for a second editing App

    public func draft(editorID: String) async throws -> WorkspaceDraftSnapshot? {
        try await run(editorID: editorID, lane: .observation) {
            try await self.draftAdmitted(editorID: editorID)
        }
    }
    private func draftAdmitted(editorID: String) async throws -> WorkspaceDraftSnapshot? {
        guard var session = sessions[editorID] else { return nil }
        if session.readOnly {
            let latest = try await sourceSnapshot(session.id)
            if await session.editor.snapshot().files != latest.draft.files {
                try await session.editor.restore(latest.draft)
                session.generation += 1
            }
            session.title = latest.title
            session.entry = latest.entry
            session.revision = latest.revision
            sessions[editorID] = session
        }
        let files = await session.editor.snapshot().files
        let binary = try await workspace.indexedFiles(session.id).filter { files[$0.path] == nil }
        return WorkspaceDraftSnapshot(
            workspaceID: session.id.rawValue, title: session.title, entry: session.entry, files: files,
            binaryFiles: Dictionary(uniqueKeysWithValues: binary.map { ($0.path, $0.bytes) }),
            directories: try await workspace.directories(session.id), generation: session.generation,
            readOnly: session.readOnly)
    }
    public func commitDraft(editorID: String, expecting generation: Int, files: [String: String], entry: String)
        async throws -> Int
    {
        try await run(editorID: editorID) {
            try await self.commitAdmitted(editorID: editorID, expecting: generation, files: files, entry: entry)
        }
    }
    private func commitAdmitted(editorID: String, expecting generation: Int, files: [String: String], entry: String)
        async throws -> Int
    {
        var session = try await writableSession(editorID)
        guard session.stream == nil else { throw ArtifactWorkspaceError.busy }
        guard session.generation == generation else { throw WorkspaceDraftConflict(current: session.generation) }
        guard ArtifactFilePath.isFile(entry), files[entry] != nil else { throw ArtifactWorkspaceError.invalidPath }
        let candidate = try ArtifactDraft(files: files)
        session.entry = entry
        try await save(session, candidate)
        try await session.editor.restore(candidate)
        session.generation += 1
        sessions[editorID] = session
        return session.generation
    }
    public func saveDraft(editorID: String) async throws {
        try await run(editorID: editorID) { try await self.saveDraftAdmitted(editorID: editorID) }
    }
    private func saveDraftAdmitted(editorID: String) async throws {
        let session = try await writableSession(editorID)
        guard session.stream == nil else { throw ArtifactWorkspaceError.busy }
        let draft = await session.editor.snapshot()
        let saved = try await workspace.saveSource(
            id: session.id, expecting: session.revision, title: session.title, draft: draft, entry: session.entry)
        sessions[editorID]?.revision = saved.revision
        await sourceSaved(saved.id, saved.title, saved.entry, saved.files)
    }
    public func changeDirectories(editorID: String, create: [String], remove: [String]) async throws {
        try await run(editorID: editorID) {
            try await self.changeDirectoriesAdmitted(editorID: editorID, create: create, remove: remove)
        }
    }
    private func changeDirectoriesAdmitted(editorID: String, create: [String], remove: [String]) async throws {
        var session = try await writableSession(editorID)
        guard session.stream == nil else { throw ArtifactWorkspaceError.busy }
        for path in create + remove {
            let valid =
                !path.isEmpty
                && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
                    !part.isEmpty && !part.hasPrefix(".")
                        && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
                }
            guard valid else { throw ArtifactWorkspaceError.invalidPath }
        }
        try await workspace.changeDirectories(session.id, create: create, remove: remove)
        session.generation += 1
        sessions[editorID] = session
    }
    /// The caller's session, acquiring the project write lease for a read session.
    private func writableSession(_ editorID: String) async throws -> Session {
        guard var session = sessions[editorID] else { throw ArtifactWorkspaceError.missingProject }
        guard session.readOnly else { return session }
        guard lockedProjects.insert(session.id).inserted else { throw ArtifactWorkspaceError.busy }
        do {
            let latest = try await sourceSnapshot(session.id)
            try await session.editor.restore(latest.draft)
            session.title = latest.title
            session.entry = latest.entry
            session.revision = latest.revision
            session.readOnly = false
            session.viewing = false
            sessions[editorID] = session
            return session
        } catch {
            lockedProjects.remove(session.id)
            throw error
        }
    }

    public func append(streamID: String, editorID: String, text: String) async throws {
        try await run(editorID: editorID) {
            try await self.appendAdmitted(streamID: streamID, editorID: editorID, text: text)
        }
    }
    private func appendAdmitted(streamID: String, editorID: String, text: String) async throws {
        guard var session = sessions[editorID], let id = UUID(uuidString: streamID), session.stream == id else {
            throw ArtifactWorkspaceError.conflict
        }
        try Task.checkCancellation()
        try await session.editor.append(text, to: id)
        if session.lastCheckpoint.duration(to: .now) >= .milliseconds(200) {
            session.lastCheckpoint = .now
            sessions[editorID] = session
            let preview = try await session.editor.preview(id)
            try await workspace.checkpoint(
                .init(
                    workspaceID: session.id, baseRevision: session.revision,
                    title: session.title, entry: session.entry, draft: preview, interrupted: true))

        }
    }
    public func complete(streamID: String, editorID: String) async throws -> String {
        try await run(editorID: editorID) {
            try await self.completeAdmitted(streamID: streamID, editorID: editorID)
        }
    }
    private func completeAdmitted(streamID: String, editorID: String) async throws -> String {
        guard var session = sessions[editorID], let id = UUID(uuidString: streamID), session.stream == id else {
            throw ArtifactWorkspaceError.conflict
        }
        let draft = try await session.editor.finish(id)
        session.stream = nil
        sessions[editorID] = session
        try await workspace.checkpoint(
            .init(
                workspaceID: session.id, baseRevision: session.revision,
                title: session.title, entry: session.entry, draft: draft, interrupted: true))

        let changes = Self.changes(before: session.editBase?.files ?? [:], after: draft.files)
        session.editBase = nil
        guard sessions[editorID] != nil else { throw ArtifactWorkspaceError.conflict }
        sessions[editorID] = session
        return try encode(changes)
    }
    public func abort(streamID: String, editorID: String) async throws {
        try await run(editorID: editorID, cleanup: true) {
            try await self.abortAdmitted(streamID: streamID, editorID: editorID)
        }
    }
    private func abortAdmitted(streamID: String, editorID: String) async throws {
        guard var session = sessions[editorID], let id = UUID(uuidString: streamID), session.stream == id else {
            return
        }
        var errors: [any Error] = []
        do {
            let preview = try await session.editor.preview(id)
            try await workspace.checkpoint(
                .init(
                    workspaceID: session.id, baseRevision: session.revision,
                    title: session.title, entry: session.entry, draft: preview, interrupted: true))
        } catch { errors.append(error) }
        do { try await session.editor.cancel(id) } catch { errors.append(error) }
        session.stream = nil
        sessions[editorID] = session
        if !errors.isEmpty { throw NativeCleanupFailure(errors: errors) }
    }
    public func revoke(editorID: String) {
        let selected = work.values.filter { $0.editorID == editorID }
        guard sessions[editorID] != nil || !selected.isEmpty || releases[editorID] != nil else { return }
        revoked.insert(editorID)
        for operation in selected where !operation.cleanup { operation.cancel() }
    }
    public func release(editorID: String) async throws {
        if let shutdownTask { return try await shutdownTask.value }
        if let release = releases[editorID] { return try await release.value }
        if let cleanupFailure { throw cleanupFailure }
        revoke(editorID: editorID)
        let selected = work.values.filter { $0.editorID == editorID }
        guard sessions[editorID] != nil || parked[editorID] != nil || !selected.isEmpty else {
            revoked.remove(editorID)
            return
        }
        let release = Task {
            for operation in selected { await operation.join() }
            try await self.releaseAdmitted(editorID: editorID)
            await self.releaseParked(editorID: editorID)
        }
        releases[editorID] = release
        defer {
            releases[editorID] = nil
            revoked.remove(editorID)
        }
        do { try await release.value } catch {
            cleanupFailure = error
            closed = true
            throw error
        }
    }
    public func settle(editorID: String) async throws {
        if let shutdownTask { return try await shutdownTask.value }
        if let release = releases[editorID] { return try await release.value }
        revoke(editorID: editorID)
        defer { revoked.remove(editorID) }
        for operation in work.values where operation.editorID == editorID { await operation.join() }
        guard let stream = sessions[editorID]?.stream else { return }
        try await run(editorID: editorID, cleanup: true) {
            try await self.abortAdmitted(streamID: stream.uuidString, editorID: editorID)
        }
    }
    private func releaseAdmitted(editorID: String) async throws {
        guard let session = sessions[editorID] else { return }
        var failure: (any Error)?
        if let stream = session.stream {
            do { try await abortAdmitted(streamID: stream.uuidString, editorID: editorID) } catch {
                failure = error
            }
        }
        await session.editor.close()
        sessions.removeValue(forKey: editorID)
        if !session.readOnly { lockedProjects.remove(session.id) }
        if let failure { throw failure }
    }
    private func releaseParked(editorID: String) async {
        for session in (parked.removeValue(forKey: editorID) ?? [:]).values { await session.editor.close() }
    }
    /// The Actions root closes admission before joining effects, including host streaming continuations.
    public func shutdown() async throws {
        if let shutdownTask { return try await shutdownTask.value }
        closed = true
        let selected = Array(work.values)
        for operation in selected where !operation.cleanup { operation.cancel() }
        let retiring = releases
        let shutdown = Task {
            for operation in selected { await operation.join() }
            var errors: [any Error] = []
            for release in retiring.values {
                do { try await release.value } catch { errors.append(error) }
            }
            for id in Array(self.sessions.keys) where retiring[id] == nil {
                do { try await self.releaseAdmitted(editorID: id) } catch { errors.append(error) }
            }
            for id in Array(self.parked.keys) { await self.releaseParked(editorID: id) }
            if let failure = self.cleanupFailure, errors.isEmpty { errors.append(failure) }
            if !errors.isEmpty { throw NativeCleanupFailure(errors: errors) }
        }
        shutdownTask = shutdown
        try await shutdown.value
    }
    /// Zero waiting slots: source intake uses caller backpressure; previews have a separate lane.
    private func run<Value: Sendable>(
        editorID: String?, lane: Lane = .mutation, cleanup: Bool = false,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        guard !closed else { throw ArtifactWorkspaceError.closed }
        if let editorID {
            guard releases[editorID] == nil, cleanup || !revoked.contains(editorID) else {
                throw ArtifactWorkspaceError.conflict
            }
            guard !work.values.contains(where: { $0.editorID == editorID && $0.lane == lane }) else {
                throw ArtifactWorkspaceError.busy
            }
        }
        guard work.count < 8 else { throw ArtifactWorkspaceError.busy }
        let id = UUID()
        let task = Task {
            defer { self.work[id] = nil }
            try Task.checkCancellation()
            let result = try await operation()
            try Task.checkCancellation()
            return result
        }
        work[id] = Work(
            editorID: editorID, lane: lane, cleanup: cleanup,
            cancel: { task.cancel() }, join: { _ = await task.result })
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
    /// Case-insensitive glob where `*` and `?` match within the file name, or the full path when the glob holds `/`.
    static func globMatches(_ glob: String, path: String) -> Bool {
        let subject = Array((glob.contains("/") ? path : String(path.split(separator: "/").last ?? "")).lowercased())
        let pattern = Array(glob.lowercased())
        func closed(_ states: Set<Int>) -> Set<Int> {
            var result = states
            for index in states.sorted() where index < pattern.count && pattern[index] == "*" {
                var next = index
                while next < pattern.count, pattern[next] == "*" {
                    next += 1
                    result.insert(next)
                }
            }
            return result
        }
        var states = closed([0])
        for character in subject {
            var next: Set<Int> = []
            for index in states where index < pattern.count {
                switch pattern[index] {
                case "*": next.insert(index)
                case "?": next.insert(index + 1)
                default: if pattern[index] == character { next.insert(index + 1) }
                }
            }
            states = closed(next)
        }
        return states.contains(pattern.count)
    }

    private struct SearchResult: Encodable {
        let matches: [[String: String]]
        let total: Int
        let nextOffset: Int?
    }
    private func integer(_ args: [String: String], _ key: String, _ fallback: Int) throws -> Int {
        try optionalInteger(args, key) ?? fallback
    }
    private func optionalInteger(_ args: [String: String], _ key: String) throws -> Int? {
        guard let raw = args[key] else { return nil }
        guard let value = Int(raw) else { throw ArtifactWorkspaceError.invalidPath }
        return value
    }
    private func save(_ session: Session, _ draft: ArtifactDraft) async throws {
        try await workspace.checkpoint(
            .init(
                workspaceID: session.id, baseRevision: session.revision,
                title: session.title, entry: session.entry, draft: draft, interrupted: true))
    }
    /// Bounded change evidence; source is not echoed into the control history.
    private static func changes(before: [String: String], after: [String: String]) -> [[String: String]] {
        Set(before.keys).union(after.keys).sorted().compactMap { path in
            guard before[path] != after[path] else { return nil }
            let old = (before[path] ?? "").components(separatedBy: "\n")
            let new = (after[path] ?? "").components(separatedBy: "\n")
            let common = zip(old, new).prefix { $0 == $1 }.count
            return [
                "path": path, "firstChangedLine": String(common + 1),
                "beforeBytes": String(before[path]?.utf8.count ?? 0),
                "afterBytes": String(after[path]?.utf8.count ?? 0),
                "status": "draft edited; render before finish",
            ]
        }
    }
    private func saveUserChanges(_ changes: [EditorSaveRequest.Change], id: WorkspaceID) async throws -> String {
        guard !changes.isEmpty, changes.count <= 256, Set(changes.map(\.path)).count == changes.count else {
            throw ArtifactWorkspaceError.invalidInstruction
        }
        guard lockedProjects.insert(id).inserted else { throw ArtifactWorkspaceError.busy }
        defer { lockedProjects.remove(id) }
        let checkpoint = try await workspace.checkpoint(for: id)
        let original = try await workspace.published(id)
        guard let title = checkpoint?.title ?? original?.title, let entry = checkpoint?.entry ?? original?.entry else {
            throw ArtifactWorkspaceError.missingProject
        }
        var files = checkpoint?.draft.files ?? original?.files ?? [:]
        for change in changes {
            guard files[change.path]?.utf8.elementsEqual(change.original?.utf8 ?? "".utf8) ?? (change.original == nil),
                (files[change.path] == nil) == (change.original == nil)
            else { throw ArtifactWorkspaceError.conflict }
            files[change.path] = change.text
        }
        let saved = try await workspace.saveSource(
            id: id, expecting: original?.revision, title: title,
            draft: ArtifactDraft(files: files), entry: entry)
        await sourceSaved(id, title, entry, saved.files)
        return ""
    }

    private func sourceSnapshot(_ id: WorkspaceID) async throws -> (
        title: String, entry: String, draft: ArtifactDraft, revision: UUID?
    ) {
        if let writer = sessions.values.first(where: { $0.id == id && !$0.readOnly }) {
            return (writer.title, writer.entry, await writer.editor.snapshot(), writer.revision)
        }
        if let draft = try await workspace.checkpoint(for: id) {
            return (draft.title, draft.entry, draft.draft, draft.baseRevision)
        }
        let project = try await workspace.project(id)
        return (project.title, project.entry, try ArtifactDraft(files: project.files), project.revision)
    }
    private func openWorkspace(_ id: WorkspaceID) async throws -> String {
        if let session = sessions.values.first(where: { $0.id == id && !$0.readOnly }) {
            let draft = await session.editor.snapshot()
            try await prepare(id, false)
            let result = try await present(id, session.title, session.entry, draft.files)
            return try workspaceEvidence(
                id, title: session.title, entry: session.entry,
                entryContent: draft.files[session.entry], presentation: result)
        }
        guard lockedProjects.insert(id).inserted else { throw ArtifactWorkspaceError.busy }
        defer { lockedProjects.remove(id) }
        try await prepare(id, false)
        if let draft = try await workspace.checkpoint(for: id) {
            let presentation = try await present(id, draft.title, draft.entry, draft.draft.files)
            return try workspaceEvidence(
                id, title: draft.title, entry: draft.entry, entryContent: draft.draft.files[draft.entry],
                presentation: presentation)
        }
        let project = try await workspace.project(id)
        let presentation = try await present(id, project.title, project.entry, project.files)
        return try workspaceEvidence(
            id, title: project.title, entry: project.entry, entryContent: project.files[project.entry],
            presentation: presentation)
    }

    private func workspaceEvidence(
        _ id: WorkspaceID, title: String, entry: String, entryContent: String?, presentation: String
    ) throws
        -> String
    {
        let details = try? JSONDecoder().decode([String: String].self, from: Data(presentation.utf8))
        return try encode([
            "workspaceID": id.rawValue, "title": title, "entry": entry, "entryExists": String(entryContent != nil),
            "entryEmpty": String(entryContent?.isEmpty == true),
            "windowID": details?["windowID"] ?? "",
            "presentationStatus": details?["status"] ?? "unverified",
        ])
    }
    private func encode<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}
