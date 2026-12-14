import Foundation
import FunctionContracts

public enum AgentActionCompletion: Codable, Equatable, Sendable {
    case completed
    case value(String)
    case report(AgentActionReport)
    case activityStarted(String)
    case activityStopped(String)

    /// Business output is distinct from terminal acknowledgment and execution-ledger identity.
    public var hasBusinessOutput: Bool {
        switch self {
        case .value: true
        case .completed, .report, .activityStarted, .activityStopped: false
        }
    }
}

/// Causal identity only; retaining feedback never retains the initiating media or service lifetime.
public struct ExecutionCausality: Codable, Sendable, Equatable {
    public let inputID: String
    public let rootID: String
    public let turn: AgentTurn?
    public let sequence: UInt64
    public let taskScope: AgentTaskScope?
    public init(
        inputID: String, rootID: String, turn: AgentTurn? = nil, sequence: UInt64 = 0,
        taskScope: AgentTaskScope? = nil
    ) {
        self.inputID = inputID
        self.taskScope = taskScope
        self.rootID = rootID
        self.turn = turn
        self.sequence = sequence
    }
    public init(envelope: OutputEnvelope) {
        self.init(
            inputID: envelope.inputID, rootID: envelope.context.rootID,
            turn: envelope.turn, sequence: envelope.sequence,
            taskScope: envelope.taskScope)
    }
    /// Explicit host activity root when no Agent input exists.
    public static func root(id: String = UUID().uuidString) -> Self {
        .init(inputID: id, rootID: id)
    }
}

/// A direct execution return. Its correlation survives the initiating input's admission deadline.
public struct ExecutionReceipt: Sendable {
    public enum Payload: Sendable {
        case executionFeedback(ExecutionFeedback)
        case toolResult(ToolResult)
        case activityEvent(ActivityEvent)

        public var contract: String {
            switch self {
            case .executionFeedback(let event): event.protocolID
            case .toolResult: ExecutionFeedback.toolResultContract
            case .activityEvent: "activity.event"
            }
        }
    }

    /// Local-only delivery metadata. The journal already retains each terminal separately.
    package var roundActions: [ActionResult] = []
    package var isShellProgress = false
    public let payload: Payload
    public let sessionID: String
    public let causality: ExecutionCausality
    public let deadline: ContinuousClock.Instant?

    public init(
        sessionID: String, causality: ExecutionCausality, payload: Payload, deadline: ContinuousClock.Instant? = nil
    ) {
        self.sessionID = sessionID
        self.causality = causality
        self.payload = payload
        self.deadline = deadline
    }
}
public struct ActionResult: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case succeeded, partialFailure, failed, cancelled }
    public enum Effect: String, Codable, Sendable { case notStarted, contractCompleted, unknown }
    public enum Failure: String, Codable, Sendable {
        case handlerFailed, cancelled, resourceUnavailable, missingDependency
    }

    public let invocation: ActionInvocationSnapshot?
    public let callID: String?
    public let roundID: String?
    public let executionID: String?
    public let owner: ExecutionOwner
    public let causality: ExecutionCausality
    public var inputID: String { causality.inputID }
    public var turn: AgentTurn? { causality.turn }
    public let path: ActionIdentifier
    public let status: Status
    public let effect: Effect
    public let completion: AgentActionCompletion?
    public let failure: Failure?
    public var wasRejected: Bool { executionID == nil && status == .failed && effect == .notStarted }
    public var report: AgentActionReport? {
        if case .report(let report) = completion { return report }
        return nil
    }

    public init(
        executionID: String?, owner: ExecutionOwner, path: ActionIdentifier, causality: ExecutionCausality,
        status: Status, effect: Effect, completion: AgentActionCompletion? = nil, failure: Failure? = nil,
        callID: String? = nil, roundID: String? = nil, invocation: ActionInvocationSnapshot? = nil
    ) {
        self.invocation = invocation
        self.callID = callID
        self.roundID = roundID
        self.executionID = executionID
        self.owner = owner
        self.causality = causality
        self.path = path
        self.status = status
        self.effect = effect
        self.completion = completion
        self.failure = failure
    }
}

public struct ActivityEvent: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable { case started, stopped, failed, revoked }
    public let activityID: String
    public let causality: ExecutionCausality
    public let owner: ExecutionOwner
    public let state: State
    public let sequence: UInt64

    public init(
        activityID: String, owner: ExecutionOwner, state: State, sequence: UInt64, causality: ExecutionCausality
    ) {
        self.causality = causality
        self.activityID = activityID
        self.owner = owner
        self.state = state
        self.sequence = sequence
    }
}
