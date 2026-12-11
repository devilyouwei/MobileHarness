import Actions
import Foundation
import StorageCore
import StorageDatabase
import StorageFiles
import StorageSQLite
import StorageTasks
import Testing

/// Real task identities are required before a workspace can be written.
func workspaceFixtureRepositories(url: URL? = nil, count: Int = 1) async throws -> SQLiteRepositories {
    let records = try url.map { try SQLiteRepositories(url: $0) } ?? SQLiteRepositories.temporary()
    for number in 1...count {
        if (try? await records.writerExecutions.workspace("workspace_\(number)", agent: "writer")) != nil { continue }
        let task = try await records.seedDelegation(
            workspaceID: nil, goal: "Fixture \(number)", input: "Create", sourceDialog: nil, agent: "writer")
        try await records.endSeedDelegation(task.delegateID, status: "completed")
    }
    return records
}

@Test func workspaceCatalogFiltersOrdersAndPagesMetadataInSQLite() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories(count: 16)
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let draft = try ArtifactDraft(files: ["index.html": "private source"])
    for number in 1...15 {
        let id = try #require(WorkspaceID(rawValue: "workspace_\(number)"))
        let title = number == 14 ? "Unrelated" : "神经流程图 \(number)"
        _ = try await workspace.publish(id: id, expecting: nil, title: title, draft: draft)
    }
    let catalog = records.workspaces
    let first = try await catalog.catalogPage(.init(text: "流程图"))
    #expect(first.entries.count == 12 && first.hasNext && first.entries.allSatisfy { $0.title.contains("流程图") })
    #expect(first.entries.first?.id.rawValue == "workspace_15")
    // Counts come from the same read: 14 matches fill two pages of the 15 ready workspaces.
    #expect(first.totalItems == 14 && first.totalPages == 2 && first.totalWorkspaces == 15 && first.page == 1)
    let second = try await catalog.catalogPage(.init(text: "流程图", page: 2))
    #expect(second.entries.map(\.id.rawValue) == ["workspace_2", "workspace_1"] && !second.hasNext)
    #expect(second.totalItems == 14 && second.totalWorkspaces == 15)
    #expect(try await catalog.catalogPage(.init(text: "流程图", page: 3)).entries.isEmpty)
    #expect(try await catalog.catalogPage(.init(text: "workspace_14")).entries.map(\.title) == ["Unrelated"])
    #expect(try await catalog.catalogPage(.init(text: "private source")).entries.isEmpty)
    #expect(try await catalog.catalogPage(.init(text: "%")).entries.isEmpty)
    let ascending = try await catalog.catalogPage(.init(order: .createdAtAsc))
    #expect(ascending.entries.first?.id.rawValue == "workspace_1" && ascending.entries.count == 12)
    // A description is searchable and never advances content time.
    let target = try #require(WorkspaceID(rawValue: "workspace_3"))
    let before = try #require(try await catalog.catalogEntry(target))
    try await catalog.updateDescription(target, description: "Blue arcade game with swipe controls")
    let described = try #require(try await catalog.catalogEntry(target))
    #expect(described.contentUpdatedAt == before.contentUpdatedAt)
    #expect(try await catalog.catalogPage(.init(text: "swipe")).entries.map(\.id) == [target])
    // Date bounds are inclusive-exclusive on the ordered timestamp.
    let now = Date()
    #expect(
        try await catalog.catalogPage(.init(from: now.addingTimeInterval(-3600), to: now.addingTimeInterval(3600)))
            .entries.count == 12)
    #expect(try await catalog.catalogPage(.init(from: now.addingTimeInterval(3600))).entries.isEmpty)
    await #expect(throws: RecordStorageError.invalidRecord) { try await catalog.catalogPage(.init(page: 0)) }
    await #expect(throws: RecordStorageError.invalidRecord) {
        try await catalog.catalogPage(.init(from: now, to: now))
    }
    try await records.shutdown()
}

