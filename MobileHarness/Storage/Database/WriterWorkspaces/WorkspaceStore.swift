import Foundation
import StorageCore
import StorageFiles

/// Coordinates the authoritative current directory and its recoverable SQL index.
public actor WorkspaceStore {
    private let disk: DiskFileStore
    private let index: any WorkspaceRepository
    private let gate = StorageOperationGate()
    public init(disk: DiskFileStore, index: any WorkspaceRepository) {
        self.disk = disk
        self.index = index
    }
    public func read(_ id: WorkspaceID) async throws -> (WorkspaceSummary, [String: String])? {
        try await gate.withAccess { [self] in
            guard var info = try await index.workspace(id), !info.deleting else { return nil }
            let directory = try await readFiles(id)
            let files = directory.text
            if !info.needsIndexRecovery
                && info.files.contains(where: { files[$0.path] == nil && directory.binary[$0.path] == nil })
            {
                throw FileStorageError.invalidFile
            }
            let actual = Self.fileIndex(files, binary: directory.binary)
            guard let checked = try await index.workspace(id), !checked.deleting else {
                throw RecordStorageError.conflict
            }
            if checked.files != info.files && actual != checked.files { throw RecordStorageError.busy }
            info = checked
            if actual != info.files {
                let lease = UUID()
                try await index.claim(id, expecting: info.revision, lease: lease)
                do {
                    info = .init(
                        id: id, title: info.title, entry: info.entry, revision: info.revision, hasDraft: true,
                        deleting: false, files: actual)
                    try await index.commit(info, lease: lease)
                } catch {
                    let primary = error
                    do { try await index.release(id, lease: lease) } catch {
                        throw BinaryPublicationError(publication: primary, cleanup: error)
                    }
                    throw primary
                }
            }
            return (info, files)
        }
    }
    public func write(
        _ id: WorkspaceID, expecting: UUID?, title: String, entry: String, files: [String: String], published: Bool
    ) async throws -> WorkspaceSummary {
        try await gate.withAccess { [self] in
            let wasPresent = try await index.workspace(id) != nil
            let lease = UUID()
            try await index.claim(id, expecting: expecting, lease: lease)
            do {
                if !wasPresent { try await disk.remove(id.storagePath) }
                let directory = try await readFiles(id, creating: true)
                let previous = directory.text
                guard
                    files.keys.allSatisfy({ path in
                        directory.binary.keys.allSatisfy {
                            $0 != path && !$0.hasPrefix(path + "/") && !path.hasPrefix($0 + "/")
                        }
                    })
                else { throw FileStorageError.invalidPath }
                // Each replacement is atomic. A partially committed collection is a draft after failure.
                for (path, text) in files.sorted(by: { $0.key < $1.key }) where previous[path] != text {
                    try Task.checkCancellation()
                    try await disk.replace(Data(text.utf8), key: id.storagePath + "/" + path)
                }
                for path in previous.keys where files[path] == nil {
                    try await disk.remove(id.storagePath + "/" + path)
                }
                let value = WorkspaceSummary(
                    id: id, title: title, entry: entry, revision: published ? UUID() : expecting, hasDraft: !published,
                    deleting: false, files: Self.fileIndex(files, binary: directory.binary))
                try await index.commit(value, lease: lease)
                return value
            } catch {
                let primary = error
                do { try await index.release(id, lease: lease) } catch {
                    throw BinaryPublicationError(publication: primary, cleanup: error)
                }
                throw primary
            }
        }
    }
    /// Every directory below the workspace root, including empty ones, as sorted relative paths.
    public func directories(_ id: WorkspaceID) async throws -> [String] {
        try await gate.withAccess { [self] in
            guard let info = try await index.workspace(id), !info.deleting else { return [] }
            return try await readFiles(id).directories.sorted()
        }
    }

    /// Create directories, then remove directory trees. Removed trees must not hold indexed files.
    public func changeDirectories(_ id: WorkspaceID, create: [String], remove: [String]) async throws {
        try await gate.withAccess { [self] in
            guard let info = try await index.workspace(id), !info.deleting else {
                throw RecordStorageError.missingRecord
            }
            for path in remove {
                guard !info.files.contains(where: { $0.path.hasPrefix(path + "/") }) else {
                    throw FileStorageError.invalidPath
                }
            }
            for path in create.sorted() { _ = try await disk.directory(id.storagePath + "/" + path) }
            for path in remove.sorted(by: >) { try await disk.remove(id.storagePath + "/" + path) }
        }
    }
    private func readFiles(_ id: WorkspaceID, creating: Bool = false) async throws -> DiskFileStore.DirectoryContents {
        if creating { _ = try await disk.directory(id.storagePath) }
        return try await disk.directoryContents(in: id.storagePath)
    }
    private static func fileIndex(_ files: [String: String], binary: [String: (bytes: Int, fingerprint: String)])
        -> [WorkspaceFile]
    {
        let texts: [WorkspaceFile] = files.map {
            let data = Data($0.value.utf8)
            return .init(
                path: $0.key, bytes: data.count,
                fingerprint: ContentFingerprint.digest(data).map { String(format: "%02x", $0) }.joined())
        }
        let others = binary.map {
            WorkspaceFile(path: $0.key, bytes: $0.value.bytes, fingerprint: $0.value.fingerprint)
        }
        return (texts + others).sorted { $0.path < $1.path }
    }
}
