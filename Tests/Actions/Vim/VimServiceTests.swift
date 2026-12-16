import Foundation
import FunctionContracts
import StorageFiles
import StorageSQLite
import Testing
import UI

@testable import Actions

/// A Vim service over a real workspace store with a host-granted workspace identity.
private struct VimServiceFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vim-service-" + UUID().uuidString)
    let records: SQLiteRepositories
    let workspace: ArtifactWorkspace
    let artifacts: ArtifactService
    let vim: VimService

    init() throws {
        records = try SQLiteRepositories.temporary()
        workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
        artifacts = ArtifactService(workspace: workspace, present: { _, _, _, _ in #"{"status":"observed"}"# })
        vim = VimService(workspace: artifacts)
    }

    func invocation(_ path: String, _ parameters: [String: String] = [:], editor: String = "delegate")
        -> FunctionInvocation
    {
        let parts = path.split(separator: ".").map(String.init)
        return .init(
            call: .init(
                actionPath: .init(domain: parts[0], module: parts.count == 3 ? parts[1] : "", function: parts.last!),
                parameters: parameters),
            context: .init(
                source: "workspace-client", sessionID: "session", inputID: UUID().uuidString, workspaceEditorID: editor,
                workspaceAccess: .browse),
            executionID: UUID().uuidString, results: ActionReportStore())
    }

    @discardableResult
    func call(_ path: String, _ parameters: [String: String] = [:], editor: String = "delegate") async throws
        -> [String: Any]
    {
        let text = try await vim.handle(invocation(path, parameters, editor: editor))
        if text.isEmpty { return [:] }
        return (try JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    func start(entry: String = "index.html", editor: String = "delegate") async throws {
        try await call(
            "Vim.createWorkspace", ["title": "Fixture", "entry": entry], editor: editor)
    }

    func reference(editor: String = "delegate") async throws -> String {
        try #require(try await call("Vim.inspect", editor: editor)["reference"] as? String)
    }

    func context(editor: String = "delegate") async throws -> [String: Any] {
        try await call("Vim.inspect", editor: editor)
    }

    func close() async throws {
        try await records.shutdown()
        try? FileManager.default.removeItem(at: root)
    }
}

@Test func vimEditsCommitToTheSharedDraftAndSaveForEditor() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    var reference = try await fixture.reference()
    let receipt = try await fixture.call(
        "Vim.insert", ["reference": reference, "entry": "i", "text": "<h1>Title</h1>\n<p>Body</p>"])
    #expect((receipt["changedRanges"] as? [[String: String]])?.first?["path"] == "index.html")
    reference = try #require(receipt["reference"] as? String)
    try await fixture.call("Vim.ex", ["reference": reference, "command": "%s/Body/Text/"])
    let draft = try #require(try await fixture.artifacts.draft(editorID: "delegate"))
    #expect(draft.files["index.html"] == "<h1>Title</h1>\n<p>Text</p>\n")
    #expect(try await fixture.context()["buffer"].flatMap { ($0 as? [String: Any])?["dirty"] as? Bool } == true)
    try await fixture.call("Vim.saveWorkspace")
    #expect(try await fixture.context()["buffer"].flatMap { ($0 as? [String: Any])?["dirty"] as? Bool } == false)
    let saved = try #require(try await fixture.workspace.list().first)
    #expect(saved.files["index.html"] == "<h1>Title</h1>\n<p>Text</p>\n")
    try await fixture.close()
}

@Test @MainActor func vimPublicationUpdatesSavedSourceAndVisibleDirtyMarkers() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    let key = try #require(await fixture.vim.surfaceKeys.first)
    let model = VimSurfaceModel(key: key, service: fixture.vim)
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "<svg/>"])
    await model.wake()
    #expect(model.snapshot?.status.contains("[+]") == true)
    try await confirmation("Publication refreshes the open Vim window") { changed in
        let observer = await fixture.vim.observe { surface, change in
            if surface == key, case .changed = change { changed() }
        }
        try await fixture.call("Vim.publishWorkspace", ["summary": "Drawing"])
        await fixture.vim.stopObserving(observer)
    }
    let saved = try #require(try await fixture.workspace.list().first)
    #expect(saved.files["index.html"] == "<svg/>\n")
    await model.wake()
    let clean = try #require(model.snapshot)
    #expect(!clean.status.contains("[+]"))
    #expect(clean.panes.values.first?.dirty == false)
    #expect((try await fixture.context()["buffer"] as? [String: Any])?["dirty"] as? Bool == false)

    // A competing write invalidates the revision. Failed publication must keep the new edit dirty.
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "gg0x"])
    _ = try await fixture.workspace.publish(
        id: saved.id, expecting: saved.revision, title: "Other", draft: ArtifactDraft(files: saved.files))
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await fixture.call("Vim.publishWorkspace", ["summary": "Conflict"])
    }
    await model.wake()
    #expect(model.snapshot?.panes.values.first?.dirty == true)
    #expect(model.snapshot?.status.contains("[+]") == true)
    try await fixture.close()
}

