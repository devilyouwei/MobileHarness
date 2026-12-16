import Foundation
internal import GRDB
import StorageCore
import StorageTasks

public final class SQLiteWriterExecutionRepository: WriterExecutionRepository {
    static let schemaSQL = """
        CREATE TABLE writer_request_scopes(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        request_message_id TEXT NOT NULL UNIQUE REFERENCES agent_messages(id) ON DELETE RESTRICT,
        selected_workspace_id INTEGER REFERENCES writer_workspaces(id) ON DELETE RESTRICT,
        user_input_json TEXT NOT NULL CHECK(json_valid(user_input_json)),
        run_state TEXT NOT NULL,
        completion_recorded INTEGER NOT NULL DEFAULT 0,
        retirement TEXT NOT NULL DEFAULT 'pending',
        request_revision INTEGER NOT NULL DEFAULT 0,
        runtime_failure_json TEXT,
        runtime_results_json TEXT NOT NULL DEFAULT '[]',
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL,
        completed_at REAL);
        CREATE UNIQUE INDEX single_writer_scope ON writer_request_scopes((1))
        WHERE retirement IN ('pending','failed');
        """

    public var storageScope: UUID { database.storageScope }
    let database: SQLiteDatabase
    init(database: SQLiteDatabase) { self.database = database }
    internal func recoverInFlight() throws { try database.write { try Self.recoverWriterExecutions($0) } }
}
