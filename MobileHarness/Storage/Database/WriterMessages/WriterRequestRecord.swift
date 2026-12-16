import Foundation

public struct WriterRequestRecord: Codable, Sendable, Identifiable {
    public var id: String { delegateID }
    public var messageID: UInt64 = 0
    public var sourceAgent: String = ""
    public var sourceContext: String? = nil
    public var runState: String = ""
    public var retirement: String = ""
    public let workspaceID: String
    public let delegateID: String
    public let input: String
    public let status: String
    public let cancellationReason: String?
    public let failure: String?
    public let createdAt: Date
    public let finishedAt: Date?
    public init(
        workspaceID: String, delegateID: String, input: String, status: String,
        cancellationReason: String?,
        createdAt: Date, failure: String? = nil, finishedAt: Date? = nil
    ) {
        self.finishedAt = finishedAt
        self.failure = failure
        self.workspaceID = workspaceID
        self.delegateID = delegateID
        self.input = input
        self.status = status
        self.cancellationReason = cancellationReason
        self.createdAt = createdAt
    }
}
