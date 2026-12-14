import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    func runWorkspaceCommand(_ call: NodeInvocation, command: String, input: AgentInput) async throws -> String {
        guard descriptor.capabilities.permits(call) else { throw WriterFailure.invalidOutput }
        guard let executionPort else { throw WriterFailure.unavailable }
        let path = call.path
        let args = call.arguments
        sequence += 1
        let output = OutputEnvelope(
            source: .writer, context: input.context, output: .nodeRequest(call), sequence: sequence,
            taskScope: input.taskScope)
        let result = try await executionPort.call(output)
        if result.isCancellationOnly { throw CancellationError() }
        guard !result.isError, let response = result.tool else {
            var details = ["tool": path, "command": command]
            details["path"] = args["path"]
            details["dispatchFailure"] = result.failureCode?.rawValue
            details["toolFailureCode"] = result.tool?.failureCode?.rawValue
            if result.failureCode != nil { details["repairable"] = "false" }
            throw WriterToolFailure(result.failure ?? result.tool?.value ?? "Missing tool response", context: details)
        }
        return response.value
    }
}
