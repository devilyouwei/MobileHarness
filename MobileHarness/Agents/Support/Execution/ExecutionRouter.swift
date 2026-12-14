import AgentCore
import FunctionContracts

/// Classifies the current AgentCore output without executing side effects.
enum ExecutionRouter {
    enum Route {
        case communication(OutgoingAgentMessage)
        case actionsSubmitted(String)
        case roundStarted
        case roundFinished
        case action(ActionCall)
        case actionControl(ActionControl)
        case tool(NodeInvocation)
        case finish
        case cancel
        case observe
    }

    static func route(_ output: AgentOutput) throws -> Route {
        switch output {
        case .communication(let call): .communication(call)
        case .rejectedCall(let rejection): throw rejection
        case .actionsSubmitted(let id): .actionsSubmitted(id)
        case .roundStarted: .roundStarted
        case .roundFinished: .roundFinished
        case .roundAborted: .cancel
        case .actionCall(let token): .action(token)
        case .actionControl(let control): .actionControl(control)
        case .nodeRequest(let call): .tool(call)
        case .control("assistant.finished"), .control("agent.finished"): .finish
        case .control("agent.cancelled"): .cancel
        case .control(let state) where state.hasPrefix("assistant.error:") || state.hasPrefix("agent.error:"): .cancel
        case .control(let state)
        where state.hasPrefix("assistant.historyError:") || state.hasPrefix("agent.historyError:"):
            throw OutputRecordingError(description: state)
        case .control: .observe
        }
    }
}

private struct OutputRecordingError: Error, CustomStringConvertible {
    let description: String
}

public enum OutputValidator {
    public static func validate(_ output: AgentOutput, descriptor: AgentDescriptor, allowContext: Bool = false) throws {
        guard descriptor.outputs.contains(output.kind) else { throw HarnessError.forbiddenOutput }
        switch output {
        case .actionCall(let token):
            guard descriptor.capabilities.permits(token, allowContext: allowContext)
            else { throw HarnessError.forbiddenFunction }
        case .nodeRequest(let call):
            guard descriptor.capabilities.permits(call) else { throw HarnessError.forbiddenTool }
        default: break
        }
    }
}