@Test func vimRejectsStaleReferencesAndReconcilesEditorChanges() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    let first = try await fixture.reference()
    let receipt = try await fixture.call("Vim.keys", ["reference": first, "keys": "ihello<Esc>"])
    await #expect(throws: VimError.staleReference) {
        try await fixture.call("Vim.keys", ["reference": first, "keys": "x"])
    }
    // Another client changes the same draft; Vim reloads the buffer and the old reference expires.
    let generation = try #require(try await fixture.artifacts.draft(editorID: "delegate")?.generation)
    _ = try await fixture.artifacts.commitDraft(
        editorID: "delegate", expecting: generation, files: ["index.html": "changed elsewhere\n"], entry: "index.html")
    await #expect(throws: VimError.staleReference) {
        try await fixture.call("Vim.keys", ["reference": try #require(receipt["reference"] as? String), "keys": "x"])
    }
    let context = try await fixture.context()
    #expect((context["viewport"] as? [String: Any])?["text"] as? String == "1\tchanged elsewhere")
    try await fixture.close()
}

@Test func vimInsertionTransactionsStreamCommitAndCancel() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "<p>old</p>"])
    let begun = try await fixture.call(
        "Vim.beginInsert", ["reference": try await fixture.reference(), "entry": "0f>lcit"])
    let id = try #require(begun["editingID"] as? String)
    #expect(begun["selected"] as? String == "old" && begun["before"] as? String == "<p>")
    await #expect(throws: VimError.editingBusy) {
        try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "x"])
    }
    try await fixture.call("Vim.insertText", ["editingID": id, "chunkSequence": "1", "text": "<Esc>:w"])
    try await fixture.call("Vim.insertText", ["editingID": id, "chunkSequence": "1", "text": "<Esc>:w"])
    await #expect(throws: VimError.invalidChunkSequence) {
        try await fixture.call("Vim.insertText", ["editingID": id, "chunkSequence": "3", "text": "x"])
    }
    let provisional = try await fixture.context()
    #expect((provisional["viewport"] as? [String: Any])?["text"] as? String == "1\t<p><Esc>:w</p>")
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == "<p>old</p>\n")
    let finished = try await fixture.call("Vim.finishInsert", ["editingID": id])
    #expect(
        try await fixture.call("Vim.finishInsert", ["editingID": id])["sequence"] as? Int == finished["sequence"]
            as? Int)
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == "<p><Esc>:w</p>\n")
    // Dot repeats the literal insertion; undo removes it as one unit.
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "u"])
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == "<p>old</p>\n")
    let second = try await fixture.call("Vim.beginInsert", ["reference": try await fixture.reference(), "entry": "A"])
    let secondID = try #require(second["editingID"] as? String)
    try await fixture.call("Vim.insertText", ["editingID": secondID, "chunkSequence": "1", "text": "tail"])
    try await fixture.call("Vim.cancelInsert", ["editingID": secondID])
    await #expect(throws: VimError.closedEditing) {
        try await fixture.call("Vim.insertText", ["editingID": secondID, "chunkSequence": "2", "text": "x"])
    }
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == "<p>old</p>\n")
    try await fixture.close()
}

