import AgentCore
import FunctionContracts

extension AgentOutput {
    /// Only lifecycle controls retire an input. A round can end while its input stays live.
    var terminalReason: ExecutionEnd.Reason? {
        switch self {
        case .control("agent.finished"): .completed
        case .control("agent.cancelled"): .cancelled
        case .control(let state) where state.hasPrefix("agent.error:"): .failed
        default: nil
        }
    }
}

struct OutputRecordingError: Error, CustomStringConvertible {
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
