import Foundation
import StorageCore
import Synchronization

public struct AgentTaskRecord: Sendable, Identifiable, Equatable {
    public enum Status: String, Sendable { case running, completed, cancelled, failed }
    public let id: String
    public let agent: String
    public package(set) var requirements: [String]
    public package(set) var status: Status
    public package(set) var summary: String?
    public package(set) var reason: String?
    public let startRequestID: String?
    public package(set) var endRequestID: String?
    public let createdAt: Date
    public package(set) var updatedAt: Date
    public package(set) var finishedAt: Date?

    package init(
        id: String, agent: String, requirements: [String], status: Status = .running,
        summary: String? = nil, reason: String? = nil, createdAt: Date, updatedAt: Date, finishedAt: Date? = nil,
        startRequestID: String? = nil, endRequestID: String? = nil
    ) {
        self.startRequestID = startRequestID
        self.endRequestID = endRequestID
        self.id = id
        self.agent = agent
        self.requirements = requirements
        self.status = status
        self.summary = summary
        self.reason = reason
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.finishedAt = finishedAt
    }
    package static func validate(agent: String, text: String, requestID: String?) throws {
        if let requestID, !(1...256).contains(requestID.utf8.count) { throw RecordStorageError.invalidRecord }
        guard (1...128).contains(agent.utf8.count),
            (1...4096).contains(text.utf8.count), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw RecordStorageError.invalidRecord }
    }

    package static func append(_ text: String, to previous: [String]) throws -> [String] {
        if previous.last == text { return previous }
        guard previous.count < 64, previous.reduce(text.utf8.count, { $0 + $1.utf8.count }) <= 16384 else {
            throw RecordStorageError.invalidRecord
        }
        return previous + [text]
    }
}

public enum AgentTaskOutcome: Sendable {
    case completed(String)
    case cancelled(String)
    case failed(String)

    package var values: (status: AgentTaskRecord.Status, text: String) {
        switch self {
        case .completed(let text): (.completed, text)
        case .cancelled(let text): (.cancelled, text)
        case .failed(let text): (.failed, text)
        }
    }
}

public protocol AgentTaskBoundaryReading: Sendable {
    var storageScope: UUID { get }
    func boundaries(agent: String, requestIDs: Set<String>) async throws -> [AgentTaskRecord]
}

public protocol AgentTaskRepository: AgentTaskBoundaryReading {
    func interruptActive(agent: String, reason: String) throws
    func updateRecord(agent: String, text: String, requestID: String?) async throws -> AgentTaskRecord
    @discardableResult func update(agent: String, text: String, requestID: String?) async throws
        -> String
    func end(agent: String, id: String, outcome: AgentTaskOutcome, requestID: String?) async throws
    func active(agent: String) throws -> AgentTaskRecord?
    func history(agent: String?, before: String?, limit: Int) async throws -> [AgentTaskRecord]
}

public final class MemoryAgentTaskRepository: AgentTaskRepository {
    public let storageScope = UUID()
    private let storage = Mutex<[AgentTaskRecord]>([])
    public init() {}
    @discardableResult public func update(agent: String, text: String, requestID: String? = nil) throws
        -> String
    {
        try updateRecord(agent: agent, text: text, requestID: requestID).id
    }
    public func updateRecord(agent: String, text: String, requestID: String?) throws -> AgentTaskRecord {
        try storage.withLock { records in
            try AgentTaskRecord.validate(agent: agent, text: text, requestID: requestID)
            let now = Date()
            if let i = records.lastIndex(where: { $0.agent == agent && $0.status == .running }) {
                records[i].requirements = try AgentTaskRecord.append(text, to: records[i].requirements)
                records[i].updatedAt = now
                return records[i]
            }
            guard records.count < 8192 else { throw RecordStorageError.busy }
            let id = "task_\(records.count + 1)"
            let task = AgentTaskRecord(
                id: id, agent: agent, requirements: [text], createdAt: now, updatedAt: now,
                startRequestID: requestID)
            records.append(task)
            return task
        }
    }
    public func end(agent: String, id: String, outcome: AgentTaskOutcome, requestID: String? = nil)
        throws
    {
        try storage.withLock { records in
            let (status, text) = outcome.values
            try AgentTaskRecord.validate(agent: agent, text: text, requestID: requestID)
            guard
                let i = records.lastIndex(where: {
                    $0.id == id && $0.agent == agent && $0.status == .running
                })
            else { throw RecordStorageError.conflict }
            records[i].endRequestID = requestID
            records[i].status = status
            records[i].summary = status == .completed ? text : nil
            records[i].reason = status == .completed ? nil : text
            let now = Date()
            records[i].finishedAt = now
            records[i].updatedAt = now
        }
    }
    public func boundaries(agent: String, requestIDs: Set<String>) throws -> [AgentTaskRecord] {
        try storage.withLock { records in
            guard requestIDs.count <= 50 else { throw RecordStorageError.invalidRecord }
            let matches = records.filter { task in
                task.agent == agent
                    && (task.startRequestID.map(requestIDs.contains) == true
                        || task.endRequestID.map(requestIDs.contains) == true)
            }
            guard matches.count <= 100 else { throw RecordStorageError.busy }
            return matches
        }
    }
    public func active(agent: String) -> AgentTaskRecord? {
        storage.withLock { $0.last { $0.agent == agent && $0.status == .running } }
    }
    public func history(agent: String?, before: String?, limit: Int) throws -> [AgentTaskRecord] {
        try storage.withLock { records in
            guard (1...50).contains(limit) else { throw RecordStorageError.invalidRecord }
            let bound = try before.map { try BusinessRecordID.number($0, kind: .task) } ?? Int64.max
            return Array(
                records.enumerated().reversed().lazy.filter {
                    $0.offset + 1 < bound && (agent == nil || $0.element.agent == agent)
                }.prefix(limit).map(\.element))
        }
    }
    public func interruptActive(agent: String, reason: String) {
        storage.withLock { records in
            let now = Date()
            for i in records.indices where records[i].agent == agent && records[i].status == .running {
                records[i].status = .failed
                records[i].reason = reason
                records[i].updatedAt = now
                records[i].finishedAt = now
            }
        }
    }
}
