import AgentCore
import Foundation
import FunctionContracts
import StorageCore

extension ExecutionScope {
    // Domain separation makes retries stable without retaining another table of Agent lifetimes.
    fileprivate static func token(_ domain: String, _ id: String) -> String {
        ContentFingerprint.digest(Data((domain + "/" + id).utf8)).base64EncodedString()
    }

    public static func input(_ id: String) -> Self { .group(token("input", id)) }
    public static func task(_ id: String) -> Self { .group(token("task", id)) }
    public static func batchID(forRound id: String) -> String { token("round", id) }
}

extension AgentTaskScope {
    /// Writer edits through one editor identity for its whole lifetime; open workspaces outlive delegations.
    public static let writerEditorID = ExecutionScope.token("editor", "writer")
    public var replyGroupID: String { ExecutionScope.token("reply", id) }
}

struct AgentExecutionCorrelation: Sendable {
    let causality: ExecutionCausality
    let roundID: String?
}

extension ExecutionEnvelope {
    var agentCorrelation: AgentExecutionCorrelation? { correlation as? AgentExecutionCorrelation }
    var causality: ExecutionCausality { agentCorrelation?.causality ?? .root(id: inputID) }
}

extension OutputEnvelope {
    public var schedulingScope: ExecutionScope {
        if let roundID { return .batch(ExecutionScope.batchID(forRound: roundID)) }
        if let taskScope { return .task(taskScope.id) }
        return .input(inputID)
    }

    func toolReceipt(_ result: ToolResult) -> ExecutionReceipt {
        .init(sessionID: sessionID, causality: .init(envelope: self), payload: .toolResult(result))
    }
    public var schedulingEnvelope: ExecutionEnvelope {
        .init(
            schedulingScope: schedulingScope, callID: callID, context: executionContext,
            correlation: AgentExecutionCorrelation(causality: ExecutionCausality(envelope: self), roundID: roundID),
            invocationSnapshot: invocation)
    }
    public var actionObservation: ActionOutputObservation {
        let kind: ActionOutputObservation.Kind
        switch output {
        case .control(let value): kind = .control(value)
        case .toolCall(let call): kind = .tool(call.toolPath)
        default: kind = .other
        }
        return .init(kind: kind, source: source.rawValue, inputID: inputID)
    }
}
extension ExecutionResult {
    var causality: ExecutionCausality {
        envelope.causality
    }

    public var agentValue: ActionResult {
        ActionResult(
            executionID: executionID, owner: owner,
            path: .init(domain: path.domain, module: path.module, function: path.function),
            causality: causality,
            status: status.agentValue, effect: effect.agentValue, completion: completion?.agentValue,
            failure: failure?.agentValue, callID: envelope.callID, roundID: envelope.agentCorrelation?.roundID,
            invocation: envelope.invocationSnapshot ?? invocation)
    }
}
extension ExecutionResult.Status {
    var agentValue: ActionResult.Status {
        switch self {
        case .succeeded: .succeeded
        case .partialFailure: .partialFailure
        case .failed: .failed
        case .cancelled: .cancelled
        }
    }
}
extension ExecutionResult.Effect {
    var agentValue: ActionResult.Effect {
        switch self {
        case .notStarted: .notStarted
        case .contractCompleted: .contractCompleted
        case .unknown: .unknown
        }
    }
}
extension ExecutionResult.Failure {
    var agentValue: ActionResult.Failure {
        switch self {
        case .handlerFailed: .handlerFailed
        case .cancelled: .cancelled
        case .resourceUnavailable: .resourceUnavailable
        }
    }
}
extension ScheduledAction {
    public init(
        envelope: OutputEnvelope, owner: ExecutionOwner? = nil, feedback: ActionFeedback = .none,
        lease: ResourceLease? = nil
    ) throws {
        guard case .actionCall(let call) = envelope.output else { throw ActionExecutionError.invalidInvocation }
        try self.init(
            envelope: envelope.schedulingEnvelope, call: call.executionRequest.functionRequest,
            owner: owner, feedback: feedback, lease: lease, scope: call.scope)
    }

}
extension ActionExecutionEngine {
    @discardableResult public func cancel(agent: AgentID, incarnation: String, sessionID: String? = nil) async -> Bool {
        await cancel(endpoint: agent.rawValue, incarnation: incarnation, sessionID: sessionID)
    }
    public func closeResources(agent: AgentID, incarnation: String) async throws {
        try await closeResources(endpoint: agent.rawValue, incarnation: incarnation)
    }
}
extension ResourceDefinition {
    public init(
        id: ResourceID, allowedOwners: Set<AgentID>, requiresLease: Bool = false,
        executionGroup: ResourceID? = nil, preempts: [AgentID: Set<AgentID>] = [:],
        stop: @escaping @Sendable () async throws -> Void
    ) {
        self.init(
            id: id, allowedOwners: Set(allowedOwners.map(\.rawValue)), requiresLease: requiresLease,
            executionGroup: executionGroup,
            preempts: Dictionary(
                uniqueKeysWithValues: preempts.map { ($0.key.rawValue, Set($0.value.map(\.rawValue))) }), stop: stop)
    }
}

