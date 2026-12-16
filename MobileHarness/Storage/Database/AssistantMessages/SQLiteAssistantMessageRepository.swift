import Foundation
internal import GRDB
import StorageChat
import StorageCore

public final class SQLiteAssistantMessageRepository: AssistantMessageRepository {
    public var storageScope: UUID { database.storageScope }
    let database: SQLiteDatabase
    init(database: SQLiteDatabase) { self.database = database }
    struct Owner {
        let key: Int64
        var table: String { "assistant_messages" }
        var column: String { "conversation_id" }
        var resultsColumn: String { "action_results_json" }
        var id: String { "dialog_\(key)" }
    }
    static func owner(_ id: String, db: Database) throws -> Owner {
        let key = try BusinessRecordID.number(id, kind: .dialog)
        guard
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM assistant_conversations WHERE id=?", arguments: [key]) == 1
        else { throw RecordStorageError.missingRecord }
        return Owner(key: key)
    }
    static func locate(_ key: Int64, db: Database) throws -> (Owner, Row) {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM assistant_messages WHERE id=?", arguments: [key]),
            let owner: Int64 = row["conversation_id"]
        else { throw RecordStorageError.missingRecord }
        return (Owner(key: owner), row)
    }
    internal func recoverInFlight() throws { try database.write { try Self.recoverAssistantMessages($0) } }
}

extension SQLiteAssistantMessageRepository {
    static func saveAssistantDetails(_ decision: [String: Any], message: Int64, db: Database) throws {
        if !decision.isEmpty {
            var selection = decision
            let catalog = try SQLiteRecordCoding.object(selection.removeValue(forKey: "catalogJSON") as? String ?? "{}")
            try db.execute(
                sql:
                    "UPDATE assistant_messages SET decision_json=?,action_catalog_json=?,tool_catalog_json=? WHERE id=?",
                arguments: [
                    try SQLiteRecordCoding.json(selection),
                    try SQLiteRecordCoding.json(catalog["actions"] ?? []),
                    try SQLiteRecordCoding.json(catalog["tools"] ?? []), message,
                ])
        }
    }
    static func recoverAssistantMessages(_ db: Database) throws {
        try db.execute(
            sql:
                "UPDATE assistant_messages SET state='interrupted',completed_at=?,updated_at=? WHERE state='generating'",
            arguments: [Date().timeIntervalSince1970, Date().timeIntervalSince1970])
    }

    static func associateAssistantMessage(_ message: Int64, input: String, db: Database) throws {
        try db.execute(
            sql:
                "UPDATE assistant_messages SET source_agent_message_id=(SELECT id FROM agent_messages WHERE id=? AND receiver_agent_id='assistant'),input_kind=CASE WHEN EXISTS(SELECT 1 FROM agent_messages WHERE id=? AND receiver_agent_id='assistant') THEN 'agent' ELSE input_kind END WHERE id=?",
            arguments: [input, input, message])
    }
    static func saveAssistantRoundResult(_ result: [String: Any], conversation: Int64, invocation: String, db: Database)
        throws
    {
        let encoded = try SQLiteRecordCoding.json([result])
        try db.execute(
            sql:
                "UPDATE assistant_messages SET action_results_json=? WHERE conversation_id=? AND json_extract(assistant_response_json,'$.id')=?",
            arguments: [encoded, conversation, invocation])
    }

    static func assistantMessageDecision(_ row: Row) throws -> AssistantDecisionMetadata? {
        var selection = try SQLiteRecordCoding.object(row["decision_json"])
        selection["catalogJSON"] = try SQLiteRecordCoding.json([
            "actions": JSONSerialization.jsonObject(with: Data((row["action_catalog_json"] as String).utf8)),
            "tools": JSONSerialization.jsonObject(with: Data((row["tool_catalog_json"] as String).utf8)),
        ])
        if selection["mode"] != nil {
            return try JSONDecoder().decode(
                AssistantDecisionMetadata.self, from: Data(SQLiteRecordCoding.json(selection).utf8))
        }
        return nil
    }

}

extension SQLiteAssistantMessageRepository {
    @discardableResult public func save(
        dialog id: String, revision: UInt64, messages: [AssistantMessageRecord]
    ) throws -> [AssistantMessageReference] {
        guard revision <= Int64.max else { throw RecordStorageError.invalidRecord }
        return try database.write { db in
            let owner = try Self.owner(id, db: db)
            let references = try messages.map { try Self.saveMessage($0, owner: owner, db: db) }
            try db.execute(
                sql: "UPDATE assistant_conversations SET revision=MAX(revision+1,?) WHERE id=?",
                arguments: [Int64(revision), owner.key])
            return references
        }
    }
}
