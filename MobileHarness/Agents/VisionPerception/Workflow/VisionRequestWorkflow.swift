import AgentCore
import Foundation
import FunctionContracts
import Gateway
import StorageCore
import UI

extension VisionPerceptionAgent {
    func settleToolReceipt(_ receipt: ExecutionReceipt) async throws {
        try await admission.acquire()
        defer { admission.release() }
        try Task.checkCancellation()
        guard lifecycle == .running, case .toolResult(let value) = receipt.payload else {
            throw HarnessError.notRunning
        }
        var next = camera
        let (output, original) = try next.receiveResult(value, receipt: receipt)
        let requestID = next.requestID
        try await contextRepository.recordExecution(receipt, retainingLast: 4096) {
            $0.state.cameraRequestID = requestID
        }
        guard lifecycle == .running else { throw HarnessError.notRunning }
        camera = next
        try emit(output, input: original, sequence: receipt.causality.sequence)
        processed += 1
    }

    func advanceTransaction(_ input: AgentInput) async throws {
        var input = input
        if case .observation(let message) = input.payload, let signal = message.content(as: AgentTaskSignal.self) {
            if signal.kind == .cancel,
                let original = fixedTaskInputs.values.first(where: { $0.taskScope?.id == signal.scope.id })
            {
                try await taskCoordinator.admitFixedTask(signal, input: input)
                try await contextRepository.update { $0.state.cameraRequestID = nil }
                camera.retire(original.id)
                fixedTaskInputs[original.id] = nil
                try emit(.control("agent.error: task cancelled"), input: original, sequence: 0)
                try await taskCoordinator.reportFixedTask(
                    signal.scope, input: original,
                    result: ToolResult(callID: original.id, value: "Task cancelled", isError: true), status: .cancelled)
                return
            }
            if signal.kind == .cancel
                || signal.businessContract == AgentTaskContent.contract
            {
                try await taskCoordinator.receive(input)
                return
            }
            let fixed = try AgentFixedTaskInput.unwrap(
                signal, input: input, executor: descriptor.id, decode: CameraCaptureIntent.taskMessage)
            guard fixedTaskInputs.count < 32 else { throw CommunicationError.capacityExceeded }
            try await taskCoordinator.admitFixedTask(signal, input: input)
            fixedTaskInputs[fixed.id] = fixed
            input = fixed
        }

        try await admission.acquire()
        defer { admission.release() }
        try Task.checkCancellation()
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        if case .observation(let message) = input.payload, message.cameraCaptureIntent != nil {
            let cleanup: Bool
            if case .observation(let message) = input.payload, message.cameraCaptureIntent?.operation == .cancel {
                cleanup = input.metadata.origin == .local && input.metadata.source == "runtime"
            } else {
                cleanup = false
            }
            guard lifecycle == .running || (lifecycle == .paused && cleanup) else { throw HarnessError.notRunning }
            guard !input.metadata.expired else { throw CommunicationError.expired }
            var next = camera
            let (result, original) = try next.receive(input, rootSessionID: sessionID)
            try await recordRequestSignal(input, cameraRequestID: next.requestID)
            guard lifecycle == .running else { throw HarnessError.notRunning }
            camera = next
            do { try emit(result, input: original, sequence: input.metadata.sequence) } catch {
                if case .nodeRequest(let call) = result { camera.retire(call.id) }
                throw error
            }
            processed += 1
            return
        }
        throw HarnessError.unsupportedInput
    }

}
