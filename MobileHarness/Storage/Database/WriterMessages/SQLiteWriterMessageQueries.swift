import Foundation
internal import GRDB
import StorageChat
import StorageCore
import StorageTasks

extension SQLiteWriterMessageRepository {
    static func records(_ row: Row, owner: Owner, db: Database) throws -> [WriterMessageRecord] {
        let key: Int64 = row["id"]
        let root: String = row["root_input_key"]
        let original =
            try Row.fetchOne(
                db, sql: "SELECT * FROM \(owner.table) WHERE \(owner.column)=? AND input_key=?",
                arguments: [owner.key, root]) ?? row
        let originalInput = try SQLiteRecordCoding.object(original["user_input_json"])
        let input = try SQLiteRecordCoding.object(row["user_input_json"])
        let response = try SQLiteRecordCoding.object(row["assistant_response_json"])
        let originalResponse = try SQLiteRecordCoding.object(original["assistant_response_json"])
        let originalMeta = try originalResponse["id"].flatMap { value -> String? in
            guard let id = value as? String else { return nil }
            return try SQLiteModelRequestLogRepository.generationMetadata(id, db: db)
        }
        let parameters = try SQLiteRecordCoding.object(originalMeta ?? "{}")
        var turn = WriterRecord(
            id: root, date: Date(timeIntervalSince1970: original["created_at"]),
            user: originalInput["text"] as? String ?? "", request: [], model: parameters["model"] as? String ?? "",
            maximumOutputTokens: parameters["maximumOutputTokens"] as? Int,
            temperature: parameters["temperature"] as? Double ?? 0)
        turn.historyOrder = UInt64(original["position"] as Int64)
        turn.awaitingModel = originalInput["awaitingModel"] as? Bool ?? false
        turn.executionError = originalInput["executionError"] as? String
        turn.state = WriterRecord.State(rawValue: original["state"]) ?? .interrupted
        let rounds = try String.fetchAll(
            db,
            sql:
                "SELECT \(owner.resultsColumn) FROM \(owner.table) WHERE \(owner.column)=? AND root_input_key=? ORDER BY position,id",
            arguments: [owner.key, root])
        turn.generationRounds = try rounds.flatMap {
            let entries = try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] ?? []
            return try entries.filter { $0["id"] != nil && $0["resultsJSON"] != nil }.map {
                try JSONDecoder().decode(ModelGenerationRound.self, from: Data(SQLiteRecordCoding.json($0).utf8))
            }
        }
        var result: [WriterMessageRecord] =
            originalInput.isEmpty
            ? []
            : [
                WriterMessageRecord(
                    clientID: root, inputID: root, role: "user", kind: "input", order: turn.historyOrder,
                    date: turn.date,
                    body: turn.user, state: "completed", detail: try JSONEncoder().encode(turn),
                    id: SQLiteRecordKey.id(.message, original["id"]))
            ]
        guard let invocation = response["id"] as? String else { return result }
        var request = WriterModelRequest(
            id: invocation, input: input["text"] as? String ?? turn.user, requestJSON: "[]",
            date: Date(timeIntervalSince1970: row["created_at"]))
        if let messages = input["messages"] {
            request.inputMessages = try JSONDecoder().decode(
                [WriterInputMessage].self,
                from: Data(SQLiteRecordCoding.json(messages).utf8))
        }
        request.historyOrder = UInt64(row["position"] as Int64)
        request.state = WriterRecord.State(rawValue: row["state"]) ?? .interrupted
        request.response = response["text"] as? String ?? ""
        request.producerMetadata = response["producerMetadata"] as? [String: String]
        request.toolCalls = try JSONDecoder().decode(
            [ModelToolCall].self, from: Data((row["tool_calls_json"] as String).utf8))
        request.decisionMetadata =
            try writerMessageDecision(row)
        if let meta = try SQLiteModelRequestLogRepository.generationMetadata(invocation, db: db) {
            let metadata = try SQLiteRecordCoding.object(meta)
            var encoded = try SQLiteRecordCoding.payload(JSONEncoder().encode(request))
            for (name, value) in metadata
            where SQLiteModelRequestLogRepository.generationKeys.contains(name)
                && !["request", "requestJSON", "requestParametersJSON", "responseEventsJSON"].contains(name)
            { encoded[name] = value }
            request = try JSONDecoder().decode(
                WriterModelRequest.self, from: Data(SQLiteRecordCoding.json(encoded).utf8))
        }
        if row["input_kind"] as String == "react" {
            result.append(
                WriterMessageRecord(
                    clientID: invocation, inputID: root, role: "user", kind: "observation", order: request.historyOrder,
                    date: request.date, body: request.input, state: "completed", detail: Data(),
                    id: SQLiteRecordKey.id(.message, key)))
        }
        result.append(
            WriterMessageRecord(
                clientID: invocation, inputID: root, role: "assistant", kind: "response", order: request.historyOrder,
                date: request.date, body: request.response, state: request.state.rawValue,
                detail: try JSONEncoder().encode(request),
                id: SQLiteRecordKey.id(.request, key)))
        return result
    }
    public func messagePage(ownerID id: String, after: Int64? = nil, limit: Int = 50) throws -> WriterMessagePage {
        guard (1...50).contains(limit) else { throw RecordStorageError.invalidRecord }
        return try database.read { db in
            let owner = try Self.owner(id, db: db)
            var position: Int64 = -1
            if let after {
                guard
                    let found = try Int64.fetchOne(
                        db, sql: "SELECT position FROM \(owner.table) WHERE id=? AND \(owner.column)=?",
                        arguments: [after, owner.key])
                else { throw RecordStorageError.missingRecord }
                position = found
            }
            let rows = try Row.fetchAll(
                db,
                sql:
                    "SELECT * FROM \(owner.table) WHERE \(owner.column)=? AND (position,id)>(?,?) ORDER BY position,id LIMIT ?",
                arguments: [owner.key, position, after ?? 0, limit + 1])
            let page = Array(rows.prefix(limit))
            return WriterMessagePage(
                records: try Self.uniqueRecords(page.flatMap { try Self.records($0, owner: owner, db: db) }),
                next: rows.count > limit ? page.last?["id"] : nil)
        }
    }
    static func uniqueRecords(_ values: [WriterMessageRecord]) -> [WriterMessageRecord] {
        var roots: Set<String> = []
        return values.filter { $0.kind != "input" || roots.insert($0.clientID).inserted }
    }
    public func messages(ownerID id: String, after: Int64? = nil, limit: Int = 50) throws -> [WriterMessageRecord] {
        try messagePage(ownerID: id, after: after, limit: limit).records
    }
    public func messageEvidence(_ id: String) throws -> [WriterMessageRecord] {
        try database.read { db in
            let (owner, row) = try Self.locate(SQLiteRecordCoding.key(id), db: db)
            return try Self.records(row, owner: owner, db: db)
        }
    }
    public func detailContext(_ id: String, toolCallIDs: [String]) throws -> WriterMessageDetailContext {
        let key = try SQLiteRecordCoding.key(id)
        return try database.read { db in
            let (owner, row) = try Self.locate(key, db: db)
            let position: Int64 = row["position"]
            let workspace: Int64? = row["workspace_id"]
            let preceding =
                try Int.fetchOne(
                    db,
                    sql:
                        "SELECT COUNT(*) FROM writer_messages WHERE \(workspace == nil ? "delegation_id=? AND workspace_id IS NULL" : "workspace_id=?") AND position>0 AND (position,id)<(?,?)",
                    arguments: [workspace ?? owner.key, position, key]) ?? 0
            guard !toolCallIDs.isEmpty else { return .init(ordinal: preceding + 1, toolSources: [:]) }
            let matches = try Row.fetchAll(
                db,
                sql: """
                    SELECT json_extract(c.value,'$.providerID') AS call_id, MIN(m.id) AS message_id
                    FROM writer_messages m, json_each(m.tool_calls_json) c
                    WHERE m.delegation_id=? AND (m.position,m.id)<(?,?)
                      AND json_extract(m.assistant_response_json,'$.id') IS NOT NULL
                      AND json_extract(c.value,'$.providerID') IN (SELECT value FROM json_each(?))
                    GROUP BY call_id HAVING COUNT(*)=1
                    """,
                arguments: [owner.key, position, key, try SQLiteRecordCoding.json(toolCallIDs)])
            let sources = Dictionary(
                uniqueKeysWithValues: matches.map {
                    ($0["call_id"] as String, SQLiteRecordKey.id(.request, $0["message_id"]))
                })
            return .init(ordinal: preceding + 1, toolSources: sources)
        }
    }
    public func historyOwnerForMessage(_ id: String) throws -> String {
        try database.read { try Self.locate(SQLiteRecordCoding.key(id), db: $0).0.id }
    }
    public func historyOwnerForInput(_ input: String) throws -> String? {
        try database.read { db in
            let owners = try Int64.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT delegation_id FROM writer_messages
                    WHERE root_input_key=? AND delegation_id IS NOT NULL LIMIT 2
                    """, arguments: [input])
            guard owners.count <= 1 else { throw RecordStorageError.conflict }
            return owners.first.map { Owner(key: $0, request: true).id }
        }
    }
    public func inputRows(_ input: String, ownerID id: String) throws -> [WriterMessageRecord] {
        try database.read { db in
            let owner = try Self.owner(id, db: db)
            return try Row.fetchAll(
                db,
                sql: "SELECT * FROM \(owner.table) WHERE \(owner.column)=? AND root_input_key=? ORDER BY position,id",
                arguments: [owner.key, input]
            ).flatMap { try Self.records($0, owner: owner, db: db) }
        }
    }
    public func unfinishedUserMessages(ownerID id: String) throws -> [WriterMessageRecord] {
        try database.read { db in
            let owner = try Self.owner(id, db: db)
            return try Row.fetchAll(
                db,
                sql:
                    "SELECT * FROM \(owner.table) WHERE \(owner.column)=? AND assistant_response_json='{}' ORDER BY position,id",
                arguments: [owner.key]
            ).flatMap { try Self.records($0, owner: owner, db: db) }
        }
    }
    public func callingRequest(execution: String, callID: String) throws -> String {
        try database.read { db in
            guard
                let key = try Int64.fetchOne(
                    db,
                    sql: """
                        SELECT m.id FROM writer_messages m
                        WHERE m.request_message_id=? AND json_extract(m.assistant_response_json,'$.id') IS NOT NULL
                          AND EXISTS (SELECT 1 FROM json_each(m.tool_calls_json) c
                                      WHERE json_extract(c.value,'$.providerID')=?)
                        ORDER BY m.position DESC, m.id DESC LIMIT 1
                        """, arguments: [execution, callID])
            else { throw RecordStorageError.missingRecord }
            return SQLiteRecordKey.id(.request, key)
        }
    }

    public func inbox(before: (Double, String)?, limit: Int) throws -> [WriterInboxRecord] {
        guard (1...50).contains(limit) else { throw RecordStorageError.invalidRecord }
        return try database.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT a.id, a.sender_agent_id, a.created_at, s.id AS execution,
                           COALESCE(json_extract(a.payload_json,'$.text'),json_extract(s.user_input_json,'$.text'),'') AS body
                    FROM agent_messages a
                    LEFT JOIN writer_request_scopes s ON s.request_message_id=COALESCE(a.reply_to_id,a.id)
                    WHERE a.receiver_agent_id='writer' AND a.contract='agent.task.v1'
                      AND (a.created_at,a.id)<(?,?)
                    ORDER BY a.created_at DESC,a.id DESC LIMIT ?
                    """, arguments: [before?.0 ?? Double.greatestFiniteMagnitude, before?.1 ?? "", limit]
            ).map {
                WriterInboxRecord(
                    id: $0["id"], sender: $0["sender_agent_id"], text: $0["body"],
                    created: $0["created_at"], execution: $0["execution"])
            }
        }
    }

    /// A management turn can finish while the workspace is selected. Rejected edit attempts remain diagnostic.
    private static let managementFilter = """
        (CASE WHEN json_extract(m.assistant_response_json,'$.producerMetadata.controlDomain') LIKE 'ready:%'
              THEN NOT EXISTS (SELECT 1 FROM json_each(m.tool_calls_json) c
                               WHERE json_extract(c.value,'$.name') NOT IN ('send','workspace.close'))
              ELSE m.workspace_id IS NULL END)
        """

    /// The opening call fixes both workspace and execution. A runtime failure can lack a closing call.
    static let taskBlocks = taskBlockSource + " AND first.workspace_id=:workspace"
    static let taskBlockSource = """
        SELECT t.*, first.delegation_id AS execution, first.id AS first_id,
               COALESCE(last.id,9223372036854775807) AS last_id,
               json_extract(s.user_input_json,'$.text') AS original
        FROM writer_messages first
        JOIN agent_tasks t ON t.agent_id='writer' AND t.start_request_id='request_'||first.id
        JOIN writer_request_scopes s ON s.id=first.delegation_id
        LEFT JOIN writer_messages last ON last.id=CAST(substr(t.end_request_id,9) AS INTEGER)
            AND last.delegation_id=first.delegation_id AND last.workspace_id=first.workspace_id
        WHERE first.position>0
          AND (t.end_request_id IS NULL OR last.id IS NOT NULL)
        """

    public func edits(workspace: String, query: String, before: (Double, Int64)?, limit: Int) throws
        -> [WriterEditRecord]
    {
        guard (1...50).contains(limit), query.utf8.count <= 1024 else { throw RecordStorageError.invalidRecord }
        return try database.read { db in
            let owner = try Self.owner(workspace, db: db)
            guard !owner.request else { throw RecordStorageError.invalidID }
            let rows = try Row.fetchAll(
                db,
                sql: """
                    WITH blocks AS (\(Self.taskBlocks))
                    SELECT b.*, (SELECT COUNT(*) FROM writer_messages m WHERE m.delegation_id=b.execution
                        AND m.workspace_id=:workspace AND m.id BETWEEN b.first_id AND b.last_id
                        AND m.position>0 AND json_extract(m.assistant_response_json,'$.id') IS NOT NULL) AS message_count
                    FROM blocks b
                    WHERE (COALESCE(finished_at,:active),id)<(:time,:scope)
                      AND (:query='' OR instr(lower(original),lower(:query))>0
                           OR instr(lower('task_'||id),lower(:query))>0
                           OR instr(lower(COALESCE(summary,reason)),lower(:query))>0
                           OR EXISTS (SELECT 1 FROM json_each(requirements_json) WHERE instr(lower(value),lower(:query))>0)
                           OR EXISTS (SELECT 1 FROM writer_messages m WHERE m.delegation_id=b.execution
                               AND m.workspace_id=:workspace AND m.id BETWEEN b.first_id AND b.last_id
                               AND m.position>0 AND json_extract(m.assistant_response_json,'$.id') IS NOT NULL
                               AND (instr(lower(json_extract(m.user_input_json,'$.text')),lower(:query))>0
                                 OR instr(lower(json_extract(m.assistant_response_json,'$.text')),lower(:query))>0
                                 OR instr(lower(m.target_path),lower(:query))>0)))
                    ORDER BY COALESCE(finished_at,:active) DESC, id DESC LIMIT :limit
                    """,
                arguments: [
                    "workspace": owner.key, "active": Double.greatestFiniteMagnitude,
                    "time": before?.0 ?? Double.greatestFiniteMagnitude, "scope": before?.1 ?? Int64.max,
                    "query": query, "limit": limit,
                ])
            return try rows.map { row in
                WriterEditRecord(
                    scope: row["id"], input: row["original"],
                    task: try SQLiteAgentTaskRepository.record(row), messageCount: row["message_count"])
            }
        }
    }

    public func editPreviews(workspace: String, scope: Int64, after: UInt64, limit: Int) throws
        -> [WriterMessagePreview]
    {
        try readPreviews(ownerID: workspace, after: after, before: nil, limit: limit, offset: 0, scope: scope)
    }

    private static func previewSQL(owner: Owner, filter: String, comparison: String = ">", descending: Bool = false)
        -> String
    {
        let order = descending ? "DESC" : "ASC"
        return
            "SELECT m.id,m.input_key,m.root_input_key,m.position,m.request_message_id,m.created_at,m.state,m.input_kind,substr(json_extract(m.user_input_json,'$.text'),1,240) AS input_text,substr(json_extract(m.assistant_response_json,'$.text'),1,240) AS response_text,json_extract(m.assistant_response_json,'$.id') AS invocation,(SELECT COALESCE(json_group_array(json_object('id',json_extract(c.value,'$.id'),'providerID',json_extract(c.value,'$.providerID'),'name',json_extract(c.value,'$.name'),'argumentsJSON',substr(CASE WHEN json_valid(json_extract(c.value,'$.argumentsJSON')) THEN (SELECT json_group_object(a.key,substr(CAST(a.value AS TEXT),1,512)) FROM json_each(json_extract(c.value,'$.argumentsJSON')) a WHERE a.key IN ('command','path','title','description','text','reason','agent_id','workspaceID')) ELSE '{}' END,1),'state',json_extract(c.value,'$.state'))),'[]') FROM json_each(m.tool_calls_json) c) AS tool_calls_json,json_extract(m.assistant_response_json,'$.producerMetadata') AS producer_metadata FROM \(owner.table) m WHERE m.\(owner.column)=? AND json_extract(m.assistant_response_json,'$.id') IS NOT NULL AND \(filter) AND m.position>0 AND m.position\(comparison)? ORDER BY m.position \(order),m.id \(order) LIMIT ? OFFSET ?"
    }
    public func previews(
        ownerID id: String, after: UInt64 = 0, limit: Int = HistoryPaging.pageSize,
        offset: Int = 0
    ) throws -> [WriterMessagePreview] {
        try readPreviews(ownerID: id, after: after, before: nil, limit: limit, offset: offset)
    }
    public func previews(ownerID id: String, before: UInt64?, limit: Int) throws -> [WriterMessagePreview] {
        try readPreviews(ownerID: id, after: nil, before: before, limit: limit, offset: 0)
    }
    private func readPreviews(
        ownerID id: String, after: UInt64?, before: UInt64?, limit: Int, offset: Int, scope: Int64? = nil
    ) throws -> [WriterMessagePreview] {
        let bound = after ?? before ?? UInt64(Int64.max)
        guard bound <= Int64.max, (1...50).contains(limit), offset >= 0 else { throw RecordStorageError.invalidRecord }
        let descending = after == nil
        let comparison = descending ? (before == nil ? "<=" : "<") : ">"
        let ordinalComparison = descending ? comparison : "<="
        return try database.read { db in
            var owner = try Self.owner(id, db: db)
            var filter = owner.preflight ? Self.managementFilter : "1"
            if let scope {
                guard !owner.request,
                    let block = try Row.fetchOne(
                        db,
                        sql: """
                            WITH blocks AS (\(Self.taskBlocks)) SELECT * FROM blocks WHERE id=:task
                            """, arguments: ["workspace": owner.key, "task": scope])
                else { throw RecordStorageError.missingRecord }
                let first: Int64 = block["first_id"]
                let last: Int64 = block["last_id"]
                filter = "m.workspace_id=\(owner.key) AND m.id BETWEEN \(first) AND \(last)"
                owner = Owner(key: block["execution"], request: true)
            }
            let args = StatementArguments(
                [owner.key, Int64(bound)] + [Int64(limit), Int64(offset)])
            let preceding =
                try Int.fetchOne(
                    db,
                    sql:
                        "SELECT COUNT(*) FROM \(owner.table) m WHERE m.\(owner.column)=? AND json_extract(m.assistant_response_json,'$.id') IS NOT NULL AND \(filter) AND m.position>0 AND m.position\(ordinalComparison)?",
                    arguments: StatementArguments([owner.key, Int64(bound)])) ?? 0
            return try Row.fetchAll(
                db, sql: Self.previewSQL(owner: owner, filter: filter, comparison: comparison, descending: descending),
                arguments: args
            )
            .enumerated().map { index, row in
                let invocation: String? = row["invocation"]
                var value = WriterMessagePreview(
                    id: SQLiteRecordKey.id(invocation == nil ? .message : .request, row["id"]),
                    clientID: invocation ?? row["input_key"], inputID: row["root_input_key"],
                    input: row["input_text"] as String? ?? "", response: row["response_text"] as String? ?? "",
                    date: Date(timeIntervalSince1970: row["created_at"]),
                    position: UInt64(row["position"] as Int64), state: row["state"],
                    isObservation: row["input_kind"] as String == "react",
                    isInput: invocation == nil)
                value.ordinal = descending ? preceding - index : preceding + offset + index + 1
                let calls = try JSONDecoder().decode(
                    [ModelToolCall].self, from: Data((row["tool_calls_json"] as String).utf8))
                value.toolCalls = calls.map {
                    .init(name: $0.name, argumentsJSON: $0.argumentsJSON, state: $0.state.rawValue)
                }
                if let metadata: String = row["producer_metadata"] {
                    value.metadata = try JSONDecoder().decode([String: String].self, from: Data(metadata.utf8))
                }
                value.metadata["delegateID"] = row["request_message_id"]
                if calls.contains(where: { $0.state == .received }) { value.metadata["toolsPending"] = "true" }
                return value
            }
        }
    }

    public func timelineCount(ownerID id: String) throws -> Int {
        try database.read { db in
            let owner = try Self.owner(id, db: db)
            let sql = Self.previewSQL(owner: owner, filter: owner.preflight ? Self.managementFilter : "1")
            return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM (\(sql))", arguments: [owner.key, -1, Int64.max, 0])
                ?? 0
        }
    }
    public func latestPreviews(ownerID id: String, limit: Int = 10) throws -> [WriterMessagePreview] {
        try previews(ownerID: id, limit: limit, offset: max(0, try timelineCount(ownerID: id) - limit))
    }

}
