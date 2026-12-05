import Foundation
import FunctionContracts
import UI

final class AlbumCatalog: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.album
            let s = source.contextSnapshot()
            return try ActionStateProjection.snapshot(
                AlbumCatalogFacts(
                    content: s.content.rawValue,
                    operation: s.operation?.rawValue,
                    loadedCount: s.loadedCount,
                    hasMore: s.hasMore,
                    loading: source.loading,
                    busy: source.busy,
                    hasLoaded: source.hasLoaded))
        }
    }
}

@State(fields: .reflected)
struct AlbumCatalogFacts: ActionStateReflecting {
    let content: String
    let operation: String?
    let loadedCount: Int
    let hasMore: Bool
    let loading: Bool
    let busy: Bool
    let hasLoaded: Bool
}
