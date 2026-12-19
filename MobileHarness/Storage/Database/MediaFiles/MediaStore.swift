import Foundation
import StorageCore
import StorageFiles

/// Explicit album imports with SQLite metadata. A public media ID is returned only after ready commits.
public actor MediaStore {
    public enum OverflowPolicy: Sendable { case reject, evictOldest }
    public struct Limits: Sendable {
        public let maximumPhotos: Int
        public let maximumBytes: Int
        public let overflowPolicy: OverflowPolicy
        public init(
            maximumPhotos: Int = 32, maximumBytes: Int = 128 * 1024 * 1024,
            overflowPolicy: OverflowPolicy = .reject
        ) {
            self.maximumPhotos = maximumPhotos
            self.maximumBytes = maximumBytes
            self.overflowPolicy = overflowPolicy
        }
    }
    private let makeRepository: @Sendable () throws -> any MediaRepository
    private let makeFiles: @Sendable () throws -> any FileStore
    private let limits: Limits
    private var prepared = false
    private var cleanupCursor: String?
    private var cleanupFinished = false
    private let operationGate = StorageOperationGate()
    internal var waitingOperationCount: Int { get async { await operationGate.waitingCount } }
    public init(repository: any MediaRepository, files: any FileStore, limits: Limits = Limits()) {
        makeRepository = { repository }
        makeFiles = { files }
        self.limits = limits
    }
    public init(
        repository: Result<any MediaRepository, any Error>, files: Result<any FileStore, any Error>,
        limits: Limits = Limits()
    ) {
        makeRepository = { try repository.get() }
        makeFiles = { try files.get() }
        self.limits = limits
    }
    public init(
        repository: @escaping @Sendable () throws -> any MediaRepository,
        files: Result<any FileStore, any Error>, limits: Limits = Limits()
    ) {
        makeRepository = repository
        makeFiles = { try files.get() }
        self.limits = limits
    }
    public init(
        repository: @escaping @Sendable () throws -> any MediaRepository,
        files: @escaping @Sendable () throws -> any FileStore, limits: Limits = Limits()
    ) {
        makeRepository = repository
        makeFiles = files
        self.limits = limits
    }
    private func resetCleanup() async {
        if let cleanupCursor, let files = try? makeFiles() { await files.closeListing(cleanupCursor) }
        cleanupCursor = nil
        cleanupFinished = false
        prepared = false
    }
    private func prepare() async throws {
        let repository = try makeRepository()
        let files = try makeFiles()
        guard (1...8192).contains(limits.maximumPhotos), limits.maximumBytes > 0,
            limits.maximumBytes <= 32 * 1024 * 1024 * 1024
        else { throw FileStorageError.invalidFile }
        do {
            for item in try await repository.pendingMediaDeletions() {
                try await files.remove(item.path)
                try await repository.setMedia(item.id, state: "deleted")
            }
            if !prepared {
                for item in try await repository.retainedMedia() where item.state == "pending" {
                    let info = try await files.info(item.path)
                    let complete = info?.bytes == item.bytes
                    try await repository.setMedia(
                        item.id, state: complete ? "ready" : "failed",
                        failure: complete ? nil : "Interrupted file publication")
                }
                prepared = true
            }
            try await cleanupStep(repository, files: files)
        } catch {
            await resetCleanup()
            throw error
        }
    }
    private func cleanupStep(_ repository: any MediaRepository, files: any FileStore) async throws {
        guard !cleanupFinished else { return }
        let retained = Set(try await repository.retainedMedia().map(\.path))
        let page = try await files.listObjects(cursor: cleanupCursor, limit: 128)
        cleanupCursor = page.next
        for name in page.keys {
            guard
                name.range(of: "^[0-9]{8}_[0-9]{6}_[0-9]+\\.jpg$", options: .regularExpression) != nil
                    || name.range(of: "^[0-9A-Fa-f-]{36}\\.(jpg|png|heic|mov)$", options: .regularExpression) != nil
                    || name.hasPrefix(".media-") || name.hasPrefix(".store-")
            else { continue }
            if !retained.contains(name) { try await files.remove(name) }
        }
        cleanupFinished = page.next == nil
    }
    public func saveVideo(_ file: URL, metadata: MediaMetadata) async throws -> String {
        guard metadata.mime == "video/quicktime", file.isFileURL else { throw FileStorageError.invalidFile }
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        let limit = 512 * 1024 * 1024
        guard values.isRegularFile == true, let count = values.fileSize, count > 0, count <= limit else {
            throw FileStorageError.capacityExceeded
        }
        return try await publish(bytes: count, metadata: metadata) { files, path in
            try await files.importFile(file, key: path, maximumBytes: limit)
        }
    }

    public func importPhoto(_ data: Data, metadata: MediaMetadata) async throws -> String {
        guard metadata.mime != "video/quicktime" else { throw FileStorageError.invalidFile }
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else { throw FileStorageError.capacityExceeded }
        return try await publish(bytes: data.count, metadata: metadata) { files, path in
            try await files.putIfAbsent(data, key: path)
        }
    }

    private func publish(
        bytes: Int, metadata: MediaMetadata,
        write: @escaping @Sendable (any FileStore, String) async throws -> Void
    ) async throws -> String {
        try metadata.validate()
        return try await operationGate.withAccess { [self] in
            try Task.checkCancellation()
            try await prepare()
            let repository = try makeRepository()
            let files = try makeFiles()
            let old = try await repository.retainedMedia()
            var count = old.count + 1
            var totalBytes = old.reduce(bytes) { $0 + $1.bytes }
            if count > limits.maximumPhotos || totalBytes > limits.maximumBytes {
                let protected = old.filter { $0.albumAddedAt != nil }
                guard limits.overflowPolicy == .evictOldest, protected.count < limits.maximumPhotos,
                    protected.reduce(bytes, { $0 + $1.bytes }) <= limits.maximumBytes
                else { throw FileStorageError.capacityExceeded }
                for retired in old where retired.albumAddedAt == nil {
                    if count <= limits.maximumPhotos, totalBytes <= limits.maximumBytes { break }
                    try await repository.setMedia(retired.id, state: "unavailable")
                    try await files.remove(retired.path)
                    count -= 1
                    totalBytes -= retired.bytes
                }
            }
            try Task.checkCancellation()
            let item = try await repository.reserveMedia(bytes: bytes, metadata: metadata, createdAt: Date())
            var published = false
            do {
                try await write(files, item.path)
                published = true
                guard try await files.info(item.path)?.bytes == bytes else { throw FileStorageError.invalidFile }
                try await repository.setMedia(item.id, state: "ready")
            } catch {
                let original = error
                do {
                    try await repository.setMedia(item.id, state: "failed", failure: String(describing: original))
                    if published { try await files.remove(item.path) }
                } catch {
                    await resetCleanup()
                    throw BinaryPublicationError(publication: original, cleanup: error)
                }
                throw original
            }
            return item.id
        }
    }
    public func isAlbumVideo(_ id: String) async throws -> Bool {
        try await operationGate.withAccess { [self] in
            try await prepare()
            guard let item = try await makeRepository().albumMedia(id) else { throw FileStorageError.invalidFile }
            return item.metadata.mime == "video/quicktime"
        }
    }
    public func videoURL(_ id: String) async throws -> URL {
        try await operationGate.withAccess { [self] in
            try await prepare()
            let repository = try makeRepository()
            guard let item = try await repository.media(id), item.state == "ready", item.path.hasSuffix(".mov") else {
                throw FileStorageError.invalidFile
            }
            guard item.albumAddedAt != nil else { throw FileStorageError.invalidFile }
            let files = try makeFiles()
            guard try await files.info(item.path)?.bytes == item.bytes else { throw FileStorageError.invalidFile }
            return try await files.fileURL(item.path, maximumBytes: 512 * 1024 * 1024)
        }
    }
    public func albumPage(before: AlbumCursor? = nil) async throws -> AlbumPage {
        try await operationGate.withAccess { [self] in
            try await prepare()
            return try await makeRepository().albumPage(before: before, limit: 40)
        }
    }
    public func readAlbum(_ id: String) async throws -> Data {
        try await operationGate.withAccess { [self] in
            try await prepare()
            let repository = try makeRepository()
            guard try await repository.albumMedia(id) != nil, let item = try await repository.media(id) else {
                throw FileStorageError.invalidFile
            }
            return try await bytes(item, maximumBytes: 32 * 1024 * 1024)
        }
    }
    public func deleteAlbum(_ id: String) async throws {
        try await operationGate.withAccess { [self] in
            try await prepare()
            let repository = try makeRepository()
            let files = try makeFiles()
            guard let item = try await repository.media(id) else { throw FileStorageError.invalidFile }
            try Task.checkCancellation()
            try await repository.deleteAlbumMedia(id)
            // Logical deletion is committed even if physical cleanup fails.
            do {
                try await files.remove(item.path)
                try await repository.setMedia(id, state: "deleted")
            } catch { throw PhotoDeletionCleanupFailure(error) }
        }
    }
    private func bytes(_ item: MediaFileRecord, maximumBytes: Int) async throws -> Data {
        guard !item.path.hasSuffix(".mov") else { throw FileStorageError.invalidFile }
        guard let result = try await makeFiles().read(item.path, maximumBytes: maximumBytes),
            result.count == item.bytes
        else { throw FileStorageError.invalidFile }
        return result
    }
}
