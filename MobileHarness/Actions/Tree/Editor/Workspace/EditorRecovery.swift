import Foundation
import FunctionContracts
import StorageCore
import StorageFiles

/// Recover uncommitted window text separately from the authoritative workspace.
enum EditorRecovery {
    private static let maximumBytes = 8 * 1024 * 1024
    private static func key(_ id: WorkspaceID) -> String { "editor-recovery/" + id.rawValue + ".json" }

    static func load(id: WorkspaceID, disk: DiskFileStore) async throws -> [EditorSaveRequest.Change] {
        guard let data = try await disk.read(key(id), maximumBytes: maximumBytes) else { return [] }
        return try JSONDecoder().decode([EditorSaveRequest.Change].self, from: data)
    }

    static func store(_ changes: [EditorSaveRequest.Change], id: WorkspaceID, disk: DiskFileStore) async throws {
        if changes.isEmpty {
            try await disk.remove(key(id))
            return
        }
        let data = try JSONEncoder().encode(changes)
        guard data.count <= maximumBytes else { throw ArtifactWorkspaceError.recoveryCapacity }
        try await disk.replace(data, key: key(id))
    }
}
