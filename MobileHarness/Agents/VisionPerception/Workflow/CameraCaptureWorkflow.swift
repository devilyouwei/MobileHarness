import Actions
import AgentCore
import Foundation
import StorageCore

/// One camera operation, correlated completion and no native I/O.
struct CameraCaptureWorkflow {
    private struct Pending {
        let requestID: String
        let input: AgentInput
    }
    private var pending: Pending?
    private(set) var lastResult: ToolResult?
    static func runtimeCapabilities(_ capabilities: CapabilityRegistry) throws -> CapabilityRegistry {
        typealias Camera = Nodes.Camera.Members
        let permissions: [InternalTool] = [
            .init(Camera.open), .init(Camera.close), .init(Camera.flip), .init(Camera.retry),
            .init(Camera.takePhoto, optional: []), .init(Camera.savePhoto), .init(Camera.configure),
            .init(Camera.startRecording, optional: []), .init(Camera.stopRecording),
            .init(Camera.saveVideo), .init(Camera.ignoreVideo), .init(Camera.openVision),
            .init(Camera.closeVision), .init(Camera.flipVision), .init(Camera.retryVision),
        ]
        return try capabilities.adding(internalTools: permissions)
    }

    private func tool(_ intent: CameraCaptureIntent) throws -> NodeInvocation {
        typealias Camera = Nodes.Camera
        let id = intent.requestID
        switch intent.operation {
        case .open: return Camera.open().identified(id: id)
        case .close: return Camera.close().identified(id: id)
        case .retry: return Camera.retry().identified(id: id)
        case .perceptionOpen: return Camera.openVision().identified(id: id)
        case .perceptionClose: return Camera.closeVision().identified(id: id)
        case .perceptionRetry: return Camera.retryVision().identified(id: id)
        case .flip, .perceptionFlip:
            guard let facing = intent.facing else { throw CommunicationError.invalidPayload }
            return intent.operation == .flip
                ? Camera.flip(facing: facing.rawValue).identified(id: id)
                : Camera.flipVision(facing: facing.rawValue).identified(id: id)
        case .takePhoto: return Camera.takePhoto().identified(id: id)
        case .savePhoto:
            guard let preview = intent.previewID else { throw CommunicationError.invalidPayload }
            return Camera.savePhoto(previewID: preview).identified(id: id)
        case .configure:
            guard let settings = intent.settings else { throw CommunicationError.invalidPayload }
            return Camera.configure(
                mode: settings.mode, delaySeconds: settings.delaySeconds,
                flash: settings.flash, zoom: settings.zoom, durationSeconds: settings.durationSeconds
            ).identified(id: id)
        case .startRecording: return Camera.startRecording().identified(id: id)
        case .stopRecording, .saveVideo, .ignoreVideo:
            guard let recording = intent.recordingID else { throw CommunicationError.invalidPayload }
            if intent.operation == .stopRecording {
                return Camera.stopRecording(recordingID: recording).identified(id: id)
            }
            if intent.operation == .saveVideo { return Camera.saveVideo(recordingID: recording).identified(id: id) }
            return Camera.ignoreVideo(recordingID: recording).identified(id: id)
        case .cancel: throw CommunicationError.invalidPayload
        }
    }

    var requestID: String? { pending?.requestID }
    mutating func reset() { pending = nil }
    mutating func retire(_ id: String) {
        if pending?.requestID == id { pending = nil }
    }
    mutating func receiveResult(_ result: ToolResult, receipt: ExecutionReceipt) throws -> (AgentOutput, AgentInput) {
        guard
            let active = pending, active.requestID == result.callID, active.input.sessionID == receipt.sessionID,
            active.input.id == receipt.causality.inputID
        else { throw CommunicationError.invalidPayload }
        pending = nil
        lastResult = result
        return (
            .control(result.isError ? "visionPerception.camera.failed" : "visionPerception.camera.finished"),
            active.input
        )
    }
    mutating func receive(_ input: AgentInput, rootSessionID: String) throws -> (AgentOutput, AgentInput) {
        switch input.payload {
        case .observation(let message):
            guard message.contract == CameraCaptureIntent.contract, let intent = message.cameraCaptureIntent,
                input.metadata.contract == CameraCaptureIntent.contract, input.metadata.version == 1
            else { throw CommunicationError.invalidPayload }
            try input.validate(message)
            if intent.operation == .cancel {
                guard input.metadata.origin == .local, input.metadata.source == "runtime",
                    input.sessionID == rootSessionID, input.id == intent.requestID,
                    pending == nil || pending?.requestID == intent.requestID
                else { throw CommunicationError.unauthorized }
                pending = nil
                return (.control("visionPerception.camera.cancelled"), input)
            }
            let human =
                input.metadata.origin == .local && input.metadata.incarnation == nil
                && input.metadata.source == "user" && input.sessionID == rootSessionID
            let assistant =
                input.metadata.origin == .agent && input.metadata.incarnation != nil
                && input.metadata.source == AgentID.assistant.rawValue
            guard human || assistant else { throw CommunicationError.unauthorized }
            guard pending == nil else { throw CommunicationError.capacityExceeded }
            let call = try tool(intent)
            pending = Pending(requestID: intent.requestID, input: input)
            return (.nodeRequest(call), input)
        default: throw CommunicationError.invalidPayload
        }
    }
}
