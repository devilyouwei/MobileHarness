import Foundation
import FunctionContracts
import UI

final class SettingsView: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.settings
            let s = source.state
            return try ActionStateProjection.snapshot(
                SettingsViewFacts(
                    enabled: s.isEnabled,
                    problem: s.error == nil ? nil : "settingsOperationFailed",
                    loading: s.isLoading,
                    saving: s.isSaving,
                    available: s.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct SettingsViewFacts: ActionStateReflecting {
    let enabled: Bool
    let problem: String?
    let loading: Bool
    let saving: Bool
    let available: Bool
}
