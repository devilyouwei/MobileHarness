import Foundation
internal import GRDB

enum SQLiteSchema {
    static let currentVersion = 20_261_220
    private static let interruptionMarkerLegacyVersion = 20_261_123
    static let statements = [
        AgentMessageRow.schemaSQL, AgentMessageRow.evidenceSchemaSQL, AssistantConversationRow.schemaSQL,
        SQLiteAgentTaskRepository.schemaSQL,
        WriterWorkspaceRow.schemaSQL, AssistantMessageRow.schemaSQL, SQLiteWriterExecutionRepository.schemaSQL,
        WriterMessageRow.schemaSQL,
        ModelRequestLogRow.schemaSQL, WorkspaceFileRow.schemaSQL, MediaFileRow.schemaSQL, DeviceRow.schemaSQL,
        ListeningDialogRow.schemaSQL,
    ]
    private static func removeMediaOwnership(_ db: Database) throws {
        guard try db.tableExists("media_files"),
            try db.columns(in: "media_files").contains(where: { $0.name == "session_id" })
        else { return }
        try db.execute(
            sql: """
                DROP INDEX IF EXISTS media_owner;
                ALTER TABLE media_files DROP COLUMN source;
                ALTER TABLE media_files DROP COLUMN session_id;
                ALTER TABLE media_files DROP COLUMN input_id;
                """)
    }

    static func prepare(_ pool: DatabasePool, resetWriterFilesAt: URL? = nil) throws {
        let installed = try pool.read { try Int.fetchOne($0, sql: "PRAGMA user_version") ?? 0 }
        if installed == currentVersion { return }
        if installed == 20_261_219 {
            try pool.write { db in
                try removeMediaOwnership(db)
                try db.execute(sql: "PRAGMA user_version = \(currentVersion)")
            }
            return
        }
        if (20_261_215...20_261_217).contains(installed) {
            let reason = installed == 20_261_215 ? "failure_reason" : "reason"
            let requests = installed == 20_261_217 ? "start_request_id,end_request_id" : "NULL,NULL"
            try pool.write { db in
                try removeMediaOwnership(db)
                // Resolve multiple live sessions deterministically without deleting their history.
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
                        UPDATE previous_agent_tasks SET status='failed', \(reason)='Superseded during owner migration',
                            finished_at=strftime('%s','now'), updated_at=strftime('%s','now')
                        WHERE id IN (
                            SELECT id FROM (
                                SELECT id, row_number() OVER (
                                    PARTITION BY agent_id ORDER BY updated_at DESC,id DESC
                                ) AS position FROM previous_agent_tasks WHERE status='running'
                            ) WHERE position>1
                        );
                        INSERT INTO agent_tasks(id,agent_id,requirements_json,status,summary,reason,
                                                start_request_id,end_request_id,created_at,updated_at,finished_at)
                        SELECT id,agent_id,requirements_json,status,summary,\(reason),\(requests),created_at,updated_at,finished_at
                        FROM previous_agent_tasks;
                        DROP TABLE previous_agent_tasks;
                        PRAGMA user_version = \(currentVersion);
                        """)
            }
            return
        }
        if installed == 20_261_210 || installed == interruptionMarkerLegacyVersion {
            try pool.write { db in
                try removeMediaOwnership(db)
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
