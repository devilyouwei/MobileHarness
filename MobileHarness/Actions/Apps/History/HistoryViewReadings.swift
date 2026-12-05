import Foundation
import FunctionContracts
import UI

final class HistoryView: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.history
            let s = source.state
            return try ActionStateProjection.snapshot(
                HistoryViewFacts(
                    busy: s.isBusy,
                    refreshing: s.isRefreshing,
                    hasMore: s.hasMoreArchives,
                    available: s.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct HistoryViewFacts: ActionStateReflecting {
    let busy: Bool
    let refreshing: Bool
    let hasMore: Bool
    let available: Bool
}
