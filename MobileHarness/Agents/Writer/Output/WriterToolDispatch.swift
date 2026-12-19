import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    func invokeTool(_ call: NodeInvocation, command: String, input: AgentInput) async throws -> String {
        guard descriptor.capabilities.permits(call) else { throw WriterFailure.invalidOutput }
        if call.functionRequest.actionPath.domain == AgentTask.path {
            return try await invokeTask(call, command: command, input: input)
        }
        return try await dispatchTool(call, command: command, input: input)
    }

    func dispatchTool(_ call: NodeInvocation, command: String, input: AgentInput, requestID: String? = nil)
        async throws -> String
    {
        guard let executionPort else { throw WriterFailure.unavailable }
        let path = call.path
        let args = call.arguments
        sequence += 1
        var output = OutputEnvelope(
            source: .writer, context: input.context, output: .nodeRequest(call), sequence: sequence,
            taskScope: input.taskScope)
        output.modelRequestID = requestID
        let result = try await executionPort.call(output)
        if result.isCancellationOnly { throw CancellationError() }
        guard !result.isError, let response = result.tool else {
            var details = ["tool": path, "command": command]
            details["path"] = args["path"]
            details["dispatchFailure"] = result.failureCode?.rawValue
            details["toolFailureCode"] = result.tool?.failureCode?.rawValue
            if result.failureCode != nil { details["repairable"] = "false" }
            if call.functionRequest.actionPath.domain == "Workspace", let code = result.tool?.failureCode?.rawValue,
                ["emptyTitle", "invalidEntry", "workspaceID", "notOpen"].contains(code)
            {
                details["condition"] = code
                let fields = code == "notOpen" ? ["workspaceID": args["workspaceID"] ?? ""] : [:]
                throw WriterToolFailure(
                    try AgentPrompts.text("Writer/WorkspaceFeedback", code, fields), context: details)
            }
            throw WriterToolFailure(result.failure ?? result.tool?.value ?? "Missing tool response", context: details)
        }
        return response.value
    }
}
