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
    public let fileHandles: Int
    public let documents: Int
    public let filesClosed: Bool
    public let databasePhase: String
    public init(
        ready: Bool, closed: Bool, stopped: Bool, failed: Bool, fileHandles: Int, documents: Int, filesClosed: Bool,
        databasePhase: String
    ) {
        self.ready = ready
        self.closed = closed
        self.stopped = stopped
        self.failed = failed
        self.fileHandles = fileHandles
        self.documents = documents
        self.filesClosed = filesClosed
        self.databasePhase = databasePhase
    }
}
