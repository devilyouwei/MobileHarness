import Foundation
import FunctionContracts
import Synchronization

@State(fields: .reflected)
public struct PoseStatus: ActionStateReflecting, Sendable {
    public var phase: String = "idle"
    public var sourceID: String = ""
    public var sessionID: String = ""
}

@State(fields: .reflected)
public struct PoseStatistics: ActionStateReflecting, Sendable {
    public var inferenceMilliseconds: Double = 0
    public var totalMilliseconds: Double = 0
    public var framesPerSecond: Double = 0
    public var replacements: Int = 0
    public var intervalMilliseconds: Double = 0
}

@State(fields: .reflected)
public struct PoseSummary: ActionStateReflecting, Sendable {
    public var observed: Bool = false
    public var count: Int = 0
}

public struct PoseDetection: Sendable {
    public let sessionID: String
    public let observation: PoseObservation
}

public struct PoseFailure: Sendable {
    public let sessionID: String
    public let code: String
    public let message: String
}

@Node(path: "Vision.Pose", doc: "Vision.Pose")
public final class VisionPoseNode: Sendable {
    @MainActor private weak var session: VisionSession?
    @MainActor init(session: VisionSession) { self.session = session }
    private struct Facts: Sendable {
        var status = PoseStatus()
        var statistics = PoseStatistics()
        var people = PoseSummary()
    }
    private let facts = Mutex(Facts())
    @State(name: "status")
    public var status: PoseStatus { facts.withLock { $0.status } }
    @State(name: "statistics")
    public var statistics: PoseStatistics { facts.withLock { $0.statistics } }
    @State(name: "people")
    public var people: PoseSummary { facts.withLock { $0.people } }
    @Event("started") private var started: Event<String>
    @Event("detected", delivery: .latest) private var detected: Event<PoseDetection>
    @Event("failed") private var failed: Event<PoseFailure>
    @Event("stopped") private var stopped: Event<String>

    @Action(name: "start", native: true, timeout: .seconds(30))
    func start(_ input: any FunctionInput, sourceID: String) async throws -> String {
        try Task.checkCancellation()
        guard let session = await session else { throw VisionInputError.scopeClosed }
        return try await session.start(sourceID: sourceID)
    }
    @Action(name: "stop", native: true, timeout: .seconds(30))
    func stop(_ input: any FunctionInput, sessionID: String) async throws {
        try Task.checkCancellation()
        guard let session = await session else { throw VisionInputError.scopeClosed }
        try await session.stop(sessionID: sessionID)
    }
    func open(sourceID: String, sessionID: String) {
        facts.withLock { $0 = Facts(status: .init(phase: "running", sourceID: sourceID, sessionID: sessionID)) }
        started.emit(sessionID)
    }
    func close(keepSource: Bool = false) {
        let id = facts.withLock { state in
            let old = state.status
            state = Facts()
            if keepSource { state.status = .init(phase: "paused", sourceID: old.sourceID) }
            return old.sessionID
        }
        if !id.isEmpty { stopped.emit(id) }
    }
    func failure(_ failure: VisionDiagnostic) {
        let id = facts.withLock { state -> String? in
            guard state.status.phase == "running" else { return nil }
            state.status.phase = "failed"
            return state.status.sessionID
        }
        if let id { failed.emit(.init(sessionID: id, code: failure.code, message: failure.detail)) }
    }
    func publish(_ observation: PoseObservation, _ metrics: PoseOverlayPayload.Statistics) -> String? {
        let id = facts.withLock { state -> String? in
            guard state.status.phase == "running" else { return nil }
            state.people = .init(observed: true, count: observation.people.count)
            state.statistics = .init(
                inferenceMilliseconds: metrics.inferenceMilliseconds,
                totalMilliseconds: metrics.totalMilliseconds ?? metrics.inferenceMilliseconds,
                framesPerSecond: metrics.framesPerSecond ?? 0, replacements: metrics.replacements,
                intervalMilliseconds: metrics.detectionIntervalMilliseconds ?? 0)
            return state.status.sessionID
        }
        if let id { detected.emit(.init(sessionID: id, observation: observation)) }
        return id
    }
}
