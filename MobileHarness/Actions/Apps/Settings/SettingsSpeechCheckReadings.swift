import Foundation
import FunctionContracts
import UI

final class SettingsSpeechCheck: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.diagnostics.speech

            return try ActionStateProjection.snapshot(
                SettingsSpeechCheckFacts(
                    running: source.isRunning,
                    stopping: source.isStopping,
                    available: source.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct SettingsSpeechCheckFacts: ActionStateReflecting {
    let running: Bool
    let stopping: Bool
    let available: Bool
}