@Test func workspaceContentTimeIgnoresTitleOnlyCommitsAndOpenTimeIsRecorded() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories(count: 2)
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let first = try #require(WorkspaceID(rawValue: "workspace_1"))
    let second = try #require(WorkspaceID(rawValue: "workspace_2"))
    let project = try await workspace.publish(
        id: first, expecting: nil, title: "First", draft: ArtifactDraft(files: ["index.html": "<p>1</p>"]))
    _ = try await workspace.publish(
        id: second, expecting: nil, title: "Second", draft: ArtifactDraft(files: ["index.html": "<p>2</p>"]))
    let edited = try #require(try await records.workspaces.catalogEntry(second)).contentUpdatedAt
    try await Task.sleep(for: .milliseconds(1100))
    _ = try await workspace.publish(
        id: first, expecting: project.revision, title: "Renamed", draft: ArtifactDraft(files: project.files))
    #expect(try await records.workspaces.latestEdited()?.id == second)
    #expect(try #require(try await records.workspaces.catalogEntry(second)).contentUpdatedAt == edited)
    #expect(try await records.workspaces.latestOpened() == nil)
    try await records.workspaces.markOpened(first, at: Date())
    #expect(try await records.workspaces.latestOpened()?.id == first)
    let byContent = try await records.workspaces.catalogPage(.init(order: .updatedAtDesc))
    #expect(byContent.entries.map(\.id) == [second, first])
    let beforeEdit = try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 2)
    #expect(beforeEdit.map(\.workspaceID) == [second.rawValue, first.rawValue])
    #expect(beforeEdit.map(\.contentUpdatedAt) == byContent.entries.map(\.contentUpdatedAt))
    let renamed = try await workspace.project(first)
    _ = try await workspace.publish(
        id: first, expecting: renamed.revision, title: "Renamed", draft: ArtifactDraft(files: ["index.html": "new"]))
    let latest = try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 1)
    let older = try await records.writerExecutions.workspaces(agent: "writer", before: 1, limit: 1)
    #expect(latest.map(\.workspaceID) == [first.rawValue])
    #expect(older.map(\.workspaceID) == [second.rawValue])
    try await records.shutdown()
}

@Test func workspaceUsesCurrentFilesWithoutVersionHistory() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))

    let first = try await workspace.publish(
        id: id, expecting: nil, title: "Graph",
        draft: ArtifactDraft(files: ["index.html": "<h1>First</h1>", "empty.css": ""]))

    let url = try await workspace.entry(first)
    #expect(url.path.hasSuffix("writer/workspace_1/index.html"))
    let next = try ArtifactDraft(files: ["index.html": "<h1>Second</h1>", "assets/style.css": "h1{color:red}"])
    try await workspace.checkpoint(
        .init(
            workspaceID: id, baseRevision: first.revision, title: "Graph", entry: "index.html", draft: next,
            interrupted: true))
    #expect(try String(contentsOf: url, encoding: .utf8) == "<h1>Second</h1>")
    #expect(try await workspace.project(id).files == next.files)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("writer/workspace_1/empty.css").path))
    let second = try await workspace.publish(id: id, expecting: first.revision, title: "Graph", draft: next)
    await #expect(throws: ArtifactWorkspaceError.conflict) {
        try await workspace.publish(id: id, expecting: first.revision, title: "Stale", draft: next)
    }
    let reopened = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    #expect(try await reopened.project(id).revision == second.revision)
    #expect(try await reopened.checkpoint(for: id) == nil)
    try await reopened.delete(id)
    #expect(try await reopened.list().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    try await records.shutdown()
}

@Test func workspaceRetainsDeletionIdentityWhenConfinedCleanupFails() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
    defer { try? files.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    _ = try await workspace.publish(
        id: id, expecting: nil, title: "Delete", draft: ArtifactDraft(files: ["index.html": "safe"]))
    let original = root.appendingPathComponent(id.storagePath)
    let held = root.appendingPathComponent("held")
    try files.moveItem(at: original, to: held)
    try files.createSymbolicLink(at: original, withDestinationURL: held)
    await #expect(throws: FileStorageError.invalidPath) { try await workspace.delete(id) }
    #expect(try await records.workspaces.directory().filter(\.deleting).map(\.id) == [id])
    try files.removeItem(at: original)
    try files.moveItem(at: held, to: original)
    try await workspace.delete(id)
    #expect(try await records.workspaces.directory().isEmpty)
    try await records.shutdown()
}

