import Foundation
import Synchronization

public enum ActionSchedulingError: Error, Equatable, Sendable {
    case unavailable
    case feedbackAlreadyBound
    case resultDeliveryFailed(executionID: String, path: String, state: String)
    case cleanupUnconfirmed
    case resultCapacityExceeded
    case channelCapacityExceeded(String)
    case rootChannelUnavailable
    case rootChannelCapacityExceeded
    case channelCountExceeded
    case inputCapacityExceeded
    case directCapacityExceeded
    case inputSessionMismatch
    case inputClosing
    case duplicateFinish
    case shutdown
    case invalidSchedule
    case scopeActionLimitExceeded
    case groupLimitExceeded
}

public enum CallScope: String, Codable, Sendable {
    case start, end
}

public enum ExecutionScope: Hashable, Sendable {
    case batch(String)
    case group(String)
}

/// Agent–Action invocation envelope. Scheduling correlation is independent of the producer's business protocol.
public struct ExecutionEnvelope: Sendable {
    public let invocationSnapshot: ActionInvocationSnapshot?
    public var source: String { context.source }
    public var sessionID: String { context.sessionID }
    public var inputID: String { context.inputID }
    public let schedulingScope: ExecutionScope
    public let callID: String?
    public var batchID: String? {
        if case .batch(let id) = schedulingScope { return id }
        return nil
    }
    public let context: ActionExecutionContext
    public let correlation: (any Sendable)?
    public init(
        schedulingScope: ExecutionScope, callID: String? = nil,
        context: ActionExecutionContext, correlation: (any Sendable)? = nil,
        invocationSnapshot: ActionInvocationSnapshot? = nil
    ) {
        self.invocationSnapshot = invocationSnapshot
        self.schedulingScope = schedulingScope
        self.callID = callID
        self.context = context
        self.correlation = correlation
    }
}
/// Retained by copies of one execution request. A delayed request cannot cross a scope retirement.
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

/// Agent → Action invocation admitted through the Actions execution engine.
public struct ScheduledAction: Sendable {
    package var roundResults: RoundResults?
    public let scope: CallScope?
    public var channel: String { call.actionPath.nodePath }
    public package(set) var execution: FunctionInvocation
    public var executionID: String { execution.executionID }
    public let envelope: ExecutionEnvelope
    public var call: FunctionRequest { execution.call }
    public var results: any FunctionReporting { execution.results }
    public var owner: ExecutionOwner? { execution.executionOwner }
    public let feedback: ActionFeedback
    public private(set) var lease: ResourceLease?
    public private(set) var rootChannelID: UUID?
    public let admissionTicket: ActionAdmissionTicket
    public private(set) var prepared: PreparedAction?
    public init(
        envelope: ExecutionEnvelope, call: FunctionRequest,
        executionID: String = UUID().uuidString, owner: ExecutionOwner? = nil,
        feedback: ActionFeedback = .none, lease: ResourceLease? = nil, prepared: PreparedAction? = nil,
        results: (any FunctionReporting)? = nil, scope: CallScope? = nil,
        admissionTicket: ActionAdmissionTicket = .init()
    ) throws {
        guard call.actionPath.isValid,
            owner.map({ $0.endpoint == envelope.source && $0.sessionID == envelope.sessionID })
                ?? (feedback == .none && lease == nil),
            lease.map({ $0.owner == owner }) ?? true
        else { throw ActionExecutionError.invalidInvocation }
        self.admissionTicket = admissionTicket
        self.scope = scope
        self.envelope = envelope
        self.feedback = feedback
        self.lease = lease
        self.prepared = prepared
        self.execution = FunctionInvocation(
            call: call, context: envelope.context, executionID: executionID, results: results ?? ActionReportStore(),
            executionOwner: owner)
    }
    public func usingRootChannel(_ id: UUID) -> Self {
        var request = self
        request.rootChannelID = id
        return request
    }

    public func preparing(_ ticket: PreparedAction, lease: ResourceLease? = nil) throws -> Self {
        guard lease.map({ $0.owner == owner }) ?? true else { throw ActionExecutionError.invalidInvocation }
        var copy = self
        copy.prepared = ticket
        if let lease { copy.lease = lease }
        return copy
    }
}