@Test func vimFilesManageDirectoriesLikeAFileSystem() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    var tree = try await fixture.context()["treeRevision"] as? Int ?? 0
    try await fixture.call("Vim.Files.createDirectory", ["path": "assets/img", "treeRevision": String(tree)])
    tree += 1
    try await fixture.call("Vim.Files.createFile", ["path": "src/app.js", "treeRevision": String(tree)])
    tree += 1
    let listing = try await fixture.call("Vim.Files.listFiles")
    let entries = try #require(listing["entries"] as? [[String: String]])
    #expect(entries.map { $0["path"]! } == ["assets", "src", "index.html"])
    await #expect(throws: VimError.staleTree) {
        try await fixture.call("Vim.Files.deleteTree", ["path": "assets", "treeRevision": "1"])
    }
    try await fixture.call(
        "Vim.Files.moveDirectory", ["path": "src", "destination": "lib/js", "treeRevision": String(tree)])
    tree += 1
    let directories = try #require(try await fixture.artifacts.draft(editorID: "delegate")?.directories)
    #expect(directories.contains("assets/img") && directories.contains("lib/js") && !directories.contains("src"))
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["lib/js/app.js"] == "")
    try await fixture.call("Vim.Files.deleteTree", ["path": "assets", "treeRevision": String(tree)])
    tree += 1
    let protected = try await fixture.call(
        "Vim.Files.deleteFile", ["path": "index.html", "treeRevision": String(tree)])
    #expect(protected["outcome"] as? String == "error" && protected["errorCode"] as? String == "protectedEntry")
    let shown = try await fixture.call("Vim.Files.showTree", ["depth": "3"])
    let rows = try #require(shown["rows"] as? [[String: Any]]).compactMap { $0["path"] as? String }
    #expect(rows == ["lib", "lib/js", "lib/js/app.js", "index.html"])
    try await fixture.close()
}

@Test func vimFindTextOpensMatchesAndRejectsStaleOnes() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "a\nneedle\n"])
    try await fixture.call("Vim.openBuffer", ["path": "other.txt", "reference": try await fixture.reference()])
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "x needle"])
    let found = try await fixture.call("Vim.Files.findText", ["query": "needle"])
    let matches = try #require(found["matches"] as? [[String: String]])
    #expect(matches.map { $0["path"]! } == ["index.html", "other.txt"] && found["total"] as? Int == 2)
    try await fixture.call("Vim.Files.openMatch", ["matchID": matches[0]["matchID"]!])
    let context = try await fixture.context()
    #expect((context["buffer"] as? [String: Any])?["path"] as? String == "index.html")
    #expect((context["cursor"] as? [String: Any])?["line"] as? Int == 2)
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "x"])
    await #expect(throws: VimError.staleMatch) {
        try await fixture.call("Vim.Files.openMatch", ["matchID": matches[0]["matchID"]!])
    }
    try await fixture.close()
}

@Test func vimFindsFilesByNameAndShowsABoundedTreeOverview() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    var tree = try #require(try await fixture.context()["treeRevision"] as? Int)
    try await fixture.call("Vim.Files.createDirectory", ["path": "lib", "treeRevision": String(tree)])
    for path in ["lib/game.js", "lib/Game.css", "lib/util.js", "notes.md"] {
        tree = try #require(try await fixture.context()["treeRevision"] as? Int)
        try await fixture.call("Vim.Files.createFile", ["path": path, "treeRevision": String(tree)])
    }
    func paths(_ query: String, in directory: String? = nil) async throws -> [String] {
        var parameters = ["query": query, "type": "filename"]
        if let directory { parameters["path"] = directory }
        let found = try await fixture.call("Vim.Files.findText", parameters)
        return (found["files"] as? [[String: String]] ?? []).compactMap { $0["path"] }
    }
    #expect(try await paths("game*") == ["lib/Game.css", "lib/game.js"])
    #expect(try await paths("*.js", in: "lib") == ["lib/game.js", "lib/util.js"])
    #expect(try await paths("lib/u?il.js") == ["lib/util.js"])
    #expect(try await paths("missing*").isEmpty)
    let overview = try #require(try await fixture.context()["tree"] as? [String: Any])
    #expect(
        overview["rows"] as? [String] == ["lib/", "index.html", "notes.md"] && overview["truncated"] as? Bool == false)
    tree = try #require(try await fixture.context()["treeRevision"] as? Int)
    try await fixture.call(
        "Vim.Files.setDirectoryExpanded", ["path": "lib", "expanded": "true", "treeRevision": String(tree)])
    let expanded = try #require(try await fixture.context()["tree"] as? [String: Any])
    #expect((expanded["rows"] as? [String])?.prefix(3) == ["lib/", "  Game.css", "  game.js"])
    try await fixture.close()
}

