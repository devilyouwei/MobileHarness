import AgentCore
import Foundation

enum AgentExecutionMode: Sendable {
    case protocolFeedback, returningFeedback, directReturn, internalCompletion, internalIfAvailable
}

/// Producer-bound local Actions execution and lifecycle output.
public struct AgentExecutionPort: Sendable {
    public enum AdmissionError: Error, Equatable, CustomStringConvertible, LocalizedError {
        case returningFeedbackRequired, internalCallRequired
        public var description: String {
            switch self {
            case .returningFeedbackRequired: "Call requires returning feedback"
            case .internalCallRequired: "Internal completion requires a declared internal tool outside a model round"
            }
        }
        public var errorDescription: String? { description }
    }

    private let consume: @Sendable (OutputEnvelope, AgentExecutionMode) async throws -> OutputExecutionResult

    init(consume: @escaping @Sendable (OutputEnvelope, AgentExecutionMode) async throws -> OutputExecutionResult) {
        self.consume = consume
    }

    private func submit(_ envelope: OutputEnvelope, mode: AgentExecutionMode) async throws -> OutputExecutionResult {
        if case .communication = envelope.output { throw HarnessError.forbiddenOutput }
        return try await consume(envelope, mode)
    }

    @discardableResult
    public func execute(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        try await submit(envelope, mode: .protocolFeedback)
    }

    @discardableResult
    public func executeReturning(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        try await submit(envelope, mode: .returningFeedback)
    }

    /// The caller owns native completion.
    @discardableResult
    public func callTool(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        try await submit(envelope, mode: .directReturn)
    }

    /// Runtime presentation returns directly to the producer.
    @discardableResult
    public func callInternalTool(_ envelope: OutputEnvelope, ifAvailable: Bool = false) async throws
        -> OutputExecutionResult
    {
        try await submit(envelope, mode: ifAvailable ? .internalIfAvailable : .internalCompletion)
    }
}
