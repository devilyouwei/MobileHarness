import Foundation

/// Read-only execution observation, independent of Agent result delivery and device telemetry.
public struct ActionExecutionRecord: Identifiable, Equatable, Sendable {
    public enum Phase: String, Sendable { case queued, running, cancelling, succeeded, failed, cancelled }
    public enum Semantics: String, Sendable { case finite, state, activityStart, activityUpdate, activityStop }
    public struct Failure: RawRepresentable, Equatable, Sendable {
        public let rawValue: String
        public init(rawValue: String) {
            precondition(!rawValue.isEmpty && rawValue.utf8.count <= 64)
            self.rawValue = rawValue
        }
        public static let operationFailed = Self(rawValue: "operationFailed")
        public static let resourceUnavailable = Self(rawValue: "resourceUnavailable")
    }
    public let id: String
    public let path: ActionIdentifier
    public let source: String
    public let sessionID: String
    public let inputID: String
    public let channel: String
    /// Captured argument values for inspection, with credential fields hidden and long values marked.
    public let parameters: [String: String]
    public let semantics: Semantics
    public var phase: Phase
    public let admittedAt: Date
    public var startedAt: Date?
    public var endedAt: Date?
    public var failure: Failure?
    public var failureDescription: String?
    public var completion: ActionCompletion?
    public var isTerminal: Bool { phase == .succeeded || phase == .failed || phase == .cancelled }

    public init(
        id: String, path: ActionIdentifier, source: String, sessionID: String, inputID: String,
        channel: String,
        semantics: Semantics, phase: Phase = .queued, admittedAt: Date = .now, startedAt: Date? = nil,
        endedAt: Date? = nil, failure: Failure? = nil, completion: ActionCompletion? = nil,
        failureDescription: String? = nil, parameters: [String: String] = [:]
    ) {
        self.id = id
        self.path = path
        self.source = source
        self.sessionID = sessionID
        self.inputID = inputID
        self.channel = channel
        self.parameters = parameters
        self.semantics = semantics
        self.phase = phase
        self.admittedAt = admittedAt
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.failureDescription = failureDescription.map { String($0.prefix(512)) }
        self.failure = failure
        self.completion = completion
    }

    private static let credentialFields: Set<String> = [
        "key", "apikey", "token", "accesstoken", "refreshtoken", "authorization", "password",
        "secret", "clientsecret", "credential", "credentials", "cookie",
    ]

    public static func logParameters(_ parameters: [String: String]) -> [String: String] {
        parameters.reduce(into: [:]) { result, entry in
            let (name, value) = entry
            let normalized = name.lowercased().filter(\.isLetter)
            result[name] =
                credentialFields.contains(normalized)
                ? "[redacted]" : logPreview(value, maximumUTF8Bytes: 2048)
        }
    }

    /// Bound visible payloads by UTF-8 size without emitting a broken code point.
    public static func logPreview(_ value: String, maximumUTF8Bytes: Int) -> String {
        let suffix = "…[truncated]"
        precondition(maximumUTF8Bytes >= suffix.utf8.count)
        guard value.utf8.count > maximumUTF8Bytes else { return value }
        var end = value.utf8.index(value.utf8.startIndex, offsetBy: maximumUTF8Bytes - suffix.utf8.count)
        while value.utf8[end] & 0b1100_0000 == 0b1000_0000 {
            value.utf8.formIndex(before: &end)
        }
        return String(decoding: value.utf8[..<end], as: UTF8.self) + suffix
    }
}

public struct ActionExecutionSnapshot: Sendable {
    public let revision: UInt64
    public let records: [ActionExecutionRecord]
    public let evictedCount: UInt64
    public init(revision: UInt64, records: [ActionExecutionRecord], evictedCount: UInt64 = 0) {
        self.revision = revision
        self.records = records
        self.evictedCount = evictedCount
    }
}

/// Passive runtime facts of one execution facility. The owning container projects them into its State tree.
public struct ExecutionRuntimeFacts: Sendable {
    public enum Value: Sendable, Equatable {
        case count(Int)
        case flag(Bool)
    }
    public let path: String
    public let runtime: [String: Value]
    public let cleanupFailed: Bool
    public init(path: String, runtime: [String: Value], cleanupFailed: Bool = false) {
        self.path = path
        self.runtime = runtime
        self.cleanupFailed = cleanupFailed
    }
}