@Test func vimSessionsAreScopedPerCallerAndStateNeedsPublicationContext() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    try await fixture.call("Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "mine"])
    await #expect(throws: VimError.missingWorkspace) { try await fixture.call("Vim.inspect", editor: "other") }
    let app = VimActionApp(service: fixture.vim)
    await #expect(throws: VimError.self) { _ = try await app.context() }
    let snapshot = try await VimStatePublication.reading(editorID: "delegate") { try await app.context() }
    #expect(String(decoding: snapshot.facts, as: UTF8.self).contains("mine"))
    try await fixture.close()
}

@Test func vimInteractiveUndoKeepsEachChangeSeparate() throws {
    var machine = VimFixture.machine("foo bar\n")
    try machine.run(try VimKeyNotation.parse("x."))
    try machine.run(try VimKeyNotation.parse("u"))
    #expect(machine.buffer.text == "oo bar\n")
}

@Test @MainActor func vimSurfaceFollowsCommittedSequencesAndRejectsStaleNativeInput() async throws {
    let fixture = try VimServiceFixture()
    let created = try await fixture.call("Vim.createWorkspace", ["title": "Fixture", "entry": "index.html"])
    let workspaceID = try #require(created["workspaceID"] as? String)
    let model = VimSurfaceModel(key: .init(editorID: "delegate", workspaceID: workspaceID), service: fixture.vim)
    // Selecting a workspace activates its session before any editing call.
    await model.wake()
    let initial = try #require(model.snapshot)
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "one\ntwo"])
    try await fixture.call("Vim.ex", ["reference": try await fixture.reference(), "command": "vsplit"])
    await model.wake()
    let snapshot = try #require(model.snapshot)
    #expect(snapshot.sequence > initial.sequence && model.appliedSequence == snapshot.sequence)
    #expect(snapshot.panes.count == 2 && snapshot.panes.values.allSatisfy { $0.lines == ["one", "two"] })
    #expect(snapshot.tree.map(\.path) == ["index.html"] && snapshot.status.contains("index.html [+]"))
    // A model change after the displayed sequence makes native input stale instead of acting on old text.
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "gg"])
    await model.submit("dd")
    #expect(model.diagnostic?.contains("staleReference") == true)
    await model.submit("dd")
    #expect(model.diagnostic == nil)
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == "two\n")
    try await fixture.call("Vim.closeWorkspace")
    await model.wake()
    #expect(model.phase == .detached)
    try await fixture.close()
}

