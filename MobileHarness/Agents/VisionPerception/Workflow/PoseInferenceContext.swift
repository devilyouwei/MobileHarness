import AgentCore

public struct PoseInferenceContext: AgentContextState {
    public var latestFrameSequence: UInt64?
    public var perceptionSessionID: String?
    public init() {}
    public mutating func recoverInterruptedWork() {
        perceptionSessionID = nil
    }
}
