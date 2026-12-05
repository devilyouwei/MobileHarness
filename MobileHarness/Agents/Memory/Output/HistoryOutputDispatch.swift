import AgentCore
import Foundation
import FunctionContracts
import Gateway
import UI

extension MemoryAgent {
    public func bindExecution(_ consumer: AgentExecutionPort) { requestExecution.consumer = consumer }

    func executeHistoryOutput(_ envelope: OutputEnvelope, using consumer: AgentExecutionPort) async throws
        -> OutputExecutionResult
    {
        guard case .toolCall = envelope.output else { return try await consumer.execute(envelope) }
        let result = try await consumer.callTool(envelope)
        if result.isCancellationOnly { throw CancellationError() }
        try await advanceTransaction(result.correlatedToolResult(for: envelope))
        return result
    }

    // MARK: - Output

    func emit(_ output: AgentOutput, for input: AgentInput) throws {
        sequence += 1
        let envelope = OutputEnvelope(
            source: descriptor.id, context: input.context, output: output, sequence: sequence,
            taskScope: input.taskScope)
        if try requestExecution.capture(envelope) { return }
        guard case .enqueued = continuation.yield(envelope) else {
            history.reset()
            lifecycle = .failed
            continuation.finish()
            throw CommunicationError.capacityExceeded
        }
    }
}
