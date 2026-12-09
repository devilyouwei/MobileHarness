import AgentCore

public struct AssistantSignalPreprocessor: SignalPreprocessor {
    public init() {}
    public func classify(_ input: AgentInput, state: AssistantContextState) throws -> SignalDisposition {
        guard !input.metadata.expired else { throw CommunicationError.expired }
        switch input.payload {
        case .text: return .enqueue(priority: 0)
        case .observation(let message):
            return ["assistant.control", AssistantInterrupt.contract].contains(message.contract)
                ? .control : .enqueue(priority: 0)
        default: throw HarnessError.unsupportedInput
        }
    }
}

extension AssistantContextState {
    public static func preprocess(_ input: AgentInput, state: Self) throws -> SignalDisposition {
        try AssistantSignalPreprocessor().classify(input, state: state)
    }
}
