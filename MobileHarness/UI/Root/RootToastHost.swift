#if os(iOS)
    import SwiftUI
    import UIKit

    /// A single scene-local notice stays visible over navigation and sheets without taking input focus.
    struct RootToastHost: UIViewRepresentable {
        let text: String
        let tone: HomeNotice.Tone

        func makeUIView(context: Context) -> Anchor { Anchor() }
        func updateUIView(_ view: Anchor, context: Context) {
            view.content = Content(text: text, tone: tone)
        }
        static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.content = nil }

        struct Content: View {
            let text: String
            let tone: HomeNotice.Tone

            var body: some View {
                Label(text, systemImage: tone == .error ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 56)
                    .accessibilityIdentifier("application.transientToast")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }

        @MainActor final class Anchor: UIView {
            var content: Content? { didSet { updateWindow() } }
            private var overlay: UIWindow?
            private var host: UIHostingController<Content>?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                updateWindow()
            }

            private func updateWindow() {
                guard let scene = window?.windowScene, let content else {
                    overlay?.isHidden = true
                    overlay?.rootViewController = nil
                    overlay = nil
                    host = nil
                    return
                }
                if overlay?.windowScene === scene, let host {
                    host.rootView = content
                    return
                }
                let host = UIHostingController(rootView: content)
                host.view.backgroundColor = .clear
                let overlay = PresentationOverlayWindow(windowScene: scene)
                overlay.windowLevel = .normal + 1
                overlay.backgroundColor = .clear
                overlay.isUserInteractionEnabled = false
                overlay.rootViewController = host
                self.host = host
                self.overlay = overlay
                overlay.isHidden = false
            }
        }
    }
#endif
