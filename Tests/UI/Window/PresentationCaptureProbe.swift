#if PRESENTATION_CAPTURE_PROBE && os(iOS)
    import Metal
    import SwiftUI
    import UIKit
    import WebKit

    @main
    @MainActor final class PresentationCaptureProbe: UIResponder, UIApplicationDelegate {
        func application(
            _ application: UIApplication, configurationForConnecting session: UISceneSession,
            options: UIScene.ConnectionOptions
        ) -> UISceneConfiguration {
            let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
            configuration.delegateClass = CaptureProbeScene.self
            return configuration
        }
    }

    @MainActor final class CaptureProbeScene: UIResponder, UIWindowSceneDelegate, WKNavigationDelegate {
        var window: UIWindow?
        private var overlay: UIWindow?
        private let web = WKWebView(frame: .zero)
        private let metal = CaptureProbeMetalView()
        private let native = UIView()
        private let toast = UIView()
        private let scroll = UIScrollView()
        private weak var tap: UIView?
        private var activations = 0
        private var settingsOpened = false
        private var task: Task<Void, Never>?

        func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
            guard let scene = scene as? UIWindowScene else { return }
            let controller = UIViewController()
            controller.view.backgroundColor = .black
            let stack = UIStackView(arrangedSubviews: [native, web, metal])
            stack.axis = .vertical
            stack.distribution = .fillEqually
            stack.spacing = 16
            stack.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(stack)
            let safeArea = controller.view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 24),
                stack.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -24),
            ])
            native.backgroundColor = .red
            native.addSubview(scroll)
            scroll.frame = CGRect(x: 0, y: 0, width: 72, height: 72)
            scroll.contentSize = CGSize(width: 72, height: 240)
            let stripe = UIView(frame: CGRect(x: 0, y: 0, width: 72, height: 45))
            stripe.backgroundColor = .orange
            scroll.addSubview(stripe)
            let activate: () -> Void = { [weak self] in self?.activations += 1 }
            let tapHost = UIHostingController(
                rootView: Button("Tap", action: activate)
                    .frame(width: 50, height: 44).presentationTap(activate))
            controller.addChild(tapHost)
            let tapView = tapHost.view!
            tapView.frame = CGRect(x: 90, y: 0, width: 50, height: 44)
            native.addSubview(tapView)
            tapHost.didMove(toParent: controller)
            tap = tapView
            let settings = UIHostingController(rootView: Button("Settings") { self.settingsOpened = true })
            controller.addChild(settings)
            settings.view.frame = CGRect(x: 155, y: 0, width: 90, height: 44)
            native.addSubview(settings.view)
            settings.didMove(toParent: controller)
            metal.backgroundColor = .black
            let appWindow = UIWindow(windowScene: scene)
            appWindow.rootViewController = controller
            window = appWindow
            appWindow.makeKeyAndVisible()

            // An App-owned overlay has its own hierarchy, as do the production Island and Toast.
            let overlayWindow = PresentationOverlayWindow(windowScene: scene)
            let overlayController = UIViewController()
            overlayController.view.backgroundColor = .clear
            toast.backgroundColor = .yellow
            overlayController.view.addSubview(toast)
            toast.frame = CGRect(x: 8, y: 8, width: 54, height: 54)
            overlayWindow.rootViewController = overlayController
            overlayWindow.windowLevel = .normal + 1
            overlayWindow.isUserInteractionEnabled = false
            overlayWindow.isHidden = false
            overlay = overlayWindow

            web.navigationDelegate = self
            web.loadHTMLString(
                "<meta name='viewport' content='width=device-width'><body style='background:#00ff00'>", baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard task == nil else { return }
            task = Task {
                do {
                    let first = try await capture(
                        pass: "initial", metalColor: .init(red: 0, green: 0, blue: 1, alpha: 1),
                        expected: ["native": [255, 0, 0], "web": [0, 255, 0], "metal": [0, 0, 255]])
                    try await web.evaluateJavaScript("document.body.style.background = '#ff00ff'; null")
                    native.backgroundColor = .cyan
                    let second = try await capture(
                        pass: "updated", metalColor: .init(red: 1, green: 1, blue: 1, alpha: 1),
                        expected: ["native": [0, 255, 255], "web": [255, 0, 255], "metal": [255, 255, 255]])
                    let interaction = try await checkProductionCaptureAndInput()
                    try writeJSON(["initial": first, "updated": second, "production": interaction])
                } catch {
                    try? writeJSON(["error": String(describing: error)])
                }
            }
        }

        private func checkProductionCaptureAndInput() async throws -> [String: Any] {
            guard let window, let tap, let page = PresentationSurface(window),
                let pane = PresentationSurface(native)
            else {
                throw ProbeFailure.unavailable
            }
            let full = try page.screenshot()
            let crop = try pane.screenshot()
            guard let pageImage = UIImage(data: full.data), let paneImage = UIImage(data: crop.data) else {
                throw ProbeFailure.interactionFailed
            }
            var pagePixels: [String: [UInt8]] = [:]
            for (name, view) in [("native", native), ("web", web), ("metal", metal), ("overlay", toast)] {
                let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
                guard let source = view.window else { throw ProbeFailure.unavailable }
                let point = window.convert(view.convert(center, to: source), from: source)
                pagePixels[name] = pixel(
                    in: pageImage,
                    at: .init(
                        x: (point.x - page.bounds.minX) / page.bounds.width * pageImage.size.width,
                        y: (point.y - page.bounds.minY) / page.bounds.height * pageImage.size.height))
            }
            let panePixels = [
                "native": pixel(in: paneImage, at: .init(x: paneImage.size.width / 2, y: paneImage.size.height / 2))
            ]
            guard
                matches(
                    pagePixels,
                    expected: [
                        "native": [0, 255, 255], "web": [255, 0, 255], "metal": [255, 255, 255],
                        "overlay": [255, 255, 0],
                    ]), matches(panePixels, expected: ["native": [0, 255, 255]])
            else {
                throw ProbeFailure.compositionMismatch
            }
            let tapCenter = CGPoint(x: tap.frame.midX / native.bounds.width, y: tap.frame.midY / native.bounds.height)
            try pane.tap(crop, x: tapCenter.x, y: tapCenter.y)
            let origin = CGPoint(
                x: scroll.frame.midX / native.bounds.width, y: scroll.frame.midY / native.bounds.height)
            let moved = try pane.swipe(crop, x: origin.x, y: origin.y, direction: .up)
            var staleRejected = false
            do { _ = try pane.swipe(crop, x: origin.x, y: origin.y, direction: .up) } catch PresentationCaptureError
                .staleSnapshot
            { staleRejected = true }
            let afterUp = try pane.screenshot()
            let movedBack = try pane.swipe(afterUp, x: origin.x, y: origin.y, direction: .down)
            let atStart = try pane.screenshot()
            let atBoundary = try !pane.swipe(atStart, x: origin.x, y: origin.y, direction: .down)
            guard activations == 1, moved, staleRejected, movedBack, atBoundary,
                crop.width < full.width || crop.height < full.height
            else { throw ProbeFailure.interactionFailed }
            do {
                try pane.tap(atStart, x: 200 / native.bounds.width, y: 22 / native.bounds.height)
                throw ProbeFailure.interactionFailed
            } catch PresentationCaptureError.unsupportedInput {}
            guard !settingsOpened, let controller = window.rootViewController else {
                throw ProbeFailure.interactionFailed
            }
            await withCheckedContinuation { done in
                controller.present(UIViewController(), animated: false) { done.resume() }
            }
            guard PresentationSurface(native) == nil else { throw ProbeFailure.interactionFailed }
            do {
                try pane.tap(atStart, x: tapCenter.x, y: tapCenter.y)
                throw ProbeFailure.interactionFailed
            } catch PresentationCaptureError.staleSnapshot {}
            do {
                _ = try pane.screenshot()
                throw ProbeFailure.interactionFailed
            } catch PresentationCaptureError.unavailable {}
            try full.data.write(to: documents.appendingPathComponent("production-page.jpg"), options: .atomic)
            try crop.data.write(to: documents.appendingPathComponent("production-window.jpg"), options: .atomic)
            return [
                "manualSettingsRejected": !settingsOpened, "modalRejected": true,
                "tapCount": activations, "scrollUp": moved, "scrollDown": movedBack,
                "staleRejected": staleRejected, "boundary": atBoundary,
                "pagePixels": pagePixels, "windowPixels": panePixels,
                "pageSize": [full.width, full.height], "windowSize": [crop.width, crop.height],
            ]
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            try? writeJSON(["error": String(describing: error)])
        }

        func sceneDidDisconnect(_ scene: UIScene) {
            task?.cancel()
        }

        private func capture(pass: String, metalColor: MTLClearColor, expected: [String: [Int]]) async throws
            -> [String: Any]
        {
            guard let window, let overlay, let scene = window.windowScene else { throw ProbeFailure.unavailable }
            let deadline = ContinuousClock.now + .seconds(5)
            while scene.activationState != .foregroundActive || !metal.render(color: metalColor) {
                guard ContinuousClock.now < deadline else { throw ProbeFailure.unavailable }
                try await Task.sleep(for: .milliseconds(50))
            }
            // Let the already submitted GPU and WebKit updates reach the visible fixture.
            try await Task.sleep(for: .milliseconds(500))
            guard scene.activationState == .foregroundActive else { throw ProbeFailure.unavailable }

            func render(_ windows: [UIWindow]) -> (UIImage, Bool) {
                let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
                var complete = true
                let image = renderer.image { _ in
                    for layer in windows {
                        let bounds = window.convert(layer.bounds, from: layer)
                        if !layer.drawHierarchy(in: bounds, afterScreenUpdates: true) { complete = false }
                    }
                }
                return (image, complete)
            }

            let (host, hostComplete) = render([window])
            let (composed, composedComplete) = render([window, overlay])
            guard let hostBytes = host.pngData(), let composedBytes = composed.pngData() else {
                throw ProbeFailure.unavailable
            }
            try hostBytes.write(to: documents.appendingPathComponent("\(pass)-host.png"), options: .atomic)
            try composedBytes.write(to: documents.appendingPathComponent("\(pass)-composed.png"), options: .atomic)
            let markers = [("native", native), ("web", web), ("metal", metal), ("overlay", toast)]
            func readMarkers(from image: UIImage) -> [String: [UInt8]] {
                Dictionary(
                    uniqueKeysWithValues: markers.map { name, view in
                        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
                        guard let source = view.window else { return (name, []) }
                        let location = window.convert(view.convert(center, to: source), from: source)
                        return (name, pixel(in: image, at: location))
                    })
            }
            let hostPixels = readMarkers(from: host)
            let composedPixels = readMarkers(from: composed)
            var composedExpected = expected
            composedExpected["overlay"] = [255, 255, 0]
            return [
                "hostComplete": hostComplete, "composedComplete": composedComplete,
                "hostPixels": hostPixels, "composedPixels": composedPixels,
                "hostMarkersMatch": matches(hostPixels, expected: expected),
                "composedMarkersMatch": matches(composedPixels, expected: composedExpected),
            ]
        }

        private func matches(_ pixels: [String: [UInt8]], expected: [String: [Int]]) -> Bool {
            expected.allSatisfy { name, channels in
                guard let pixel = pixels[name], pixel.count == 4 else { return false }
                return zip(pixel, channels).allSatisfy { abs(Int($0) - $1) <= 12 }
            }
        }

        private var documents: URL { URL.documentsDirectory }

        private func writeJSON(_ evidence: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: evidence, options: .prettyPrinted)
            try data.write(to: documents.appendingPathComponent("capture-probe.json"), options: .atomic)
        }

        private func pixel(in image: UIImage, at point: CGPoint) -> [UInt8] {
            let rect = CGRect(x: point.x * image.scale, y: point.y * image.scale, width: 1, height: 1).integral
            guard let pixel = image.cgImage?.cropping(to: rect) else { return [] }
            var rgba = [UInt8](repeating: 0, count: 4)
            let converted = rgba.withUnsafeMutableBytes { bytes in
                guard
                    let context = CGContext(
                        data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    )
                else { return false }
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            return converted ? rgba : []
        }

        private enum ProbeFailure: Error { case unavailable, interactionFailed, compositionMismatch }
    }

    @MainActor private final class CaptureProbeMetalView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        private let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()

        func render(color: MTLClearColor) -> Bool {
            guard bounds.width >= 1, bounds.height >= 1, let queue, let layer = layer as? CAMetalLayer else {
                return false
            }
            layer.device = queue.device
            layer.drawableSize = CGSize(
                width: bounds.width * contentScaleFactor, height: bounds.height * contentScaleFactor)
            guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else { return false }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = color
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
            encoder.endEncoding()
            command.present(drawable)
            command.commit()
            return true
        }
    }
#endif
