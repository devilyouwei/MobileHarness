import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    /// Calls an installed Action by canonical path. `command` names the Writer operation in failure evidence.
    func callAction(_ path: String, args: [String: String] = [:], command: String, input: AgentInput) async throws
        -> String
    {
        let capabilities = descriptor.capabilities
        let call: ToolCall
        if let internalTool = capabilities.internalTools.first(where: { $0.path == path }) {
            call = try internalTool.call(args)
        } else {
            guard let alias = capabilities.tools.first(where: { $0.path == path })?.alias else {
                throw WriterFailure.invalidOutput
            }
            call = try capabilities.resolveTool(alias, arguments: args)
        }
        return try await callAction(call, command: command, input: input)
    }

    func callAction(_ call: ToolCall, command: String, input: AgentInput) async throws -> String {
        guard let executionPort else { throw WriterFailure.unavailable }
        let path = call.toolPath
        let args = call.arguments
        sequence += 1
        let output = OutputEnvelope(
            source: .writer, context: input.context, output: .toolCall(call), sequence: sequence,
            taskScope: input.taskScope)
        let result = try await executionPort.callTool(output)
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
