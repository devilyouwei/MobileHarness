import Foundation
internal import GRDB
import StorageCore
import StorageDatabase

public final class SQLiteWorkspaceRepository: WorkspaceRepository {
    private let database: SQLiteDatabase
    internal init(database: SQLiteDatabase) { self.database = database }
    private static func number(_ id: WorkspaceID) throws -> Int64 {
        guard id.agent == "writer" else { throw RecordStorageError.invalidID }
        return try BusinessRecordID.number(id.rawValue, kind: .workspace)
    }
    private static func value(_ row: Row, db: Database, includingFiles: Bool) throws -> WorkspaceSummary {
        let record = try WriterWorkspaceRow(row: row)
        guard let key = record.id else { throw RecordStorageError.invalidRecord }
        guard let id = WorkspaceID(rawValue: "workspace_\(key)") else {
            throw RecordStorageError.invalidRecord
        }
        let raw: String? = record.workspaceToken
        let revision = raw.flatMap(UUID.init(uuidString:))
        guard raw == nil || revision != nil else { throw RecordStorageError.invalidRecord }
        let files = includingFiles ? try WorkspaceFileRow.files(db, workspaceID: key) : []
        return .init(
            id: id, title: record.title, entry: record.entry, revision: revision,
            hasDraft: record.hasDraft != 0, deleting: record.workspaceState == "deleting", files: files,
            needsIndexRecovery: record.indexNeedsRecovery != 0)
    }
    public func allocateWorkspace(title: String) async throws -> WorkspaceID {
        try database.write { db in
            let now = Date().timeIntervalSince1970
            var row = WriterWorkspaceRow(title: title, createdAt: now)
            try row.insert(db)
            guard let key = row.id, let id = WorkspaceID(rawValue: "workspace_\(key)") else {
                throw RecordStorageError.invalidRecord
            }
            return id
        }
    }
    public func directory() async throws -> [WorkspaceSummary] {
        try database.read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM writer_workspaces WHERE workspace_state IN ('ready','deleting') ORDER BY id"
            ).map {
                try Self.value($0, db: db, includingFiles: false)
            }
        }
    }
    private static func entry(_ row: Row) throws -> WorkspaceCatalogEntry {
        let record = try WriterWorkspaceRow(row: row)
        guard let key = record.id, let id = WorkspaceID(rawValue: "workspace_\(key)") else {
            throw RecordStorageError.invalidRecord
        }
        return .init(
            id: id, title: record.title, description: record.description, entry: record.entry,
            createdAt: Date(timeIntervalSince1970: record.createdAt),
            contentUpdatedAt: record.contentUpdatedAt.map(Date.init(timeIntervalSince1970:)),
            openedAt: record.openedAt.map(Date.init(timeIntervalSince1970:)), hasDraft: record.hasDraft != 0)
    }
    public func catalogPage(_ query: WorkspaceCatalogQuery) async throws -> WorkspaceCatalogPage {
        let size = WorkspaceCatalogQuery.pageSize
        guard query.page >= 1, query.page <= (Int.max - 1) / size else { throw RecordStorageError.invalidRecord }
        if let from = query.from, let to = query.to, from >= to { throw RecordStorageError.invalidRecord }
        let column = Self.column(query.order)
        let direction = query.order.descending ? "DESC" : "ASC"
        var conditions = [
            "workspace_state='ready'",
            "(? = '' OR instr(lower(title), lower(?)) > 0 OR instr(lower(description), lower(?)) > 0 OR ('workspace_' || id) = ?)",
        ]
        var arguments: [any DatabaseValueConvertible] = [query.text, query.text, query.text, query.text]
        if let from = query.from {
            conditions.append("\(column) >= ?")
            arguments.append(from.timeIntervalSince1970)
        }
        if let to = query.to {
            conditions.append("\(column) < ?")
            arguments.append(to.timeIntervalSince1970)
        }
        let filter = conditions.joined(separator: " AND ")
        let order = "ORDER BY \(column) IS NULL, \(column) \(direction), id \(direction)"
        let offset = (query.page - 1) * size
        // One read transaction: the page and both counts describe the same catalog state.
        return try database.read { db in
            let total =
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM writer_workspaces WHERE workspace_state='ready'") ?? 0
            let rows: [Row]
            let matching: Int
            if let type = query.type {
                // The type derives from the entry path, so it filters on identity first and fetches only the page.
                let light = try Row.fetchAll(
                    db, sql: "SELECT id, entry FROM writer_workspaces WHERE \(filter) \(order)",
                    arguments: StatementArguments(arguments))
                let ids = light.filter { WorkspaceType(entry: $0["entry"]) == type }.map { $0["id"] as Int64 }
                matching = ids.count
                let slice = Array(ids.dropFirst(offset).prefix(size))
                let fetched = try Row.fetchAll(
                    db,
                    sql:
                        "SELECT * FROM writer_workspaces WHERE id IN (\(slice.map { _ in "?" }.joined(separator: ",")))",
                    arguments: StatementArguments(slice))
                let byID = Dictionary(uniqueKeysWithValues: fetched.map { ($0["id"] as Int64, $0) })
                rows = slice.compactMap { byID[$0] }
            } else {
                matching =
                    try Int.fetchOne(
                        db, sql: "SELECT COUNT(*) FROM writer_workspaces WHERE \(filter)",
                        arguments: StatementArguments(arguments)) ?? 0
                rows = try Row.fetchAll(
                    db, sql: "SELECT * FROM writer_workspaces WHERE \(filter) \(order) LIMIT ? OFFSET ?",
                    arguments: StatementArguments(arguments + [size, offset]))
            }
            return .init(
                entries: try rows.map(Self.entry), page: query.page, totalItems: matching, totalWorkspaces: total)
        }
    }
    /// The stored timestamp an order sorts by and date bounds filter.
    private static func column(_ order: WorkspaceCatalogOrder) -> String {
        switch order {
        case .createdAtDesc, .createdAtAsc: "created_at"
        case .updatedAtDesc, .updatedAtAsc: "content_updated_at"
        case .openedAtDesc, .openedAtAsc: "opened_at"
        }
    }
    public func catalogEntry(_ id: WorkspaceID) async throws -> WorkspaceCatalogEntry? {
        try database.read { db in
            try Row.fetchOne(
                db, sql: "SELECT * FROM writer_workspaces WHERE id=? AND workspace_state='ready'",
                arguments: [try Self.number(id)]
            ).map(Self.entry)
        }
    }
    public func latestOpened() async throws -> WorkspaceCatalogEntry? { try latest("opened_at") }
    public func latestEdited() async throws -> WorkspaceCatalogEntry? { try latest("content_updated_at") }
    private func latest(_ column: String) throws -> WorkspaceCatalogEntry? {
        try database.read { db in
            try Row.fetchOne(
                db,
                sql: """
                    SELECT * FROM writer_workspaces WHERE workspace_state='ready' AND \(column) IS NOT NULL
                    ORDER BY \(column) DESC, id DESC LIMIT 1
                    """
            ).map(Self.entry)
        }
    }
    public func updateDescription(_ id: WorkspaceID, description: String) async throws {
        let value = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 1024 else { throw RecordStorageError.invalidRecord }
        try database.write { db in
            try db.execute(
                sql:
                    "UPDATE writer_workspaces SET description=?,revision=revision+1 WHERE id=? AND workspace_state='ready'",
                arguments: [value, try Self.number(id)])
            guard db.changesCount == 1 else { throw RecordStorageError.missingRecord }
        }
    }
    public func markOpened(_ id: WorkspaceID, at date: Date) async throws {
        try database.write { db in
            try db.execute(
                sql: "UPDATE writer_workspaces SET opened_at=? WHERE id=? AND workspace_state='ready'",
                arguments: [date.timeIntervalSince1970, try Self.number(id)])
            guard db.changesCount == 1 else { throw RecordStorageError.missingRecord }
        }
    }
    public func workspace(_ id: WorkspaceID) async throws -> WorkspaceSummary? {
        try database.read { db in
            guard
                let row = try Row.fetchOne(
                    db, sql: "SELECT * FROM writer_workspaces WHERE id=? AND workspace_state='ready'",
                    arguments: [try Self.number(id)])
            else { return nil }
            guard row["write_lease"] as String? == nil else { throw RecordStorageError.busy }
            return try Self.value(row, db: db, includingFiles: true)
        }
    }
    public func claim(_ id: WorkspaceID, expecting: UUID?, lease: UUID) async throws {
        try database.write { db in
            let number = try Self.number(id)
            guard
                let row = try Row.fetchOne(
                    db, sql: "SELECT * FROM writer_workspaces WHERE id=?", arguments: [number])
            else { throw RecordStorageError.missingRecord }
            guard !["deleting", "deleted"].contains(row["workspace_state"] as String),
                (row["write_lease"] as String?) == nil,
                (row["workspace_token"] as String?) == expecting?.uuidString
            else { throw RecordStorageError.conflict }
            try db.execute(
                sql:
                    "UPDATE writer_workspaces SET write_lease=?,has_draft=1,index_needs_recovery=1,workspace_state='ready',revision=revision+1 WHERE id=?",
                arguments: [lease.uuidString, row["id"] as Int64])
        }
    }
    public func commit(_ value: WorkspaceSummary, lease: UUID) async throws {
        try database.write { db in
            guard
                let row = try Row.fetchOne(
                    db,
                    sql:
                        "SELECT id FROM writer_workspaces WHERE id=? AND write_lease=? AND workspace_state NOT IN ('deleting','deleted')",
                    arguments: [try Self.number(value.id), lease.uuidString])
            else { throw RecordStorageError.conflict }
            let key: Int64 = row["id"]
            let contentChanged = try WorkspaceFileRow.files(db, workspaceID: key) != value.files
            try WorkspaceFileRow.replace(db, workspaceID: key, files: value.files)
            let now = Date().timeIntervalSince1970
            try db.execute(
                sql: """
                    UPDATE writer_workspaces SET updated_at=?,content_updated_at=CASE WHEN ? THEN ? ELSE content_updated_at END,
                    title=?,entry=?,workspace_token=?,has_draft=?,index_needs_recovery=0,write_lease=NULL,revision=revision+1 WHERE id=?
                    """,
                arguments: [
                    now, contentChanged, now, value.title, value.entry, value.revision?.uuidString,
                    value.hasDraft ? 1 : 0, key,
                ])
        }
    }
    public func release(_ id: WorkspaceID, lease: UUID) async throws {
        try database.write { db in
            try db.execute(
                sql:
                    "UPDATE writer_workspaces SET write_lease=NULL,has_draft=1,index_needs_recovery=1 WHERE id=? AND write_lease=?",
                arguments: [try Self.number(id), lease.uuidString])
        }
    }
    public func markDeleting(_ id: WorkspaceID) async throws {
        try database.write { db in
            try db.execute(
                sql:
                    "UPDATE writer_workspaces SET workspace_state='deleting',revision=revision+1 WHERE id=? AND write_lease IS NULL AND NOT EXISTS(SELECT 1 FROM writer_request_scopes m WHERE m.selected_workspace_id=writer_workspaces.id AND m.retirement IN ('pending','failed'))",
                arguments: [try Self.number(id)])
            guard db.changesCount == 1 else { throw RecordStorageError.conflict }
        }
    }
    public func finishDeleting(_ id: WorkspaceID) async throws {
        try database.write { db in
            try db.execute(
                sql:
                    "UPDATE writer_workspaces SET workspace_state='deleted',deleted_at=strftime('%s','now') WHERE id=? AND workspace_state='deleting' AND write_lease IS NULL",
                arguments: [try Self.number(id)])
            guard db.changesCount == 1 else { throw RecordStorageError.conflict }
            try WorkspaceFileRow.replace(db, workspaceID: Self.number(id), files: [])
        }
    }
}