@Test @MainActor func vimKeepsEachOpenWorkspaceSessionAcrossSelection() async throws {
    let fixture = try VimServiceFixture()
    let first = try #require(
        try await fixture.call("Vim.createWorkspace", ["title": "First", "entry": "index.html"])["workspaceID"]
            as? String)
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "alpha\nbeta"])
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "ggx"])
    let second = try #require(
        try await fixture.call("Vim.createWorkspace", ["title": "Second", "entry": "index.html"])["workspaceID"]
            as? String)
    #expect(await fixture.artifacts.openWorkspaceIDs(editorID: "delegate") == [first, second])
    let open = await fixture.artifacts.openFacts(editorID: "delegate")
    #expect(open.selectedWorkspaceID == second && open.count == 2 && open.limit == ArtifactService.openLimit)
    #expect(open.items.map(\.workspaceID) == [first, second] && open.items.map(\.selected) == [false, true])

    // The unselected surface stays visible but rejects native input.
    let parked = VimSurfaceModel(key: .init(editorID: "delegate", workspaceID: first), service: fixture.vim)
    await parked.wake()
    #expect(parked.snapshot?.title == "First")
    await parked.submit("x")
    #expect(parked.diagnostic?.contains("notSelected") == true)

    // Selecting the first workspace again resumes its session: undo still restores the deleted character.
    try await fixture.call("Vim.resumeWorkspace", ["workspaceID": first])
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "u"])
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == "alpha\nbeta\n")
    #expect(await fixture.artifacts.selectedFacts(editorID: "delegate")?.workspaceID == first)

    // Deselecting keeps both open; closing one unselected workspace releases only its session.
    try await fixture.call("Vim.deselectWorkspace")
    #expect(await fixture.artifacts.selectedFacts(editorID: "delegate") == nil)
    try await fixture.call("Vim.closeWorkspace", ["workspaceID": second])
    #expect(await fixture.artifacts.openWorkspaceIDs(editorID: "delegate") == [first])
    #expect(await fixture.vim.surfaceKeys.map(\.workspaceID) == [first])
    // One editor holds at most `openLimit` workspaces; another open fails until one is closed.
    for index in 1..<ArtifactService.openLimit {
        try await fixture.call("Vim.createWorkspace", ["title": "Extra \(index)", "entry": "index.html"])
    }
    await #expect(throws: ActionExecutionFailure.self) {
        try await fixture.call("Vim.createWorkspace", ["title": "Over", "entry": "index.html"])
    }
    #expect(await fixture.artifacts.openWorkspaceIDs(editorID: "delegate").count == ArtifactService.openLimit)
    try await fixture.close()
}

@Test func vimHighlightsVisibleLinesInCharacterColumnsWithContextFromTheBufferStart() throws {
    let language = try #require(CodeHighlighter.language(forPath: "app.js"))
    let lines = ["/* opened above", "still */ let 名 = '值'", "x"]
    let visible = VimService.highlights(lines, visible: 1...2, language: language)
    #expect(visible.count == 2 && visible[1].isEmpty)
    #expect(visible[0].contains { $0.kind == .comment && $0.columns == 0..<8 })
    #expect(visible[0].contains { $0.kind == .keyword && $0.columns == 9..<12 })
    #expect(visible[0].contains { $0.kind == .string && $0.columns == 17..<20 })
}

@Test func vimViewLinesReadsNumberedRangesOfUnsavedTextWithoutMovingTheCursor() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    let text = (1...250).map { "line \($0)" }.joined(separator: "\n")
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": text])
    let cursor = try #require(try await fixture.context()["cursor"] as? [String: Any])
    let page = try await fixture.call("Vim.Files.viewLines", ["line": "100", "count": "3"])
    #expect(page["path"] as? String == "index.html" && page["lineCount"] as? Int == 250)
    #expect(page["firstLine"] as? Int == 100 && page["lastLine"] as? Int == 102 && page["next"] as? Int == 103)
    #expect(page["text"] as? String == "100\tline 100\n101\tline 101\n102\tline 102")
    #expect((page["revision"] as? String)?.isEmpty == false)
    // The default range, the ceiling and the end of the file.
    #expect(try await fixture.call("Vim.Files.viewLines", ["path": "index.html"])["lastLine"] as? Int == 120)
    let tail = try await fixture.call("Vim.Files.viewLines", ["line": "200", "count": "200"])
    #expect(tail["lastLine"] as? Int == 250 && tail["next"] == nil)
    #expect(
        try #require(try await fixture.context()["cursor"] as? [String: Any]) as NSDictionary == cursor as NSDictionary)
    // A count above the ceiling reads 200 lines and reports where to continue.
    let clamped = try await fixture.call("Vim.Files.viewLines", ["line": "1", "count": "224"])
    #expect(clamped["lastLine"] as? Int == 200 && clamped["next"] as? Int == 201)
    await #expect(throws: VimError.self) { try await fixture.call("Vim.Files.viewLines", ["count": "0"]) }
    await #expect(throws: VimError.self) { try await fixture.call("Vim.Files.viewLines", ["line": "251"]) }
    let missing = try await fixture.call("Vim.Files.viewLines", ["path": "none.js"])
    #expect(missing["outcome"] as? String == "error" && missing["errorCode"] as? String == "missingFile")
    try await fixture.close()
}