@Test func workspaceLargeFilesAndDraftsSurviveReopenOnDisk() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("records.sqlite")
    let records = try await workspaceFixtureRepositories(url: url, count: 3)
    let disk = try DiskFileStore(root: root.appendingPathComponent("files"))
    let workspace = ArtifactWorkspace(disk: disk, catalog: records.workspaces)
    let source = String(repeating: "<p>中文🙂</p>", count: 240000)
    for number in 1...3 {
        let id = try #require(WorkspaceID(rawValue: "workspace_\(number)"))
        _ = try await workspace.publish(
            id: id, expecting: nil, title: "Large", draft: ArtifactDraft(files: ["index.html": source, "empty.js": ""]))
    }
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    let base = try await workspace.project(id)
    try await workspace.checkpoint(
        .init(
            workspaceID: id, baseRevision: base.revision, title: "Draft", entry: "index.html",
            draft: ArtifactDraft(files: ["index.html": source + "changed"]), interrupted: true))
    try await records.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let restored = ArtifactWorkspace(disk: disk, catalog: reopened.workspaces)
    #expect(try await restored.project(id).files["index.html"] == source + "changed")
    #expect(try await restored.checkpoint(for: id)?.interrupted == true)
    #expect(try await restored.list().count == 3)
    try await reopened.shutdown()
}

@Test func workspaceConcurrentWritersUseLeaseAndCurrentToken() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories()
    let disk = try DiskFileStore(root: root)
    let first = ArtifactWorkspace(disk: disk, catalog: records.workspaces)
    let second = ArtifactWorkspace(disk: disk, catalog: records.workspaces)
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    let base = try await first.publish(
        id: id, expecting: nil, title: "Base", draft: ArtifactDraft(files: ["index.html": "base"]))
    let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
        for workspace in [first, second] {
            group.addTask {
                do {
                    _ = try await workspace.publish(
                        id: id, expecting: base.revision, title: "Next",
                        draft: ArtifactDraft(files: ["index.html": "next"]))
                    return true
                } catch { return false }
            }
        }
        var count = 0
        for await success in group { if success { count += 1 } }
        return count
    }
    #expect(successes == 1)
    #expect(try await first.project(id).files["index.html"] == "next")
    try await records.shutdown()
}

extension AgentMessageRepository {
    func seedAgentRequest(
        id: String, requester: String, executor: String, goal: String, input: String, sourceDialog: String?
    ) async throws {
        try await enqueueAgentMessage(
            .init(
                id: id, sender: requester, receiver: executor, contract: "agent.task.v1",
                payload: JSONSerialization.data(withJSONObject: ["description": goal, "input": input]),
                correlationID: id, senderContext: sourceDialog, dedupeKey: id))
    }

}

extension SQLiteRepositories {
    func seedDelegation(workspaceID: String?, goal: String, input: String, sourceDialog: String?, agent: String)
        async throws
        -> SeededWriterWorkspace
    {
        let delegate = UUID().uuidString
        try await agentMessages.seedAgentRequest(
            id: delegate, requester: "assistant", executor: agent, goal: goal, input: input, sourceDialog: sourceDialog)
        _ = try await writerExecutions.beginRequest(
            delegateID: delegate, workspaceID: nil, goal: goal, input: input, sourceDialog: sourceDialog, agent: agent)
        let workspace: WriterWorkspaceRecord
        if let workspaceID {
            workspace = try await writerExecutions.selectWorkspace(requestID: delegate, workspaceID: workspaceID)
        } else {
            workspace = try await writerExecutions.createWorkspace(requestID: delegate, title: goal)
            try await writerExecutions.prepareWorkspace(
                workspaceID: workspace.id, delegateID: delegate, agent: agent, ready: false)
        }
        return SeededWriterWorkspace(workspace: workspace, delegateID: delegate)
    }
    func endSeedDelegation(_ id: String, status: String, failure: String? = nil) async throws {
        let row = try await writerExecutions.request(id, agent: "writer")

        try await writerExecutions.completeRequest(
            id, eventID: UUID().uuidString, result: Data("{}".utf8), status: status, failure: failure,
            cancellationReason: nil)

        try await writerExecutions.retireRequest(id, failure: nil)

        _ = row
    }
}