extension ActionCall {
    public var executionRequest: ActionRequest {
        .init(
            actionPath: .init(domain: actionPath.domain, module: actionPath.module, function: actionPath.function),
            parameters: parameters)
    }
}
extension OutputEnvelope {
    private var workspaceGrant: (id: String, access: WorkspaceAccess)? {
        switch source {
        case .writer where taskScope?.executor == .writer: (AgentTaskScope.writerEditorID, .delegatedEdit)
        case .assistant: ("assistant/" + sessionID, .browse)
        case .applicationControl: ("window/" + inputID, .nativeWindow)
        default: nil
        }
    }

    public var executionContext: ActionExecutionContext {
        let grant = workspaceGrant
        return .init(
            source: source.rawValue, sessionID: sessionID, inputID: inputID, sequence: sequence,
            correlationID: turn?.id, ordinal: turn?.ordinal, replyRequestID: roundID,
            replyGroupID: taskScope?.replyGroupID, workspaceEditorID: grant?.id, workspaceAccess: grant?.access)
    }
}
extension ActionCompletion {
    var agentValue: AgentActionCompletion {
        switch self {
        case .completed: .completed
        case .value(let value): .value(value)
        case .activityStarted(let id): .activityStarted(id)
        case .activityStopped(let id): .activityStopped(id)
        case .report(let report): .report(report.agentValue)
        }
    }
}
extension ActionReport {
    public var agentValue: AgentActionReport {
        // The Action contract has already validated the same bounds as the delivery contract.
        AgentActionReport(
            delivering: entries.map {
                .init(
                    path: $0.path, status: $0.status.agentValue, code: $0.code?.agentValue, details: $0.details)
            }, executionFailure: executionFailure?.agentValue, failureDescription: failureDescription)
    }
}
extension ToolCall {
    public var executionRequest: ToolRequest { .init(id: id, toolPath: toolPath, scalarArguments: scalarArguments) }
}

extension ToolResponse {
    func agentResult(roundID: String?, invocation: ActionInvocationSnapshot?) -> ToolResult {
        .init(
            callID: callID, value: value, isError: isError, failureCode: failureCode?.rawValue,
            completion: completion?.agentValue, roundID: roundID, invocation: invocation)
    }
}

extension ActionReport.Entry.Status {
    var agentValue: AgentActionReport.Entry.Status {
        switch self {
        case .succeeded: .succeeded
        case .failed: .failed
        case .cancelled: .cancelled
        case .notStarted: .notStarted
        }
    }
}

extension ActionReport.Entry.Code {
    var agentValue: AgentActionReport.Entry.Code {
        .init(rawValue: rawValue)
    }
}

extension ActionStatus {
    var agentValue: ActionResult.Status {
        switch self {
        case .succeeded: .succeeded
        case .partialFailure: .partialFailure
        case .failed: .failed
        case .cancelled: .cancelled
        }
    }
}
