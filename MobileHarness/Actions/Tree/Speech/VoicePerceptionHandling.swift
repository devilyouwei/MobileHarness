import Foundation

/// Input lifetime only. This capability cannot operate hardware or render UI.
public protocol VoicePerceptionHandling: Sendable {
    func openCapture(sessionID: String) async throws
    func closeCapture() async
    func startInput(sessionID: String) async throws
    func waitForInput() async throws
    func stopInput() async
    func acquirePlaybackAdmission() async -> Bool
    func resumeListening() async throws
    func isRunning() async -> Bool
    func stop() async
}
