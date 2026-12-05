import AgentCore
import Foundation
import StorageCore

func expectedActionCall(name: String, parameters: [String: String] = [:]) -> ActionCall {
    let path =
        name == "say"
        ? ActionPath(domain: "Speech", module: "Playback", function: "speak")
        : ActionPath(domain: "Expression", module: "", function: name)
    return ActionCall(actionPath: path, parameters: parameters)
}

let fixtureToolID = UUID().uuidString
func expectedPrint(_ text: String) -> AgentOutput {
    .actionCall(
        ActionCall(
            actionPath: .init(domain: "Avatar", module: "", function: "print"),
            parameters: ["text": text]))
}
func normalizeToolID(_ output: AgentOutput) -> AgentOutput {
    guard case .toolCall(let call) = output else { return output }
    return .toolCall(ToolCall(id: fixtureToolID, toolPath: call.toolPath, arguments: call.arguments))
}
func normalizeToolIDs(_ events: [GenerationEvent]) -> [GenerationEvent] {
    events.map {
        guard case .tool(let call) = $0 else { return $0 }
        return .tool(ToolCall(id: fixtureToolID, toolPath: call.toolPath, arguments: call.arguments))
    }
}
