import Foundation
import Synchronization

public enum CallScope: String, Codable, Sendable {
    case start, end
}

public enum ActionSchedulingScope: Hashable, Sendable {
    case round(String)
    case task(String)
    case input(String)
}

/// Agent–Action invocation envelope (internal Signal). Scheduling correlation is independent of the producer's business protocol.
public struct ExecutionEnvelope: Sendable {
    public let invocationSnapshot: ActionInvocationSnapshot?
    public let source: String
    public let sessionID: String
    public let inputID: String
    public let schedulingScope: ActionSchedulingScope
    public let sequence: UInt64
    public let callID: String?
    public var roundID: String? {
        if case .round(let id) = schedulingScope { return id }
        return nil
    }
    public let context: ActionExecutionContext
    public let correlation: (any Sendable)?
    public init(
        source: String, sessionID: String, inputID: String, schedulingScope: ActionSchedulingScope,
        sequence: UInt64 = 0, callID: String? = nil,
        context: ActionExecutionContext, correlation: (any Sendable)? = nil,
        invocationSnapshot: ActionInvocationSnapshot? = nil
    ) {
        self.invocationSnapshot = invocationSnapshot
        self.source = source
        self.sessionID = sessionID
        self.inputID = inputID
        self.schedulingScope = schedulingScope
        self.sequence = sequence
        self.callID = callID
        self.context = context
        self.correlation = correlation
    }
}
/// Main-track scheduling events. pause stalls dispatch of later events from the same source main FIFO without waiting
/// for already dispatched Actions.
public enum ExecutionSchedulingDirective: Sendable, Equatable {
    case beginWait, endWait
    case pause(milliseconds: Int)

    public static func pauseMilliseconds(for parameters: [String: String]) -> Int? {
        guard parameters.count == 1, let text = parameters["time"], text.utf8.count <= 16 else { return nil }
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
            let seconds = Double(text)
        else { return nil }
        let milliseconds = (seconds * 1000).rounded()
        return (1...60_000).contains(milliseconds) ? Int(milliseconds) : nil
    }
}

/// Retained by copies of one Signal request. A delayed request cannot cross a scope retirement.
public final class ActionAdmissionTicket: Sendable {
    private enum State {
        case pending
        case admitted(UUID)
        case revoked
    }
    private let state = Mutex(State.pending)

    public init() {}
    public func revoke() { state.withLock { $0 = .revoked } }

    public func isRetry(in lifetime: UUID?) throws -> Bool {
        try state.withLock {
            switch $0 {
            case .pending: return false
            case .admitted(let id) where id == lifetime: return true
            default: throw CancellationError()
            }
        }
    }

    public func admit(in lifetime: UUID) throws {
        try state.withLock {
            guard case .pending = $0 else { throw CancellationError() }
            $0 = .admitted(lifetime)
        }
    }
}

/// Agent → Action invocation (internal Signal) admitted through the Actions execution engine.
public struct ScheduledAction: Sendable {
    public static let waitPath = ActionIdentifier(domain: "Scheduling", module: "Wait", function: "wait")
    public let scope: CallScope?
    public var isWait: Bool { call.actionPath == Self.waitPath }
    public let channel: String
    public let execution: FunctionInvocation
    public var executionID: String { execution.executionID }
    public let envelope: ExecutionEnvelope
    public var call: FunctionRequest { execution.call }
    public var results: any FunctionReporting { execution.results }
    public let owner: ExecutionOwner?
    public let feedback: ActionFeedback
    public let lease: ResourceLease?
    public let admissionTicket: ActionAdmissionTicket
    public let prepared: PreparedAction?
    public init(
        envelope: ExecutionEnvelope, call: FunctionRequest, channel: String,
        executionID: String = UUID().uuidString, owner: ExecutionOwner? = nil,
        feedback: ActionFeedback = .none, lease: ResourceLease? = nil, prepared: PreparedAction? = nil,
        results: (any FunctionReporting)? = nil, scope: CallScope? = nil,
        admissionTicket: ActionAdmissionTicket = .init()
    ) throws {
        guard ActionIdentifier.validName(channel),
            owner.map({ $0.endpoint == envelope.source && $0.sessionID == envelope.sessionID })
                ?? (feedback == .none && lease == nil),
            lease.map({ $0.owner == owner }) ?? true
        else { throw ActionExecutionError.invalidInvocation }
        self.admissionTicket = admissionTicket
        self.scope = scope
        self.channel = channel
        self.envelope = envelope
        self.owner = owner
        self.feedback = feedback
        self.lease = lease
        self.prepared = prepared
        self.execution = FunctionInvocation(
            call: call, context: envelope.context, executionID: executionID, results: results ?? ActionReportStore(),
            executionOwner: owner)
    }
    public func preparing(_ ticket: PreparedAction, lease: ResourceLease? = nil) throws -> Self {
        try Self(
            envelope: envelope, call: call, channel: channel, executionID: executionID,
            owner: owner, feedback: feedback, lease: lease ?? self.lease, prepared: ticket, results: execution.results,
            scope: scope,
            admissionTicket: admissionTicket)
    }
}
