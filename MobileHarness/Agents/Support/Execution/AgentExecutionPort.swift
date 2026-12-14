import AgentCore
import Foundation

enum AgentExecutionMode: Equatable, Sendable {
    case protocolFeedback
    case direct(AgentExecutionPort.Delivery)
}

/// Producer-bound local Actions execution and lifecycle output.
public struct AgentExecutionPort: Sendable {
    public enum AdmissionError: Error, Equatable, CustomStringConvertible, LocalizedError {
        case toolCallRequired, internalCallRequired
        public var description: String {
            switch self {
            case .toolCallRequired: "Direct completion requires a Tool call"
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

    public enum Delivery: Sendable {
        case caller, internalCompletion, internalIfAvailable
    }

    /// Return once to the caller. Private presentation is never available to a model round.
    @discardableResult
    public func call(_ envelope: OutputEnvelope, delivery: Delivery = .caller) async throws -> OutputExecutionResult {
        try await submit(envelope, mode: .direct(delivery))
    }
}