@Test func vimPatternNotFoundExplainsWordBoundariesForPerlStyleEscapes() {
    #expect(VimError.patternNotFound(#"f\.r\b"#).description.contains(#"use \< and \>"#))
    #expect(!VimError.patternNotFound("abc").description.contains("word boundaries"))
}

@Test func vimReceiptSaysWhenACommandLeavesTheTextUnchanged() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "a: 14 // width,\nb: 1"])
    // Deleting and retyping the same comma, or substituting a text with itself, changes nothing.
    let same = try await fixture.call(
        "Vim.ex", ["reference": try await fixture.reference(), "command": "1s/width,/width,/"])
    #expect((same["changedRanges"] as? [Any])?.isEmpty == true)
    #expect((same["note"] as? String)?.contains("No net change") == true)
    let real = try await fixture.call(
        "Vim.ex", ["reference": try await fixture.reference(), "command": "1s/14 \\/\\/ width,/14, \\/\\/ width/"])
    #expect((real["changedRanges"] as? [Any])?.count == 1 && real["note"] == nil)
    try await fixture.close()
}

@Test @MainActor func vimEditorErrorsAreResultsOnTheMessageLineNotActionFailures() async throws {
    let fixture = try VimServiceFixture()
    let created = try await fixture.call("Vim.createWorkspace", ["title": "Fixture", "entry": "index.html"])
    let key = VimSurfaceKey(
        editorID: "delegate", workspaceID: try #require(created["workspaceID"] as? String))
    try await fixture.call(
        "Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": "alpha\nbeta"])
    let before = try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"]
    func error(_ path: String, _ args: [String: String]) async throws -> [String: Any] {
        var args = args
        args["reference"] = try await fixture.reference()
        return try await fixture.call(path, args)
    }
    // Each is a normal result with Vim's wording; none throws and none changes the text.
    let search = try await error("Vim.keys", ["keys": "/missing<CR>"])
    #expect(search["outcome"] as? String == "error" && search["errorCode"] as? String == "patternNotFound")
    #expect(search["message"] as? String == "E486: Pattern not found: missing")
    let substitute = try await error("Vim.ex", ["command": "%s/zzz/y/"])
    #expect((substitute["message"] as? String)?.hasPrefix("E486: Pattern not found: zzz") == true)
    let unknown = try await error("Vim.ex", ["command": "frobnicate"])
    #expect((unknown["message"] as? String)?.hasPrefix("E492: Not an editor command: :frobnicate") == true)
    let register = try await error("Vim.keys", ["keys": "\"qp"])
    #expect(register["message"] as? String == "E353: Nothing in register q")
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"] == before)
    // The error shows on the message line of the editor context and the surface, and the next command clears it.
    let context = try await fixture.context()
    #expect(context["message"] as? String == "E353: Nothing in register q")
    let model = VimSurfaceModel(key: key, service: fixture.vim)
    await model.wake()
    #expect(model.snapshot?.messageIsError == true && model.snapshot?.message == "E353: Nothing in register q")
    // Native input reports the same way instead of as a diagnostic.
    await model.submit("/nothing<CR>")
    #expect(model.diagnostic == nil && model.snapshot?.message == "E486: Pattern not found: nothing")
    #expect(model.snapshot?.messageIsError == true)
    let fine = try await error("Vim.keys", ["keys": "j"])
    #expect(fine["outcome"] as? String == "completed")
    #expect(try await fixture.context()["message"] == nil)
    // Protocol problems stay failures.
    await #expect(throws: VimError.staleReference) {
        try await fixture.call("Vim.keys", ["reference": "vim_ref_1", "keys": "x"])
    }
    try await fixture.close()
}

