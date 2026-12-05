import Foundation
import FunctionContracts
import UI

final class SettingsResourcesView: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.modelResources
            let s = source.state
            return try ActionStateProjection.snapshot(
                SettingsResourcesViewFacts(
                    itemCount: s.items.count,
                    problem: s.error == nil ? nil : "resourceSettingsOperationFailed",
                    saving: s.saving,
                    available: s.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct SettingsResourcesViewFacts: ActionStateReflecting {
    let itemCount: Int
    let problem: String?
    let saving: Bool
    let available: Bool
}
