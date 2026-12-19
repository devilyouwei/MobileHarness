import Foundation
internal import GRDB
import StorageCore
import StorageTasks

public final class SQLiteAgentTaskRepository: AgentTaskRepository {
    static let schemaSQL = """
        CREATE TABLE agent_tasks(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            agent_id TEXT NOT NULL,
            requirements_json TEXT NOT NULL CHECK(json_array_length(requirements_json) BETWEEN 1 AND 64),
            status TEXT NOT NULL DEFAULT 'running',
            summary TEXT,
            reason TEXT,
            start_request_id TEXT,
            end_request_id TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            finished_at REAL,
            CHECK((status='running' AND summary IS NULL AND reason IS NULL AND finished_at IS NULL)
               OR (status='completed' AND summary IS NOT NULL AND reason IS NULL AND finished_at IS NOT NULL)
               OR (status IN ('cancelled','failed') AND summary IS NULL AND reason IS NOT NULL AND finished_at IS NOT NULL)));
        CREATE UNIQUE INDEX active_agent_task ON agent_tasks(agent_id) WHERE status='running';
        CREATE INDEX agent_task_history ON agent_tasks(agent_id,id);
        CREATE INDEX agent_task_opening ON agent_tasks(start_request_id,agent_id);
        CREATE INDEX agent_task_closing ON agent_tasks(end_request_id,agent_id);
        """
    public var storageScope: UUID { database.storageScope }
    private let database: SQLiteDatabase
    init(database: SQLiteDatabase) { self.database = database }

    static func record(_ row: Row) throws -> AgentTaskRecord {
        guard let status = AgentTaskRecord.Status(rawValue: row["status"]) else {
            throw RecordStorageError.invalidRecord
        }
        return AgentTaskRecord(
            id: "task_\(row["id"] as Int64)", agent: row["agent_id"],
            requirements: try JSONDecoder().decode(
                [String].self, from: Data((row["requirements_json"] as String).utf8)),
            status: status, summary: row["summary"], reason: row["reason"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"]),
            finishedAt: (row["finished_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            startRequestID: row["start_request_id"], endRequestID: row["end_request_id"])
    }
    @discardableResult public func update(agent: String, text: String, requestID: String? = nil) throws
        -> String
    {
        try updateRecord(agent: agent, text: text, requestID: requestID).id
    }
    public func updateRecord(agent: String, text: String, requestID: String?) throws -> AgentTaskRecord {
        try AgentTaskRecord.validate(agent: agent, text: text, requestID: requestID)
        return try database.write { db in
            let now = Date().timeIntervalSince1970
            if let row = try Row.fetchOne(
                db, sql: "SELECT * FROM agent_tasks WHERE agent_id=? AND status='running'",
                arguments: [agent])
            {
                var task = try Self.record(row)
                let next = try AgentTaskRecord.append(text, to: task.requirements)
                try db.execute(
                    sql: "UPDATE agent_tasks SET requirements_json=?,updated_at=? WHERE id=?",
                    arguments: [try SQLiteRecordCoding.json(next), now, row["id"] as Int64])
                task.requirements = next
                task.updatedAt = Date(timeIntervalSince1970: now)
                return task
            }
            try db.execute(
                sql:
                    "INSERT INTO agent_tasks(agent_id,requirements_json,created_at,updated_at,start_request_id) VALUES(?,?,?,?,?)",
                arguments: [agent, try SQLiteRecordCoding.json([text]), now, now, requestID])
            let date = Date(timeIntervalSince1970: now)
            return AgentTaskRecord(
                id: "task_\(db.lastInsertedRowID)", agent: agent,
                requirements: [text], createdAt: date, updatedAt: date, startRequestID: requestID)
        }
    }
    public func end(agent: String, id: String, outcome: AgentTaskOutcome, requestID: String? = nil)
        throws
    {
        let (status, text) = outcome.values
        try AgentTaskRecord.validate(agent: agent, text: text, requestID: requestID)
        let key = try BusinessRecordID.number(id, kind: .task)
        try database.write { db in
            let now = Date().timeIntervalSince1970
            try db.execute(
                sql:
                    "UPDATE agent_tasks SET status=?,summary=?,reason=?,updated_at=?,finished_at=?,end_request_id=? WHERE id=? AND agent_id=? AND status='running'",
                arguments: [
                    status.rawValue, status == .completed ? text : nil, status == .completed ? nil : text, now, now,
                    requestID, key, agent,
                ])
            guard db.changesCount == 1 else { throw RecordStorageError.conflict }
        }
    }
    public func boundaries(agent: String, requestIDs: Set<String>) throws -> [AgentTaskRecord] {
        guard requestIDs.count <= 50 else { throw RecordStorageError.invalidRecord }
        guard !requestIDs.isEmpty else { return [] }
        let ids = Array(requestIDs)
        let slots = Array(repeating: "?", count: ids.count).joined(separator: ",")
        return try database.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM agent_tasks WHERE start_request_id IN (\(slots)) AND agent_id=?
                    UNION SELECT * FROM agent_tasks WHERE end_request_id IN (\(slots)) AND agent_id=?
                    ORDER BY id LIMIT 101
                    """, arguments: StatementArguments(ids + [agent] + ids + [agent]))
            guard rows.count <= 100 else { throw RecordStorageError.busy }
            return try rows.map(Self.record)
        }
    }
    public func active(agent: String) throws -> AgentTaskRecord? {
        try database.read { db in
            try Row.fetchOne(
                db, sql: "SELECT * FROM agent_tasks WHERE agent_id=? AND status='running'",
                arguments: [agent]
            ).map(Self.record)
        }
    }
    public func history(agent: String?, before: String?, limit: Int) throws -> [AgentTaskRecord] {
        guard (1...50).contains(limit) else { throw RecordStorageError.invalidRecord }
        let bound = try before.map { try BusinessRecordID.number($0, kind: .task) } ?? Int64.max
        return try database.read { db in
            var args: StatementArguments = [bound]
            var sql = "SELECT * FROM agent_tasks WHERE id<?"
            if let agent {
                sql += " AND agent_id=?"
                args += [agent]
            }
            args += [limit]
            return try Row.fetchAll(db, sql: sql + " ORDER BY id DESC LIMIT ?", arguments: args).map(Self.record)
        }
    }
    public func interruptActive(agent: String, reason: String) throws {
        try database.write { db in
            let now = Date().timeIntervalSince1970
            try db.execute(
                sql:
                    "UPDATE agent_tasks SET status='failed',reason=?,updated_at=?,finished_at=? WHERE agent_id=? AND status='running'",
                arguments: [reason, now, now, agent])
        }
    }
}
