import AgentCore
import Foundation
import FunctionContracts
import StorageCore

/// Camera work owned by VisionPerception; request identity is opaque, never an executable path.
public struct CameraCaptureIntent: Codable, Sendable, Equatable {
    public static let contract = "photography.camera"
    public enum Operation: String, Codable, Sendable {
        case open, close, flip, retry, takePhoto, savePhoto, configure, startRecording,
            stopRecording, saveVideo, ignoreVideo, cancel
        case perceptionOpen, perceptionClose, perceptionFlip, perceptionRetry
        var actionPath: String {
            switch self {
            case .perceptionOpen: "Camera.openVision"
            case .perceptionClose: "Camera.closeVision"
            case .perceptionFlip: "Camera.flipVision"
            case .perceptionRetry: "Camera.retryVision"
            default: "Camera." + rawValue
            }
        }
    }
    public enum Facing: String, Codable, Sendable { case front, back }
    public let recordingID: String?
    public let settings: CameraCaptureSettings?
    public let previewID: String?
    public let facing: Facing?
    public let operation: Operation
    public let requestID: String
    public init(
        _ operation: Operation, facing: Facing? = nil, previewID: String? = nil, settings: CameraCaptureSettings? = nil,
        recordingID: String? = nil, requestID: String
    ) {
        self.settings = settings
        self.recordingID = recordingID
        self.previewID = previewID
        self.facing = facing
        self.operation = operation
        self.requestID = requestID
    }
    public var message: AgentMessage {
        AgentMessage(
            contract: Self.contract, content: self, maximumBytes: 512,
            validate: { intent in
                try intent.settings?.validate()
                guard (intent.operation == .configure) == (intent.settings != nil),
                    [.stopRecording, .saveVideo, .ignoreVideo].contains(intent.operation)
                        == (intent.recordingID != nil),
                    intent.recordingID.map(CameraVideoReceipt.isRecordingReference) ?? true,
                    (intent.operation == .flip || intent.operation == .perceptionFlip) == (intent.facing != nil),
                    intent.previewID == nil || intent.operation == .savePhoto,
                    !intent.requestID.isEmpty, intent.requestID.utf8.count <= 128,
                    intent.previewID.map({ !$0.isEmpty && $0.utf8.count <= 128 }) ?? true
                else {
                    throw CommunicationError.invalidPayload
                }
            })
    }
    public func input(sessionID: String) throws -> AgentInput {
        let payload = InputPayload.observation(message)
        return ProcessingContext(
            requestID: requestID, sessionID: sessionID, source: operation == .cancel ? "runtime" : "user",
            rootID: requestID
        ).input(payload)
    }
}
extension AgentMessage {
    public var cameraCaptureIntent: CameraCaptureIntent? { content(as: CameraCaptureIntent.self) }
}

extension CameraCaptureIntent {
    static func taskMessage(_ signal: AgentTaskSignal) throws -> AgentMessage {
        guard signal.businessContract == Self.contract else { throw CommunicationError.unsupportedContract }
        return try JSONDecoder().decode(Self.self, from: signal.data).message
    }
}
