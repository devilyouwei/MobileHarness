import Foundation
internal import GRDB
import StorageCore
import StorageTasks

extension SQLiteWriterExecutionRepository {
    static func requestStatus(_ id: String, db: Database) throws -> String? {
        guard
            let row = try Row.fetchOne(
                db,
                sql:
                    "SELECT task_state FROM writer_executions WHERE request_message_id=?",
                arguments: [id])
        else {
            guard let message = try AgentMessageRow.fetchOne(db, key: id),
                message.receiverAgentID == "writer",
                message.contract == "agent.task.v1",
                message.consumedAt == nil
            else { return nil }
            return "requested"
        }
        let state: String = row["task_state"]
        return state == "cancelling" ? "running" : state
    }

    public func requestStatus(_ delegateID: String, agent: String) async throws -> String? {
        guard agent == "writer" else { throw RecordStorageError.invalidRecord }
        return try database.read { try Self.requestStatus(delegateID, db: $0) }
    }
    static func requestView(_ id: String, db: Database) throws -> WriterRequestRecord {
        guard let request = try AgentMessageRow.fetchOne(db, key: id) else { throw RecordStorageError.missingRecord }
        let entry = try Self.entry(id, db: db)
        let original = try SQLiteRecordCoding.object(entry["user_input_json"])
        guard let input = original["text"] as? String, let sourceAgent = original["source_agent"] as? String else {
            throw RecordStorageError.invalidRecord
        }
        let goal: String = entry["request_goal"]
        let status = try requestStatus(id, db: db) ?? "interrupted"
        let recordedCancellation = try String.fetchOne(
            db,
            sql: """
                SELECT COALESCE(json_extract(value,'$.cancellationReason'),json_extract(value,'$.reason'))
                FROM writer_executions, json_each(runtime_results_json)
                WHERE request_message_id=?
                  AND (json_extract(value,'$.kind')='cancellation' OR json_extract(value,'$.cancellationReason') IS NOT NULL)
                ORDER BY json_each.key DESC LIMIT 1
                """, arguments: [id])
        let cancelled = recordedCancellation
        let failure: String? = entry["failure_json"]
        let finished = (entry["completed_at"] as Double?).map { Date(timeIntervalSince1970: $0) }
        var value = WriterRequestRecord(
            workspaceID: (entry["selected_workspace_id"] as Int64?).map { "workspace_\($0)" } ?? "", delegateID: id,
            goal: goal,
            input: input,
            status: status, cancellationReason: cancelled, createdAt: Date(timeIntervalSince1970: entry["created_at"]),
            failure: failure,
            finishedAt: ["completed", "failed", "cancelled", "interrupted"].contains(status)
                ? finished : nil)
        value.messageID = UInt64(entry["id"] as Int64)
        value.sourceAgent = sourceAgent
        value.sourceContext = original["source_context"] as? String
        value.result = entry["result_json"]
        value.taskState = entry["task_state"]
        value.retirement = entry["retirement"]
        value.waiting = entry["pending_question_json"]
        return value
    }
    public func delegationCount() async throws -> Int {
        try database.read {
            try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM writer_executions") ?? 0
        }
    }
    public func delegations(before: UInt64?, limit: Int) async throws -> [WriterRequestRecord] {
        guard (1...50).contains(limit), before.map({ $0 <= Int64.max }) ?? true else {
            throw RecordStorageError.invalidRecord
        }
        return try database.read { db in
            try String.fetchAll(
                db,
                sql:
                    "SELECT request_message_id FROM writer_executions WHERE id<? ORDER BY id DESC LIMIT ?",
                arguments: [before.map(Int64.init) ?? Int64.max, limit]
            ).map { try Self.requestView($0, db: db) }
        }
    }
    public func request(_ delegateID: String, agent: String) async throws -> WriterRequestRecord {
        guard agent == "writer" else { throw RecordStorageError.invalidRecord }
        return try database.read { try Self.requestView(delegateID, db: $0) }
    }
    public func requests(_ id: String, agent: String) async throws -> [WriterRequestRecord] {
        guard agent == "writer" else { throw RecordStorageError.invalidRecord }
        return try database.read { db in
            try String.fetchAll(
                db,
                sql:
                    "SELECT request_message_id FROM writer_executions WHERE selected_workspace_id=?",
                arguments: [try BusinessRecordID.number(id, kind: .workspace)]
            ).map { try Self.requestView($0, db: db) }.sorted { $0.createdAt < $1.createdAt }
        }
    }
    public func workspaceHistory(workspaceID: String, excluding delegateID: String, limit: Int, editTools: [String])
        async throws -> [WriterWorkspaceHistoryRecord]
    {
        guard (1...50).contains(limit), editTools.count <= 64 else { throw RecordStorageError.invalidRecord }
        let workspace = try BusinessRecordID.number(workspaceID, kind: .workspace)
        return try database.read { db in
            let ids = try String.fetchAll(
                db,
                sql: """
                    SELECT request_message_id FROM writer_executions
                    WHERE request_message_id != ?
                      AND id IN (SELECT delegation_id FROM writer_messages WHERE workspace_id=?)
                    ORDER BY id DESC LIMIT ?
                    """, arguments: [delegateID, workspace, limit * 2])
            var records: [WriterWorkspaceHistoryRecord] = []
            for id in ids {
                let request = try Self.requestView(id, db: db)
                guard ["completed", "failed", "cancelled", "interrupted"].contains(request.status) else { continue }
                let key: Int64 = try Self.entry(id, db: db)["id"]
                let marks = editTools.map { _ in "?" }.joined(separator: ",")
                let edits =
                    try Int.fetchOne(
                        db,
                        sql: """
                            SELECT COUNT(*) FROM writer_messages m, json_each(m.tool_calls_json) j
                            WHERE m.delegation_id=? AND m.workspace_id=?
                              AND json_extract(j.value,'$.state')='completed'
                              AND json_extract(j.value,'$.name') IN (\(marks))
                              AND NOT (json_extract(j.value,'$.name')='replace' AND trim(COALESCE(json_extract(j.value,'$.output'),''))='[]')
                              AND CASE WHEN json_valid(json_extract(j.value,'$.output')) THEN
                                COALESCE(json_array_length(json_extract(j.value,'$.output'),'$.changedRanges'),-1) != 0
                                ELSE 1 END
                            """, arguments: StatementArguments([key, workspace] + editTools)) ?? 0
                let evidence =
                    request.status == "failed" ? try Self.lastRepairEvidence(db, key: key, workspace: workspace) : nil
                records.append(.init(request: request, editCalls: edits, repairEvidence: evidence))
                if records.count == limit { break }
            }
            return records.reversed()
        }
    }
    /// Only host refusal messages or observed render errors in the same workspace qualify.
    private static func lastRepairEvidence(_ db: Database, key: Int64, workspace: Int64) throws -> String? {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT json_extract(j.value,'$.name') AS name, json_extract(j.value,'$.error') AS error,
                       substr(json_extract(j.value,'$.output'),1,8192) AS output
                FROM writer_messages m, json_each(m.tool_calls_json) j
                WHERE m.delegation_id=? AND m.workspace_id=? AND
                  (json_extract(j.value,'$.error') LIKE 'editCycle:%' OR json_extract(j.value,'$.name')='render')
                ORDER BY m.id DESC, CAST(j.key AS INTEGER) DESC LIMIT 8
                """, arguments: [key, workspace])
        var diagnostics: String?
        var refusal: String?
        var sawRender = false
        for row in rows {
            if refusal == nil, let error: String = row["error"], error.hasPrefix("editCycle:") {
                refusal = String(error.prefix(300))
            }
            guard !sawRender, row["name"] as String == "render" else { continue }
            sawRender = true
            guard let output: String = row["output"],
                let end = output.lastIndex(of: "}"),
                let facts = (try? JSONSerialization.jsonObject(with: Data(output[...end].utf8))) as? [String: String],
                facts["status"] == "errors", let error = facts["diagnostics"], !error.isEmpty
            else { continue }
            diagnostics = "render: " + String(error.prefix(240))
        }
        let evidence = [diagnostics, refusal].compactMap { $0 }
        return evidence.isEmpty ? nil : evidence.joined(separator: "\n")
    }

    public func completeRequest(
        _ delegateID: String, eventID: String, result: Data, status: String, failure: String?,
        cancellationReason: String?
    ) async throws {
        guard ["completed", "failed", "cancelled", "interrupted"].contains(status),
            cancellationReason.map({ status == "cancelled" && !$0.isEmpty && $0.utf8.count <= 4096 }) ?? true
        else { throw RecordStorageError.invalidRecord }
        try database.write { db in
            let entry = try Self.entry(delegateID, db: db)
            let key: Int64 = entry["id"]
            // A delegation completes once; a restart-interrupted delegation has not yet recorded its completion.
            let state: String = entry["task_state"]
            guard
                ["running", "cancelling"].contains(state)
                    || (state == "interrupted" && (entry["completion_recorded"] as Int64) == 0)
            else { throw RecordStorageError.conflict }
            var completion = [
                "kind": "completion", "state": status, "eventID": eventID, "failure": failure ?? "",
            ]
            completion["cancellationReason"] = cancellationReason
            let marker = try SQLiteRecordCoding.json(completion)
            let now = Date().timeIntervalSince1970
            try db.execute(
                sql:
                    "UPDATE writer_executions SET runtime_results_json=json_insert(runtime_results_json,'$[#]',json(?)),task_state=?,completion_recorded=1,result_json=?,pending_question_id=NULL,pending_question_json=NULL,failure_json=?,completed_at=?,updated_at=?,request_revision=request_revision+1 WHERE id=?",
                arguments: [
                    marker, status, String(decoding: result, as: UTF8.self),
                    try failure.map { try SQLiteRecordCoding.json(["message": $0]) }, now, now, key,
                ])
        }
    }
    public func retireRequest(_ delegateID: String, failure: String?) async throws {
        try database.write { db in
            _ = try Self.entry(delegateID, db: db)
            try db.execute(
                sql:
                    "UPDATE writer_executions SET retirement=?,failure_json=CASE WHEN ? THEN failure_json ELSE ? END,updated_at=?,request_revision=request_revision+1 WHERE request_message_id=? AND completion_recorded=1 AND retirement!='done'",
                arguments: [
                    failure == nil ? "done" : "failed", failure == nil,
                    try failure.map { try SQLiteRecordCoding.json(["message": $0, "stage": "cleanup"]) },
                    Date().timeIntervalSince1970, delegateID,
                ])
        }
    }
}
