import Foundation
import FunctionContracts
import StorageFiles
import StorageSQLite
import Testing

@testable import Actions

/// A Vim service over a real workspace store with one Writer caller.
private struct VimServiceFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vim-service-" + UUID().uuidString)
    let records: SQLiteRepositories
    let workspace: ArtifactWorkspace
    let artifacts: ArtifactService
    let vim: VimService

    init() throws {
        records = try SQLiteRepositories.temporary()
        workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
        artifacts = ArtifactService(workspace: workspace, present: { _, _, _, _, _ in #"{"status":"observed"}"# })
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
                source: "assistant", sessionID: "session", inputID: UUID().uuidString, workspaceEditorID: editor),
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
    await #expect(throws: VimError.protectedEntry) {
        try await fixture.call("Vim.Files.deleteFile", ["path": "index.html", "treeRevision": String(tree)])
    }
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
    try await fixture.start()
    let model = VimSurfaceModel(editorID: "delegate", service: fixture.vim)
    await model.wake()
    #expect(model.phase == .detached)
    _ = try await fixture.context()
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
