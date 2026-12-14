import FunctionContracts

@Node(path: "Vision", doc: "Vision")
public final class VisionActionApp: CapabilityModule, CompiledActionApp {
    let pose: VisionPoseNode
    let gaze = VisionGazeNode()
    @MainActor init(session: VisionSession) { pose = VisionPoseNode(session: session) }
    static var childDefinitions: [ActionNodeDefinition] {
        [VisionPoseNode.nodeDefinition, VisionGazeNode.nodeDefinition]
    }
    public var definitions: [ActionFunction] { pose.nodeFunctions }
    public var appStates: [BoundAppState] { pose.nodeStates + gaze.nodeStates }
    public var appEvents: [BoundNodeEvent] { pose.nodeEvents + gaze.nodeEvents }
    func publish(_ sample: VisionSample, statistics: PoseOverlayPayload.Statistics) {
        guard let id = pose.publish(sample.observation, statistics) else { return }
        gaze.publish(sample, sessionID: id)
    }
}
