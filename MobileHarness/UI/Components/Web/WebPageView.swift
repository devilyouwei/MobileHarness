#if os(iOS)
    import SwiftUI
    import WebKit

    extension WKWebView: PresentationInputExcluded {}

    public struct WebPageView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        private let page: WebPageContainer
        private let subtitle: String?
        public init(page: WebPageContainer, subtitle: String? = nil) {
            self.page = page
            self.subtitle = subtitle
        }
        public var body: some View {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: page.address.hasPrefix("file:") ? "doc.richtext" : "globe")
                    Text(subtitle ?? (page.address.hasPrefix("file:") ? appCopy.text("Local project") : page.address))
                        .font(.caption).lineLimit(1).textSelection(.enabled)
                    Spacer()
                    if page.loading { ProgressView().controlSize(.small) }
                }
                .padding(10).background(.thinMaterial)
                WebSurface(webView: page.webView).id(ObjectIdentifier(page.webView))
                if let failure = page.failure {
                    Text(failure).font(.caption).foregroundStyle(.red).lineLimit(3).padding(8)
                }
            }
            .background(.white)
        }
    }
    private struct WebSurface: UIViewRepresentable {
        let webView: WKWebView
        func makeUIView(context: Context) -> WKWebView { webView }
        func updateUIView(_ uiView: WKWebView, context: Context) {}
    }
#endif
