import AgentCore
import Foundation
import FunctionContracts
import Gateway
import UI

extension ApplicationControlAgent {
    private struct UICommandFailure: Error {
        let underlying: any Error
    }
    func executeUI(
        _ request: AgentInput, context: ProcessingContext, provider: Bool = false
    ) async throws -> String? {
        do { return try await executeUIBody(request, context: context, provider: provider) } catch let failure
            as UICommandFailure
        {
            try Task.checkCancellation()
            var bytes = Array(String(describing: failure.underlying).utf8.prefix(2048))
            while String(bytes: bytes, encoding: .utf8) == nil { bytes.removeLast() }
            let message = String(decoding: bytes, as: UTF8.self)
            if provider { throw ProviderIntentFailure(message: message, failureCode: nil) }
            throw ApplicationControlIntentFailure.execution(message)
        }
    }
    private func executeUIBody(
        _ request: AgentInput, context: ProcessingContext, provider: Bool
    ) async throws -> String? {
        let consumer = try uiExecution.begin(context.requestID)
        defer { uiExecution.finish(context.requestID) }
        do {
            do { try await receive(context.input(request.payload)) } catch { throw UICommandFailure(underlying: error) }
            // A preference transaction can issue one additional speech configuration call.
            let maximumCalls: Int
            if case .observation(let message) = request.payload {
                switch message.resourceIntent {
                case .restoreSource, .saveSource: maximumCalls = 2
                default: maximumCalls = 1
                }
            } else {
                maximumCalls = 1
            }
            var value: String?
            var failure: String?
            var failureCode: String?
            for _ in 0..<16 {
                try Task.checkCancellation()
                guard let envelope = try uiExecution.next(context.requestID, maximumCalls: maximumCalls) else {
                    throw CommunicationError.invalidPayload
                }
                let result: OutputExecutionResult
                do {
                    if case .nodeRequest = envelope.output {
                        result = try await executeTool(envelope, using: consumer)
                    } else {
                        result = try await consumer.execute(envelope)
                    }
                } catch { throw UICommandFailure(underlying: error) }
                if let error = result.failure {
                    throw UICommandFailure(underlying: ApplicationControlIntentFailure.execution(error))
                }
                if let tool = result.tool {
                    if tool.isError {
                        failure = tool.value
                        // A binding failure occurs after the stored preference was accepted.
                        if case .nodeRequest(let call) = envelope.output,
                            call.path != ApplicationControlFunctions.speechBinding.path
                        {
                            failureCode = tool.failureCode?.rawValue
                        }
                    } else if value == nil {
                        value = tool.value
                    }
                }
                if case .control(let state) = envelope.output {
                    if state == "application.control.finished" { return value }
                    if provider {
                        throw ProviderIntentFailure(
                            message: failure ?? state, failureCode: failureCode)
                    }
                    if let failureCode, failureCode.hasPrefix("resource."),
                        case .observation(let message) = request.payload, message.resourceIntent != nil
                    {
                        throw ResourceRequestFailure(code: failureCode, message: failure ?? state)
                    }
                    throw ApplicationControlIntentFailure.execution(failure ?? state)
                }
            }
            throw CommunicationError.capacityExceeded
        } catch {
            let original = error
            let cleanup = Task.detached { [self] in
                try await AgentUIInputs.$owner.withValue(descriptor.id) {
                    try await self.receive(
                        ModelResourceIntent.retire(context.requestID).input(sessionID: self.sessionID))
                }
            }
            do { try await cleanup.value } catch { throw NativeCleanupFailure(errors: [original, error]) }
            throw error
        }
    }
}
