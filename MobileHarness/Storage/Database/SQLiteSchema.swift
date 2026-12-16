import Foundation
internal import GRDB

enum SQLiteSchema {
    static let currentVersion = 20_261_217
    private static let interruptionMarkerLegacyVersion = 20_261_123
    static let statements = [
        AgentMessageRow.schemaSQL, AgentMessageRow.evidenceSchemaSQL, AssistantConversationRow.schemaSQL,
        SQLiteAgentTaskRepository.schemaSQL,
        WriterWorkspaceRow.schemaSQL, AssistantMessageRow.schemaSQL, SQLiteWriterExecutionRepository.schemaSQL,
        WriterMessageRow.schemaSQL,
        ModelRequestLogRow.schemaSQL, WorkspaceFileRow.schemaSQL, MediaFileRow.schemaSQL, DeviceRow.schemaSQL,
        ListeningDialogRow.schemaSQL,
    ]
    static func prepare(_ pool: DatabasePool, resetWriterFilesAt: URL? = nil) throws {
        let installed = try pool.read { try Int.fetchOne($0, sql: "PRAGMA user_version") ?? 0 }
        if installed == currentVersion { return }
        if installed == 20_261_215 || installed == 20_261_216 {
            let reason = installed == 20_261_215 ? "failure_reason" : "reason"
            try pool.write { db in
                // Retain previously recorded tasks without inventing request associations.
                try db.execute(
                    sql: """
                        DROP INDEX active_agent_task;
                        DROP INDEX agent_task_history;
                        DROP INDEX IF EXISTS agent_task_opening;
                        DROP INDEX IF EXISTS agent_task_closing;
                        ALTER TABLE agent_tasks RENAME TO previous_agent_tasks;
                        """)
                try db.execute(sql: SQLiteAgentTaskRepository.schemaSQL)
                try db.execute(
                    sql: """
                        INSERT INTO agent_tasks(id,agent_id,session_id,requirements_json,status,summary,reason,created_at,updated_at,finished_at)
                        SELECT id,agent_id,session_id,requirements_json,status,summary,\(reason),created_at,updated_at,finished_at
                        FROM previous_agent_tasks;
                        DROP TABLE previous_agent_tasks;
                        PRAGMA user_version = \(currentVersion);
                        """)
            }
            return
        }
        if installed == 20_261_210 || installed == interruptionMarkerLegacyVersion {
            try pool.write { db in
                if installed == interruptionMarkerLegacyVersion {
                    try SQLiteAssistantMessageRepository.removeLegacyInterruptionMarkers(in: db)
                }
                // Preserve messages, workspace references and file ownership. Drop task results only.
                try db.execute(
                    sql: """
                        DROP INDEX assistant_message_task;
                        ALTER TABLE assistant_messages DROP COLUMN task_id;
                        DROP TABLE assistant_tasks;
                        ALTER TABLE writer_executions RENAME TO writer_request_scopes;
                        ALTER TABLE writer_request_scopes RENAME COLUMN task_state TO run_state;
                        ALTER TABLE writer_request_scopes RENAME COLUMN failure_json TO runtime_failure_json;
                        ALTER TABLE writer_request_scopes DROP COLUMN pending_question_id;
                        ALTER TABLE writer_request_scopes DROP COLUMN pending_question_json;
                        ALTER TABLE writer_request_scopes DROP COLUMN result_json;
                        ALTER TABLE writer_request_scopes DROP COLUMN request_goal;
                        DROP INDEX single_writer_execution;
                        CREATE UNIQUE INDEX single_writer_scope ON writer_request_scopes((1))
                          WHERE retirement IN ('pending','failed');
                        """)
                try db.execute(sql: SQLiteAgentTaskRepository.schemaSQL)
                try db.execute(sql: "PRAGMA user_version = \(currentVersion)")
            }
            return
        }
        // Unrecognized versions use the existing reset path.
        if let root = resetWriterFilesAt {
            guard root.isFileURL else { throw CocoaError(.fileReadInvalidFileName) }
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        }
        try pool.erase()
        try pool.write { db in
            for statement in statements { try db.execute(sql: statement) }
            try db.execute(
                sql:
                    "CREATE INDEX IF NOT EXISTS assistant_input_batch ON assistant_messages(json_extract(user_input_json, '$.coordination.batchID'))"
            )
            try db.execute(sql: "PRAGMA user_version = \(currentVersion)")
        }
    }
}
