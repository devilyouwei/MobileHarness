import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

@Node(path: "Camera", doc: "Camera")
public final class CameraActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .except(["performAlbum"])

    static func bind(
        vision: VisionContainer?,
        ui: UIContainer?,
        cameraActivity: CameraActivityState?,
        cameraExecution: (@MainActor @Sendable () -> CameraExecutionFacts)?,
        camera: any CameraControlCapability,
        pose: any PosePresentationCapability,
        album: (any PhotoAlbumCapability)?
    ) -> ActionAppBinding {
        .init(
            CameraActionApp.self,
            [
                CameraActionApp(
                    hardware: vision.map { CameraHardware(vision: $0) },
                    view: ui.flatMap { ui in cameraActivity.map { CameraView(ui: ui, activity: $0) } },
                    execution: cameraExecution.map { CameraExecution(read: $0) },
                    capture: CameraCapture(camera: camera),
                    perception: CameraPerception(camera: camera),
                    video: CameraVideo(camera: camera),
                    pose: PoseDisplay(pose: pose),
                    nativeAlbum: album)
            ])
    }

    private let hardwareSource: CameraHardware?
    private let viewSource: CameraView?
    private let executionSource: CameraExecution?
    private let captureSource: CameraCapture?
    private let perceptionSource: CameraPerception?
    private let videoSource: CameraVideo?
    private let poseSource: PoseDisplay?
    private let nativeAlbum: (any PhotoAlbumCapability)?
    init(
        hardware: CameraHardware? = nil,
        view: CameraView? = nil,
        execution: CameraExecution? = nil,
        capture: CameraCapture? = nil,
        perception: CameraPerception? = nil,
        video: CameraVideo? = nil,
        pose: PoseDisplay? = nil,
        nativeAlbum: (any PhotoAlbumCapability)? = nil
    ) {
        self.hardwareSource = hardware
        self.viewSource = view
        self.executionSource = execution
        self.captureSource = capture
        self.perceptionSource = perception
        self.videoSource = video
        self.poseSource = pose
        self.nativeAlbum = nativeAlbum
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "savePhoto", "saveAllPhotos", "takePhoto", "retry", "open", "close", "flip", "configure",
                "loadPreviewImage", "unloadPreviewImage":
                return captureSource != nil
            case "openVision", "closeVision", "retryVision", "flipVision": return perceptionSource != nil
            case "startRecording", "stopRecording", "saveVideo", "ignoreVideo": return videoSource != nil
            case "showPose": return poseSource != nil
            case "performAlbum": return true
            default: return false
            }
        }
    }

    @Action(name: "performAlbum", native: true, timeout: .seconds(120))
    public func performAlbum(_ input: any FunctionInput) async throws {
        try await PhotoAlbumInvocation.perform(input, using: nativeAlbum)
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "hardware": return hardwareSource != nil
            case "presentation": return viewSource != nil
            case "execution": return executionSource != nil
            case "preview": return captureSource != nil
            case "video": return videoSource != nil
            default: return false
            }
        }
    }

    @State(name: "hardware", type: CameraHardwareFacts.stateSchema)
    public func hardware() async throws -> MultimodalContextSnapshot {
        guard let source = hardwareSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "presentation", type: CameraViewFacts.stateSchema)
    public func presentation() async throws -> MultimodalContextSnapshot {
        guard let source = viewSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "execution", type: CameraExecutionFacts.stateSchema)
    public func execution() async throws -> MultimodalContextSnapshot {
        guard let source = executionSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "video", type: .optional(CameraVideoFacts.stateSchema))
    public func video() async throws -> MultimodalContextSnapshot {
        guard let videoSource else { throw ActionExecutionError.invalidInvocation }
        return try await videoSource.snapshot()
    }

    @State(name: "preview", type: .array(.image))
    public func preview() async throws -> MultimodalContextSnapshot {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.preview()
    }

    @Action(
        name: "savePhoto",
        parameters: [.init("previewID", type: .string, required: true)], timeout: .seconds(60))
    public func savePhoto(invocation: any FunctionInput) async throws -> String {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.savePhoto(invocation: invocation)
    }

    @Action(name: "saveAllPhotos", parameters: [], timeout: .seconds(120))
    public func saveAllPhotos(invocation: any FunctionInput) async throws -> String {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.saveAllPhotos(invocation: invocation)
    }

    @Action(name: "takePhoto", timeout: .seconds(50))
    public func takePhoto(delaySeconds: Int?, invocation: any FunctionInput) async throws -> String {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.takePhoto(delaySeconds: delaySeconds, invocation: invocation)
    }

    @Action(name: "retry", parameters: [])
    public func retry(invocation: any FunctionInput) async throws {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        try await source.retry(invocation: invocation)
    }

    @Action(name: "open", parameters: [], timeout: .seconds(60))
    public func open(invocation: any FunctionInput) async throws {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        try await source.open(invocation: invocation)
    }

    @Action(name: "close", parameters: [], timeout: .seconds(60))
    public func close(invocation: any FunctionInput) async throws {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        try await source.close(invocation: invocation)
    }

    @Action(
        name: "flip",
        parameters: [.init("facing", type: .string, required: true)])
    public func flip(invocation: any FunctionInput) async throws -> String {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.flip(invocation: invocation)
    }

    @Action(
        name: "configure",
        parameters: [
            .init("mode", required: false, values: ["photo", "video"]),
            .init("delaySeconds", type: .integer, required: false),
            .init("flash", required: false, values: ["off", "on", "auto"]),
            .init("zoom", type: .number, required: false), .init("durationSeconds", type: .integer, required: false),
        ])
    public func configure(invocation: any FunctionInput) async throws {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        try await source.configure(invocation: invocation)
    }

    @Action(
        name: "loadPreviewImage",
        parameters: [.init("previewID", required: false), .init("previewIDs", required: false)])
    public func loadPreviewImage(invocation: any FunctionInput) async throws -> String {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.loadPreviewImage(invocation: invocation)
    }

    @Action(
        name: "unloadPreviewImage",
        parameters: [.init("previewID", required: true)])
    public func unloadPreviewImage(invocation: any FunctionInput) async throws {
        guard let source = captureSource else { throw ActionExecutionError.invalidInvocation }
        try await source.unloadPreviewImage(invocation: invocation)
    }

    @Action(
        name: "startRecording",
        parameters: [
            .init("durationSeconds", type: .integer, required: false)
        ], timeout: .seconds(120))
    public func startRecording(invocation: any FunctionInput) async throws -> String {
        guard let source = videoSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.startRecording(invocation: invocation)
    }

    @Action(
        name: "stopRecording", parameters: [.init("recordingID")],
        timeout: .seconds(60))
    public func stopRecording(invocation: any FunctionInput) async throws -> String {
        guard let source = videoSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.stopRecording(invocation: invocation)
    }

    @Action(
        name: "saveVideo", parameters: [.init("recordingID")],
        timeout: .seconds(60))
    public func saveVideo(invocation: any FunctionInput) async throws -> String {
        guard let source = videoSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.saveVideo(invocation: invocation)
    }

    @Action(
        name: "ignoreVideo", parameters: [.init("recordingID")],
        timeout: .seconds(30))
    public func ignoreVideo(invocation: any FunctionInput) async throws -> String {
        guard let source = videoSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.ignoreVideo(invocation: invocation)
    }

    @Action(name: "openVision", parameters: [], timeout: .seconds(60))
    public func openVision(invocation: any FunctionInput) async throws {
        guard let source = perceptionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.openVision(invocation: invocation)
    }

    @Action(name: "closeVision", parameters: [], timeout: .seconds(60))
    public func closeVision(invocation: any FunctionInput) async throws {
        guard let source = perceptionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.closeVision(invocation: invocation)
    }

    @Action(name: "retryVision", parameters: [], timeout: .seconds(60))
    public func retryVision(invocation: any FunctionInput) async throws {
        guard let source = perceptionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.retryVision(invocation: invocation)
    }

    @Action(
        name: "flipVision",
        parameters: [.init("facing", type: .string, required: true)])
    public func flipVision(invocation: any FunctionInput) async throws {
        guard let source = perceptionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.flipVision(invocation: invocation)
    }

    @Action(name: "showPose", parameters: [.init("payload")], timeout: .seconds(5))
    public func showPose(invocation: any FunctionInput) async throws {
        guard let source = poseSource else { throw ActionExecutionError.invalidInvocation }
        try await source.showPose(invocation: invocation)
    }

}