@Test func vimLiteralReplacementScopesReadsAndPreservesFocusAndUndo() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    let path = "game.js"
    try await fixture.call("Vim.openBuffer", ["path": path, "reference": try await fixture.reference()])
    let special = #"const re = /\n/; const label = "$1 & <Esc> 中文";"#
    let long = String(repeating: "b", count: 410) + "hidden"
    let initial = "duplicate\nduplicate\n" + special + "\nnext\n" + long
    try await fixture.call("Vim.insert", ["entry": "i", "reference": try await fixture.reference(), "text": initial])
    try await fixture.call("Vim.openBuffer", ["path": "index.html", "reference": try await fixture.reference()])
    let before = try #require(try await fixture.artifacts.draft(editorID: "delegate")).files[path]
    let read = try #require(try await fixture.call("Vim.Files.viewLines", ["path": path])["reference"] as? String)
    func patch(_ reference: String, _ old: String, _ new: String) async throws -> [String: Any] {
        try await fixture.call(
            "Vim.Files.replaceText", ["path": path, "reference": reference, "oldText": old, "newText": new])
    }
    await #expect(throws: VimError.ambiguousMatch) { try await patch(read, "duplicate", "x") }
    await #expect(throws: VimError.notFound) { try await patch(read, "hidden", "") }
    await #expect(throws: VimError.staleReadReference) { try await patch(try await fixture.reference(), special, "x") }
    let narrow = try #require(
        try await fixture.call("Vim.Files.viewLines", ["path": path, "line": "2", "count": "1"])["reference"] as? String
    )
    await #expect(throws: VimError.notFound) { try await patch(narrow, special, "x") }
    let onlySecondLine = try await patch(narrow, "duplicate", "duplicate")
    #expect((onlySecondLine["changedRanges"] as? [[String: String]])?.isEmpty == true)
    let noop = try await patch(read, special, special)
    #expect((noop["changedRanges"] as? [[String: String]])?.isEmpty == true)
    let changed = try await patch(read, special + "\nnext", "")
    #expect(changed["path"] as? String == path && changed["revision"] != nil)
    #expect((try await fixture.context()["buffer"] as? [String: Any])?["path"] as? String == "index.html")
    await #expect(throws: VimError.staleReadReference) { try await patch(read, "duplicate", "x") }
    let after = try #require(try await fixture.artifacts.draft(editorID: "delegate")).files[path]
    #expect(after == before?.replacingOccurrences(of: special + "\nnext", with: ""))
    try await fixture.call("Vim.openBuffer", ["path": path, "reference": try await fixture.reference()])
    try await fixture.call("Vim.keys", ["keys": "u", "reference": try await fixture.reference()])
    #expect(try await fixture.artifacts.draft(editorID: "delegate")?.files[path] == before)
    let first = try #require(
        try await fixture.call("Vim.Files.viewLines", ["line": "1", "count": "1"])["reference"] as? String)
    for _ in 0..<64 { _ = try await fixture.call("Vim.Files.viewLines", ["count": "1"]) }
    await #expect(throws: VimError.staleReadReference) { try await patch(first, "duplicate", "x") }
    try await fixture.close()
}

@Test func vimLiteralUndoPreservesUnicodeSpelling() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    let composed = "caf\u{00E9}"
    let decomposed = "cafe\u{0301}"
    try await fixture.call("Vim.insert", ["reference": try await fixture.reference(), "entry": "i", "text": composed])
    let reference = try #require(try await fixture.call("Vim.Files.viewLines")["reference"] as? String)
    try await fixture.call(
        "Vim.Files.replaceText",
        ["path": "index.html", "reference": reference, "oldText": composed, "newText": decomposed])
    let replaced = try #require(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"])
    #expect(replaced.utf8.elementsEqual((decomposed + "\n").utf8))
    try await fixture.call("Vim.keys", ["reference": try await fixture.reference(), "keys": "u"])
    let restored = try #require(try await fixture.artifacts.draft(editorID: "delegate")?.files["index.html"])
    #expect(restored.utf8.elementsEqual((composed + "\n").utf8))
    try await fixture.close()
}