@Test func agentOwnedTaskNumbersAndDelegationUUIDsAreIndependentAndDurable() async throws {
    let records = try SQLiteRepositories.temporary()
    let source = try await records.assistantConversations.current()
    let foreground = try await records.assistantTasks.createTask(dialog: source.id, agent: "assistant", goal: "Talk")
    #expect(foreground == "task_1")
    let id = UUID().uuidString
    try await records.agentMessages.seedAgentRequest(
        id: id, requester: "assistant", executor: "writer", goal: "Diagram", input: "Draw", sourceDialog: source.id)
    let first = try await records.writerExecutions.beginRequest(
        delegateID: id, workspaceID: nil, goal: "Diagram", input: "Draw", sourceDialog: nil, agent: "writer")
    let repeated = try await records.writerExecutions.beginRequest(
        delegateID: id, workspaceID: nil, goal: "Diagram", input: "Draw", sourceDialog: nil, agent: "writer")
    #expect(first.id == id && first.messageID == repeated.messageID && first.workspaceID.isEmpty)
    #expect(try await records.writerExecutions.workspaces(agent: "writer", before: nil, limit: 20).isEmpty)
    let workspace = try await records.writerExecutions.createWorkspace(requestID: id, title: "Diagram")
    try await records.writerExecutions.prepareWorkspace(
        workspaceID: workspace.id, delegateID: id, agent: "writer")
    #expect(workspace.id == "workspace_1")
    try await records.endSeedDelegation(id, status: "completed")
    let next = UUID().uuidString
    try await records.agentMessages.seedAgentRequest(
        id: next, requester: "assistant", executor: "writer", goal: "Edit", input: "Blue", sourceDialog: nil)
    let second = try await records.writerExecutions.beginRequest(
        delegateID: next, workspaceID: nil, goal: "Edit", input: "Blue", sourceDialog: nil, agent: "writer")
    #expect(second.messageID > first.messageID && second.workspaceID.isEmpty)
    _ = try await records.writerExecutions.selectWorkspace(requestID: next, workspaceID: workspace.id)
    #expect(try await records.writerExecutions.request(next, agent: "writer").workspaceID == workspace.id)
    try await records.endSeedDelegation(next, status: "completed")
    #expect(try await records.writerExecutions.delegationCount() == 2)
    try await records.shutdown()
}

@Test func workspaceIdentityRejectsTraversalAndMaterializesAgentTaskDirectory() async throws {
    for raw in [
        "task_1", "writer/task_1", "../workspace_1", "workspace_01", "workspace_0", "writer/workspace_1",
        "writer/../workspace_1", "writer/workspace_01", "writer/workspace_0", "/writer/workspace_1",
        "writer/workspace_1/extra",
    ] {
        #expect(WorkspaceID(rawValue: raw) == nil)
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let catalog = try await workspaceFixtureRepositories()
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: catalog.workspaces)
    let identity = try #require(WorkspaceID(rawValue: "workspace_1"))
    let published = try await workspace.publish(
        id: identity, expecting: nil, title: "Demo", draft: ArtifactDraft(files: ["index.html": "<h1>Demo</h1>"]))
    let url = try await workspace.entry(published)
    #expect(url.path.contains("/writer/workspace_1/"))
    #expect(try String(contentsOf: url, encoding: .utf8).contains("Demo"))
    try await catalog.shutdown()
}

@Test func writerWorkspaceSelectionRejectsInvalidTargetAndCancelledRequestAtomically() async throws {
    let records = try SQLiteRepositories.temporary()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let old = try await records.seedDelegation(
        workspaceID: nil, goal: "Existing", input: "seed", sourceDialog: nil, agent: "writer")
    let target = try #require(WorkspaceID(rawValue: old.workspaceID))
    _ = try await workspace.publish(
        id: target, expecting: nil, title: "Existing", draft: ArtifactDraft(files: ["index.html": "KEEP"]))
    try await records.endSeedDelegation(old.delegateID, status: "completed")
    let current = try await records.seedDelegation(
        workspaceID: nil, goal: "Locate", input: "query", sourceDialog: nil, agent: "writer")
    await #expect(throws: (any Error).self) {
        try await records.writerExecutions.selectWorkspace(
            requestID: current.delegateID, workspaceID: "workspace_999999")
    }
    #expect(try await records.writerExecutions.request(current.delegateID, agent: "writer").workspaceID == current.id)
    // A running delegation may move between workspaces; its messages follow the latest one, and every one is listed.
    _ = try await records.writerExecutions.selectWorkspace(requestID: current.delegateID, workspaceID: old.id)
    #expect(try await records.writerExecutions.request(current.delegateID, agent: "writer").workspaceID == old.id)
    #expect(try await records.writerExecutions.workspaceIDs(requestID: current.delegateID) == [old.id])
    try await records.writerExecutions.releaseWorkspace(requestID: current.delegateID)
    #expect(try await records.writerExecutions.request(current.delegateID, agent: "writer").workspaceID.isEmpty)
    let messageID = UUID().uuidString
    try await records.agentMessages.enqueueAgentMessage(
        .init(
            id: messageID, sender: "assistant", receiver: "writer", contract: "agent.task.v1",
            payload: Data(#"{"text":"Stop"}"#.utf8),
            correlationID: current.delegateID, replyTo: current.delegateID, dedupeKey: messageID))
    #expect(
        try await records.writerExecutions.acceptWriterCancellation(
            messageID, requestID: current.delegateID, reason: "Stop"))
    #expect(
        try await !records.writerExecutions.acceptWriterCancellation(
            messageID, requestID: current.delegateID, reason: "Stop"))
    await #expect(throws: (any Error).self) {
        try await records.writerExecutions.selectWorkspace(requestID: current.delegateID, workspaceID: old.id)
    }
    #expect(try await records.writerExecutions.request(current.delegateID, agent: "writer").workspaceID.isEmpty)
    #expect(try await records.writerExecutions.request(old.delegateID, agent: "writer").workspaceID == old.id)
    #expect(try await workspace.project(target).files == ["index.html": "KEEP"])
    try await records.shutdown()
}

