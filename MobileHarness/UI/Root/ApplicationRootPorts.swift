#if os(iOS)
    import Foundation
    import SwiftUI

    @MainActor
    public protocol ApplicationSessionProviding: AnyObject {
        var conversation: ConversationState { get }
        var audioDetectionState: AudioDetectionState { get }
        var audioDetectionRequests: UIRequests<AudioDetectionInput, Void> { get }
        var listeningRequests: UIRequests<ListeningInput, Void> { get }
        func speechValidationContent() -> AnyView
        func chatValidationContent() -> AnyView
    }

    @MainActor
    public protocol ApplicationRootProviding: AnyObject {
        var runtimeLog: RuntimeLogState { get }
        var notices: HomeNoticeState { get }
        func retryHomePreparation()
        func interactionActivityChanged()
        func modelRequirementsChanged()
        var startupIssue: String? { get }
        func retry()
        var session: (any ApplicationSessionProviding)? { get }
        var windows: WindowState { get }
        var island: IslandState { get }
        var navigation: NavigationState { get }
        var cameraState: CameraState { get }
        var cameraControls: any CameraControlling { get }
        func startupOverlay() -> AnyView
        func prepareStartupOverlay() async
        func navigationChanged()
        func prepare(progress: @MainActor (String) -> Void) async throws
    }
#endif