@Test func vimVisiblePanesShareBudgetAndSplitAtomically() async throws {
    let fixture = try VimServiceFixture()
    try await fixture.start()
    let source = (1...48).map { "line\($0)-" + String(repeating: "👩🏽‍💻", count: 46) }.joined(separator: "\n")
    func command(_ name: String, _ args: [String: String]) async throws -> [String: Any] {
        var args = args
        args["reference"] = try await fixture.reference()
        return try await fixture.call("Vim." + name, args)
    }
    _ = try await command("insert", ["entry": "i", "text": source])
    let original = try await fixture.context()
    #expect(original["otherViewports"] == nil)
    let originalWindow = try #require((original["layout"] as? [String: Any])?["activeWindowID"] as? String)
    await #expect(throws: (any Error).self) {
        try await command("splitWindow", ["orientation": "horizontal", "line": "49"])
    }
    #expect(try await fixture.context()["sequence"] as? Int == original["sequence"] as? Int)
    _ = try await command("splitWindow", ["orientation": "horizontal", "line": "1"])
    let pair = try await fixture.context()
    let primary = try #require(pair["viewport"] as? [String: Any])
    let peer = try #require((pair["otherViewports"] as? [[String: Any]])?.first)
    let secondary = try #require(peer["viewport"] as? [String: Any])
    let primaryLines = try #require(primary["lastLine"] as? Int) - (try #require(primary["firstLine"] as? Int)) + 1
    let secondaryLines =
        try #require(secondary["lastLine"] as? Int) - (try #require(secondary["firstLine"] as? Int)) + 1
    #expect(primaryLines > secondaryLines && secondaryLines >= 2)
    for line in 2...15 {
        _ = try await command("splitWindow", ["orientation": "vertical", "line": String(line)])
    }
    let view = try await fixture.context()
    await #expect(throws: VimError.vimCapacity) {
        try await command("splitWindow", ["orientation": "horizontal"])
    }
    let stale = try #require(original["reference"] as? String)
    await #expect(throws: VimError.staleReference) {
        try await fixture.call("Vim.splitWindow", ["orientation": "vertical", "reference": stale])
    }
    let others = try #require(view["otherViewports"] as? [[String: Any]])
    #expect(others.count == 15)
    let active = try #require(view["viewport"] as? [String: Any])
    let activeText = try #require(active["text"] as? String)
    #expect(activeText.contains("15\tline15-"))
    var bytes = activeText.utf8.count
    for pane in others {
        let row = try #require((pane["cursor"] as? [String: Int])?["line"])
        let text = try #require((pane["viewport"] as? [String: Any])?["text"] as? String)
        #expect(text.contains("\(row)\tline\(row)-"))
        bytes += text.utf8.count
    }
    #expect(bytes <= 8192)
    _ = try await command("ex", ["command": "%s/line/updated/"])
    let updated = try await fixture.context()
    let panes = try #require(updated["otherViewports"] as? [[String: Any]])
    let revision = try #require((updated["buffer"] as? [String: Any])?["revision"] as? Int)
    for pane in panes {
        #expect(pane["revision"] as? Int == revision)
        #expect(((pane["viewport"] as? [String: Any])?["text"] as? String)?.contains("updated") == true)
    }
    _ = try await command("focusWindow", ["windowID": originalWindow])
    _ = try await command("closeWindow", [:])
    #expect((try await fixture.context()["otherViewports"] as? [[String: Any]])?.count == 14)
    _ = try await command("ex", ["command": "new"])
    let empty = try await fixture.context()
    let emptyID = try #require((empty["layout"] as? [String: Any])?["activeWindowID"] as? String)
    let previous = try #require((empty["otherViewports"] as? [[String: Any]])?.first?["windowID"] as? String)
    _ = try await command("focusWindow", ["windowID": previous])
    let visible = try #require(try await fixture.context()["otherViewports"] as? [[String: Any]])
    let emptyPane = try #require(visible.first { $0["windowID"] as? String == emptyID })
    #expect(emptyPane["viewport"] == nil && emptyPane["bufferID"] == nil)
    _ = try await command("closeWindow", [:])
    _ = try await command("openTab", ["path": "other.js"])
    #expect(try await fixture.context()["otherViewports"] == nil)
    try await fixture.close()
}
