import Actions
import Agents
import Foundation
import FunctionContracts
import UI

@MainActor @available(iOS 27, *)
final class AppCameraAccess: AgentCameraAccess {
    let value: any ActionsCameraAccess
    init(_ value: any ActionsCameraAccess) { self.value = value }
    func pauseVisionForModelMaintenance() async { await value.pauseVisionForModelMaintenance() }
}
@MainActor final class AppDeviceAccess: AgentDeviceAccess {
    let value: any ActionsDeviceAccess
    init(_ value: any ActionsDeviceAccess) { self.value = value }
    var snapshot: BluetoothViewSnapshot { value.snapshot }
}
@MainActor @available(iOS 27, *)
final class AppVoiceLifecycle: AgentVoiceLifecycle {
    let value: VoiceSessionCoordinator
    init(value: VoiceSessionCoordinator) { self.value = value }
    func makeReplies(report: @escaping @Sendable (String, String, any Error) -> Void) -> SpeechReplySession {
        value.makeReplies(report: report)
    }
    func start(perception: any VoicePerceptionHandling, replies: SpeechReplySession) async throws {
        try await value.start(perception: perception, replies: replies)
    }
    func shutdown() async { await value.shutdown() }
    func beginSettingsChange() async { await value.beginSettingsChange() }
    func endSettingsChange() { value.endSettingsChange() }
    func stopVoiceAndWait() async { await value.stopVoiceAndWait() }
    func stopVoice(message: String) { value.stopVoice(message: message) }
}
@MainActor final class AppDetectionControl: AgentDetectionControl {
    let value: AudioDetectionPresentation
    init(value: AudioDetectionPresentation) { self.value = value }
    func stopAndWait() async { await value.stopAndWait() }
}
