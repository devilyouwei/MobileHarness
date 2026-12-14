import Foundation
import FunctionContracts

/// Agent-owned failure classification; producers retain the original typed cause.
public struct AgentFailureDiagnostic: Equatable, Sendable {
    public enum Category: String, Sendable {
        case modelResponse, modelTransport, generation, context, runtime
    }
    public let category: Category
    public let code: String
    public let detail: String
    public init(category: Category, code: String, detail: String) {
        precondition(!code.isEmpty && code.utf8.count <= 64)
        self.category = category
        self.code = code
        self.detail = String(detail.prefix(2048))
    }
}

public enum AgentOutput: Equatable, Sendable {
    case communication(OutgoingAgentMessage)
    case rejectedCall(CallRejection)
    case actionCall(ActionCall)
    case actionControl(ActionControl)
    case nodeRequest(NodeInvocation)
    case control(String)
    case actionsSubmitted(String)
    case roundStarted(String)
    case roundFinished(String)
    case roundAborted(String, failure: String? = nil)
    public var kind: OutputKind {
        switch self {
        case .communication: .communication
        case .rejectedCall(let rejection): rejection.kind == .tool ? .nodeRequest : .actionCall
        case .actionCall: .actionCall
        case .nodeRequest: .nodeRequest
        case .control, .actionControl: .control
        case .roundStarted, .actionsSubmitted, .roundFinished, .roundAborted: .control
        }
    }
}

public struct ExecutionEnd: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case completed, interrupted, cancelled, failed }
    public let id: String
    public let reason: Reason
    public let cleanupConfirmed: Bool
    public let failure: String?
    public init(id: String, reason: Reason = .completed, cleanupConfirmed: Bool = true, failure: String? = nil) {
        self.id = id
        self.reason = reason
        self.cleanupConfirmed = cleanupConfirmed
        self.failure = failure.map { String($0.prefix(512)) }
    }
}

/// Addressed runtime feedback. An Action, a model round and a session interruption have distinct identities.
public enum ExecutionFeedback: Codable, Equatable, Sendable {
    public static let contract = "action.execution.event.v1"
    public static let actionResultContract = "action.result.v1"
    public static let toolResultContract = "tool.result.v1"
    public static let controlResultContract = "action.control.result.v1"

    public static let protocols: Set<String> = [
        contract, actionResultContract, toolResultContract, controlResultContract,
    ]

    public var protocolID: String {
        switch self {
        case .actionFinished: Self.actionResultContract
        case .actionControlReceipt: Self.controlResultContract
        default: Self.contract
        }
    }
    case actionStarted(
        roundID: String?, callID: String?, executionID: String? = nil, controlCapabilities: Set<String>? = nil,
        path: ActionIdentifier? = nil)
    case actionStateChanged(ActionExecutionStateChange)
    case actionControlReceipt(ActionControlReceipt)
    case actionFinished(ActionResult)
    case roundStarted(String)
    case roundFinished(ExecutionEnd)
    case interruptionStarted(String)
    case interruptionFinished(ExecutionEnd)
}

public enum OutputKind: String, Codable, Sendable {
    case communication, actionCall
    case nodeRequest = "toolCall"
    case control
}

/// Scheduled Action intent for Shell. OutputEnvelope carries source, input and session correlation.
public struct ActionCall: Equatable, Sendable {
    package init<N, T>(_ request: NodeRequest<N, T>) {
        original = request.call
        scope = nil
    }

    private let original: FunctionRequest
    public var functionRequest: FunctionRequest { resolved?.request ?? original }
    package private(set) var resolved: ResolvedAction?

    /// Equality describes the emitted token. Installation references are private execution metadata.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.actionPath == rhs.actionPath && lhs.parameters == rhs.parameters && lhs.scope == rhs.scope
    }

    func resolving(_ manifest: ActionCallManifest, parameters: [String: String]) throws -> Self {
        var copy = self
        let path = actionPath
        do {
            copy.resolved = try manifest.resolve(.init(actionPath: path, parameters: parameters), scope: scope)
        } catch ActionCallManifest.VerificationError.unknownAction { throw GenerationError.unknownCapability } catch {
            throw GenerationError.invalidParameters
        }
        return copy
    }
    public var actionPath: ActionIdentifier { original.actionPath }
    public var parameters: [String: String] { original.parameters }
    public let scope: CallScope?
    package init(
        actionPath: ActionIdentifier, parameters: [String: String] = [:],
        scope: CallScope? = nil
    ) {
        original = .init(actionPath: actionPath, parameters: parameters)
        self.scope = scope
    }
}

/// A value only. The producer supplies correlation, never an execution owner or Channel.
public struct NodeInvocation: Equatable, Sendable {
    public let id: String
    public let functionRequest: FunctionRequest
    public var path: String { functionRequest.actionPath.description }
    public var scalarArguments: [String: ActionArgumentValue] { functionRequest.scalarArguments }
    public var arguments: [String: String] { functionRequest.parameters }

    package init(id: String, request: FunctionRequest) {
        self.id = id
        functionRequest = request
    }
}

extension NodeRequest {
    package func identified(id: String = UUID().uuidString) -> NodeInvocation {
        NodeInvocation(id: id, request: call)
    }
}
