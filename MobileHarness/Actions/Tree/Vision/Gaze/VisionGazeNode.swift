import FunctionContracts
import Synchronization

@State(fields: .reflected)
public struct GazeTarget: ActionStateReflecting, Sendable {
    public var x: Double = 0
    public var y: Double = 0
}

public struct GazeObservation: Sendable {
    public let sessionID: String
    public let sequence: UInt64
    public let target: GazeTarget
}

@Node(path: "Vision.Gaze", doc: "Vision.Gaze")
public final class VisionGazeNode: Sendable {
    private let facts = Mutex((tracking: false, target: GazeTarget()))
    @State(name: "status")
    public var status: Bool { facts.withLock { $0.tracking } }
    @State(name: "target")
    public var target: GazeTarget { facts.withLock { $0.target } }
    @Event("changed", delivery: .latest) private var changed: Event<GazeObservation>
    @Event("lost") private var lost: Event<String>
    func publish(_ sample: VisionSample, sessionID: String) {
        let position = GazeTarget(x: sample.gaze.x, y: sample.gaze.y)
        let released = facts.withLock { state in
            let released = state.tracking && !sample.tracked
            state = (sample.tracked, position)
            return released
        }
        if released { lost.emit(sessionID) }
        changed.emit(.init(sessionID: sessionID, sequence: sample.observation.sequence, target: position))
    }
    func reset() { facts.withLock { $0 = (false, GazeTarget()) } }
}
