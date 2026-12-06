import Foundation
import FunctionContracts
import UI

final class WebView: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.web
            return try ActionStateProjection.snapshot(
                WebViewFacts(
                    page: Self.describe(source, windowID: nil),
                    windows: source.sessions.keys.sorted { $0.uuidString < $1.uuidString }.compactMap { id in
                        source.sessions[id].map { Self.describe($0, windowID: source.reference(for: id)) }
                    }))
        }
    }
    @MainActor private static func describe(_ page: WebPageContainer, windowID: String?) -> WebViewPage {
        let value = page.lastObservation
        let remoteURL = value.flatMap { URL(string: $0.url) }.flatMap { url in
            ["http", "https"].contains(url.scheme?.lowercased() ?? "") ? url.absoluteString : nil
        }
        return .init(
            windowID: windowID, url: remoteURL, title: value?.title,
            text: value?.text, diagnostics: value?.diagnostics, loading: page.loading, available: page.isAvailable)
    }
}

@State(fields: .reflected)
struct WebViewFacts: ActionStateReflecting {
    let page: WebViewPage
    let windows: [WebViewPage]
}

@State(fields: .reflected)
struct WebViewPage: ActionStateReflecting {
    let windowID: String?
    let url: String?
    let title: String?
    let text: String?
    let diagnostics: String?
    let loading: Bool
    let available: Bool
}
