import Foundation
import FunctionContracts

public final class DiagnosticsStorage: Sendable {
    private let read: @MainActor @Sendable () async throws -> DiagnosticsStorageFacts
    public init(read: @escaping @MainActor @Sendable () async throws -> DiagnosticsStorageFacts) { self.read = read }

    func current() async throws -> MultimodalContextSnapshot { try await ActionStateProjection.snapshot(read()) }
}

@State(fields: .reflected)
public struct DiagnosticsStorageFacts: ActionStateReflecting {
    public let ready: Bool
    public let closed: Bool
    public let stopped: Bool
    public let failed: Bool
    public let cacheEntries: Int
    public let cacheBytes: Int
    public let cacheCapacityBytes: Int
    public let audioScopes: Int
    public let cameraImages: Int
    public let cameraImageBytes: Int
    public let closingScopes: Int
    public let cacheClosed: Bool
    public let fileHandles: Int
    public let documents: Int
    public let filesClosed: Bool
    public let databasePhase: String
    public init(
        ready: Bool, closed: Bool, stopped: Bool, failed: Bool, cacheEntries: Int, cacheBytes: Int,
        cacheCapacityBytes: Int, audioScopes: Int, cameraImages: Int, cameraImageBytes: Int, closingScopes: Int,
        cacheClosed: Bool, fileHandles: Int, documents: Int, filesClosed: Bool, databasePhase: String
    ) {
        self.ready = ready
        self.closed = closed
        self.stopped = stopped
        self.failed = failed
        self.cacheEntries = cacheEntries
        self.cacheBytes = cacheBytes
        self.cacheCapacityBytes = cacheCapacityBytes
        self.audioScopes = audioScopes
        self.cameraImages = cameraImages
        self.cameraImageBytes = cameraImageBytes
        self.closingScopes = closingScopes
        self.cacheClosed = cacheClosed
        self.fileHandles = fileHandles
        self.documents = documents
        self.filesClosed = filesClosed
        self.databasePhase = databasePhase
    }
}