/// Test setup explicitly creates both independent entities; production admission creates only a message.
struct SeededWriterWorkspace {
    let workspace: WriterWorkspaceRecord
    let delegateID: String
    var id: String { workspace.id }
    var workspaceID: String { workspace.workspaceID }
    var workspaceReady: Bool { workspace.workspaceReady }
    var title: String { workspace.title }
    var updatedAt: Date { workspace.updatedAt }
}

@Test func catalogFiltersByEntryTypeAndOrdersByOpenTimeWithConsistentCounts() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = try await workspaceFixtureRepositories(count: 18)
    let workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
    let entries = ["index.html", "notes.md", "a.txt", "main.swift", "Makefile"]
    for number in 1...17 {
        let id = try #require(WorkspaceID(rawValue: "workspace_\(number)"))
        let entry = number <= 13 ? "index.html" : entries[number - 13]
        _ = try await workspace.publish(
            id: id, expecting: nil, title: "Item \(number)", draft: ArtifactDraft(files: [entry: "x"]), entry: entry)
    }
    let catalog = records.workspaces
    // 13 HTML works fill two pages; the other types and the workspace total are counted in the same read.
    let html = try await catalog.catalogPage(.init(type: .html))
    #expect(html.totalItems == 13 && html.totalPages == 2 && html.entries.count == 12 && html.totalWorkspaces == 17)
    #expect(
        try await catalog.catalogPage(.init(type: .html, page: 2)).entries.map(\.id.rawValue) == ["workspace_1"])
    #expect(try await catalog.catalogPage(.init(type: .markdown)).entries.map(\.id.rawValue) == ["workspace_14"])
    #expect(try await catalog.catalogPage(.init(type: .text)).entries.map(\.id.rawValue) == ["workspace_15"])
    #expect(try await catalog.catalogPage(.init(type: .source)).entries.map(\.id.rawValue) == ["workspace_16"])
    #expect(try await catalog.catalogPage(.init(type: .other)).entries.map(\.id.rawValue) == ["workspace_17"])
    let filtered = try await catalog.catalogPage(.init(text: "Item 1", type: .html))
    #expect(filtered.totalItems == 5 && filtered.totalWorkspaces == 17)
    let none = try await catalog.catalogPage(.init(type: .markdown, page: 2))
    #expect(none.entries.isEmpty && none.totalItems == 1 && none.totalPages == 1)
    // Open time orders both ways, unknown times last, and date bounds exclude unknown times.
    let start = Date()
    for (offset, number) in [5, 9, 2].enumerated() {
        try await catalog.markOpened(
            try #require(WorkspaceID(rawValue: "workspace_\(number)")), at: start.addingTimeInterval(Double(offset)))
    }
    let recent = try await catalog.catalogPage(.init(order: .openedAtDesc))
    #expect(recent.entries.prefix(3).map(\.id.rawValue) == ["workspace_2", "workspace_9", "workspace_5"])
    #expect(recent.entries.dropFirst(3).allSatisfy { $0.openedAt == nil })
    #expect(
        try await catalog.catalogPage(.init(order: .openedAtAsc)).entries.prefix(3).map(\.id.rawValue) == [
            "workspace_5", "workspace_9", "workspace_2",
        ])
    let opened = try await catalog.catalogPage(.init(order: .openedAtDesc, from: start.addingTimeInterval(-1)))
    #expect(opened.totalItems == 3 && opened.entries.count == 3 && opened.totalWorkspaces == 17)
    try await records.shutdown()
}
