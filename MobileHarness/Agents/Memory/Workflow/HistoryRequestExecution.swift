import AgentCore
import Foundation
import FunctionContracts
import Gateway
import UI

extension MemoryAgent {
    func executeHistoryRequest(_ input: AgentInput) async throws {
        let context = input.context
        let consumer = try requestExecution.begin(context.requestID)
        defer { requestExecution.finish(context.requestID) }
        do {
            try await receive(input)
            var failure: String?
            for _ in 0..<8 {
                try Task.checkCancellation()
                guard let envelope = try requestExecution.next(context.requestID, maximumCalls: 1) else {
                    if let failure { throw HistoryIntentFailure.execution(failure) }
                    return
                }
                let result = try await executeHistoryOutput(envelope, using: consumer)
                if result.isError { failure = result.failure ?? result.tool?.value ?? "History operation failed" }
                if case .control(let state) = envelope.output {
                    if state == "history.finished", failure == nil { return }
                    if state.hasPrefix("agent.error:") || state.hasSuffix("failed") {
                        throw HistoryIntentFailure.execution(failure ?? state)
                    }
                }
            }
            throw CommunicationError.capacityExceeded
        } catch {
            let original = error
            let cleanup = Task.detached { [self] in
                try await AgentUIInputs.$owner.withValue(descriptor.id) {
                    try await self.receive(
                        MemoryHistoryIntent.cancel(context.requestID).input(sessionID: self.sessionID))
                }
            }
            do { try await cleanup.value } catch { throw NativeCleanupFailure(errors: [original, error]) }
            throw error
        }
    }
}
