import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

@MainActor final class CameraPosePresenter: PosePresentationCapability {
    private let camera: @MainActor () throws -> any CameraOutputHandling
    init(camera: @escaping @MainActor () throws -> any CameraOutputHandling) { self.camera = camera }
    public func present(_ overlay: Actions.PoseOverlay, sessionID: String) async throws {
        let camera = try self.camera()
        try camera.present(overlay, frame: nil, sessionID: sessionID)
    }
    public func present(_ overlay: Actions.PoseOverlay, invocation: any FunctionInput) async throws {
        let camera = try self.camera()
        try camera.present(
            overlay, frame: (invocation.attachment as? PosePresentationFrame)?.frame,
            sessionID: invocation.context.sessionID)
    }
}
