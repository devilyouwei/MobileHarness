import Foundation
import StorageCore
import StorageFiles

public struct MediaFileRecord: Sendable {
    public let id: String
    public let path: String
    public let bytes: Int
    public let albumAddedAt: Date?
    public let state: String
    public init(
        id: String, path: String, bytes: Int, state: String,
        albumAddedAt: Date? = nil
    ) {
        self.albumAddedAt = albumAddedAt
        self.id = id
        self.path = path
        self.bytes = bytes
        self.state = state
    }
}

public protocol MediaRepository: Sendable {
    func reserveMedia(bytes: Int, metadata: MediaMetadata, createdAt: Date) async throws -> MediaFileRecord
    func albumPage(before: AlbumCursor?, limit: Int) async throws -> AlbumPage
    func albumMedia(_ id: String) async throws -> AlbumMediaRecord?
    func deleteAlbumMedia(_ id: String) async throws
    func pendingMediaDeletions() async throws -> [MediaFileRecord]
    func media(_ id: String) async throws -> MediaFileRecord?
    func retainedMedia() async throws -> [MediaFileRecord]
    func setMedia(_ id: String, state: String, failure: String?) async throws
}

extension MediaRepository {
    public func setMedia(_ id: String, state: String) async throws {
        try await setMedia(id, state: state, failure: nil)
    }
}
