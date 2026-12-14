import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageCore

/// Only outgoing evidence is persisted. The native session owns all frame ordering.
struct VisionPublicationContext: AgentContextState {}

actor VisionEventInput {
    nonisolated let outputs: AsyncStream<OutputEnvelope>
    private let contextRepository: AgentContextRepository<VisionPublicationContext>
    private static let evidenceCapacity = 256
    private let sessionID: String
    private let mailbox: AgentOutputMailbox
    private var lifecycle: AgentLifecycle = .running
    private(set) var gazeReplacements = 0
    private struct Publication: Sendable {
        let observation: PoseObservation
        let parent: AgentInput
    }
    private var pendingPublication: Publication?
    private var publisher: Task<Void, Never>?
    private(set) var publicationReplacements = 0
    private(set) var overlayReplacements = 0

    init(sessionID: String, context: AgentContextRepository<VisionPublicationContext>) {
        self.sessionID = sessionID
        contextRepository = context
        mailbox = AgentOutputMailbox(capacity: 18)
        outputs = mailbox.stream
    }
    nonisolated static func runtimeCapabilities() throws -> CapabilityRegistry {
        try CapabilityRegistry(internalTools: [
            InternalTool(Nodes.Avatar.Members.moveEyes), InternalTool(Nodes.Camera.Members.showPose),
        ])
    }
    func receive(_ event: VisionInput) throws {
        guard lifecycle == .running else { throw CancellationError() }
        switch event {
        case .failed(let issue, let id):
            fail(
                AgentInput(id: id ?? UUID().uuidString, sessionID: sessionID, payload: .event(issue.code)),
                detail: issue.detail, code: issue.code)
        case .result(let sample):
            let pose = sample.observation
            let age = sample.capturedAt.duration(to: .now).components
            let elapsed = Double(age.seconds) + Double(age.attoseconds) / 1e18
            let image = try ImageInput(
                width: pose.width, height: pose.height, attachment: sample.presentation,
                sequence: pose.sequence, timestamp: pose.timestamp, rotation: pose.rotation,
                capturedAt: sample.capturedAt)
            let context = ProcessingContext(
                requestID: sample.id, sessionID: sessionID, generation: sessionID,
                source: "phone.camera", sequence: pose.sequence,
                deadline: sample.capturedAt.advanced(by: .milliseconds(750)))
            let input = context.input(.image(image), capturedAt: ProcessInfo.processInfo.systemUptime - elapsed)
            guard !input.metadata.expired else { return }
            try emit(.nodeRequest(Nodes.Camera.showPose(payload: sample.overlay).identified()), input: input)
            try emit(.nodeRequest(Nodes.Avatar.moveEyes(x: sample.gaze.x, y: sample.gaze.y).identified()), input: input)
            if pendingPublication != nil { publicationReplacements += 1 }
            pendingPublication = Publication(observation: pose, parent: input)
            drainPublication()
        }
    }
    func stop() async {
        lifecycle = .stopped
        pendingPublication = nil
        publisher?.cancel()
        await publisher?.value
        mailbox.close()
    }
    private func drainPublication() {
        guard lifecycle == .running, publisher == nil, pendingPublication != nil else { return }
        publisher = Task { await publishLatest() }
    }
    private func publishLatest() async {
        defer { publisher = nil }
        while lifecycle == .running, let publication = pendingPublication {
            pendingPublication = nil
            if publication.parent.metadata.expired { continue }
            do {
                try Task.checkCancellation()
                try await communicate(.pose(publication.observation), parent: publication.parent)
                try Task.checkCancellation()
                // Optional subscribers own their admission failures; local perception/display continues.
            } catch CommunicationError.noRecipients {
                // Optional business subscribers do not gate local visualization.
            } catch is CancellationError {
                return
            } catch {
                fail(publication.parent, detail: String(describing: error))
                return
            }
        }
    }
    private func fail(_ input: AgentInput, detail: String, code: String = "vision.pose.failed") {
        guard lifecycle != .stopped, lifecycle != .failed else { return }
        lifecycle = .failed
        pendingPublication = nil
        publisher?.cancel()
        mailbox.close(
            terminal: OutputEnvelope(
                source: .visionPerception, context: input.context,
                output: .control("agent.error: pose processing failed"),
                taskScope: input.taskScope,
                failure: AgentFailureDiagnostic(
                    category: .runtime, code: code, detail: detail)))
    }
    /// The producer owns latest-state semantics; transport does not interpret business addresses.
    nonisolated static func outputReplacementKey(_ output: AgentOutput) -> String? {
        switch output {
        case .nodeRequest(let call):
            switch call.path {
            case "Camera.showPose": return "overlay"
            case "Avatar.moveEyes": return "gaze"
            default: return nil
            }
        case .communication(let action)
        where action.target == nil && action.message.contract == "perception.vision.pose.v1":
            return "pose"
        default: return nil
        }
    }
    private func emit(_ output: AgentOutput, input: AgentInput) throws {
        guard case .image(let image) = input.payload else { throw HarnessError.unsupportedInput }
        let key = Self.outputReplacementKey(output)
        let replaced = try mailbox.admit(
            OutputEnvelope(
                source: .visionPerception, context: input.context, output: output, sequence: image.sequence,
                taskScope: input.taskScope, media: key == "overlay" ? image : nil),
            replacing: key)
        if let replaced {
            if case .nodeRequest(let call) = replaced.output, call.path == "Camera.showPose" {
                overlayReplacements += 1
            } else if case .communication = replaced.output {
                publicationReplacements += 1
            } else {
                gazeReplacements += 1
            }
        }
    }

    // MARK: - Communication output

    private func communicate(_ message: AgentMessage, parent: AgentInput) async throws {
        let action = try OutgoingAgentMessage(message: message)
        try await contextRepository.recordOutgoing(action, parent: parent, retainingLast: Self.evidenceCapacity)
        try emit(.communication(action), input: parent)
    }

}
