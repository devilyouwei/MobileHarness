import AgentCore
import Foundation
import FunctionContracts
import StorageCore

func expectedActionCall(name: String, parameters: [String: String] = [:]) -> ActionCall {
    let path =
        name == "say"
        ? ActionIdentifier(domain: "Speech", module: "Playback", function: "speak")
        : ActionIdentifier(domain: "Expression", module: "", function: name)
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
    guard case .nodeRequest(let call) = output else { return output }
    return .nodeRequest(NodeInvocation(id: fixtureToolID, request: call.functionRequest))
}
func normalizeToolIDs(_ events: [GenerationEvent]) -> [GenerationEvent] {
    events.map {
        guard case .tool(let call) = $0 else { return $0 }
        return .tool(NodeInvocation(id: fixtureToolID, request: call.functionRequest))
    }
}

// Fixtures may deliberately send invalid paths and arguments to the admission boundary.
extension NodeInvocation {
    init(id: String, fixturePath path: String, arguments: [String: String] = [:]) {
        self.init(id: id, fixturePath: path, scalarArguments: arguments.mapValues(ActionArgumentValue.string))
    }
    init(id: String, fixturePath path: String, scalarArguments: [String: ActionArgumentValue]) {
        let address = ActionIdentifier(path: path) ?? .init(domain: "", module: "", function: path)
        self.init(id: id, request: .init(actionPath: address, scalarArguments: scalarArguments))
    }
}

extension FunctionInvocation {
    init(
        tool: NodeInvocation, context: ActionExecutionContext, attachment: (any Sendable)? = nil, roundID: String? = nil
    ) {
        self.init(
            call: tool.functionRequest, context: context, executionID: tool.id, attachment: attachment, roundID: roundID
        )
    }
}
