import Foundation

public enum PresentationCaptureError: String, Error, Sendable {
    case unavailable, unsupportedTarget, timedOut, incompleteCapture, staleSnapshot, unsupportedInput, busy
}

public enum PresentationSwipeDirection: String, Sendable { case up, down }

#if os(iOS)
    import SwiftUI
    import UIKit

    /// App-owned secondary windows that are part of a page capture.
    @MainActor class PresentationOverlayWindow: UIWindow {}

    @MainActor protocol PresentationInputExcluded: AnyObject {}

    @MainActor public struct PresentationSurface {
        let window: UIWindow
        let view: UIView
        let bounds: CGRect
        let pageID: String?
        public var identity: ObjectIdentifier { ObjectIdentifier(view) }

        init?(_ view: UIView, pageID: String? = nil) {
            guard let window = (view as? UIWindow) ?? view.window, !window.isHidden, !view.isHidden,
                window.windowScene?.activationState == .foregroundActive
            else { return nil }
            let bounds = window.convert(view.bounds, from: view).intersection(window.bounds)
            guard !bounds.isNull, bounds.width > 1, bounds.height > 1 else { return nil }
            self.window = window
            self.view = view
            self.bounds = bounds
            self.pageID = pageID
        }

        public func screenshot() throws -> PresentationImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = min(window.screen.scale, 1400 / max(bounds.width, bounds.height))
            let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
            var complete = true
            let image = renderer.image { context in
                context.cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
                for layer in sceneWindows {
                    let frame = window.convert(layer.bounds, from: layer)
                    if frame.intersects(bounds), !layer.drawHierarchy(in: frame, afterScreenUpdates: true) {
                        complete = false
                    }
                }
            }
            guard complete, let pixels = image.cgImage, let data = image.jpegData(compressionQuality: 0.85),
                !data.isEmpty, data.count <= 1_048_576
            else { throw PresentationCaptureError.incompleteCapture }
            return .init(
                data: data, width: pixels.width, height: pixels.height, surface: self,
                controls: controls.mapValues(\.frame), scrollOffsets: scrollOffsets)
        }

        public func tap(_ image: PresentationImage, x: Double, y: Double) throws {
            let point = try livePoint(image, x: x, y: y)
            let matches = image.controls.filter { $0.value.contains(point) }
            guard matches.count == 1, let recorded = matches.first else {
                throw PresentationCaptureError.unsupportedInput
            }
            guard let control = controls[recorded.key], control.frame == recorded.value else {
                throw PresentationCaptureError.staleSnapshot
            }
            guard let hit = window.hitTest(point, with: nil), hit === view || hit.isDescendant(of: view),
                let owner = controller(for: control.view), controller(for: hit) === owner
            else { throw PresentationCaptureError.staleSnapshot }
            control.view.action()
        }

        public func swipe(_ image: PresentationImage, x: Double, y: Double, direction: PresentationSwipeDirection)
            throws
            -> Bool
        {
            let point = try livePoint(image, x: x, y: y)
            guard let target = scrollView(at: point) else {
                throw PresentationCaptureError.unsupportedInput
            }
            guard !target.isDragging, !target.isDecelerating, !target.isTracking, !target.isZooming else {
                throw PresentationCaptureError.busy
            }
            let top = -target.adjustedContentInset.top
            let bottom = max(top, target.contentSize.height + target.adjustedContentInset.bottom - target.bounds.height)
            let visibleHeight =
                target.bounds.height - target.adjustedContentInset.top - target.adjustedContentInset.bottom
            let distance = target.isPagingEnabled ? target.bounds.height : visibleHeight * 0.85
            guard distance.isFinite, distance > 0 else { throw PresentationCaptureError.unsupportedInput }
            let offset = target.contentOffset
            let next = min(bottom, max(top, offset.y + (direction == .up ? distance : -distance)))
            guard abs(next - offset.y) > 0.5 else { return false }
            target.setContentOffset(CGPoint(x: offset.x, y: next), animated: false)
            target.layoutIfNeeded()
            return true
        }

        private var sceneWindows: [UIWindow] {
            let overlays =
                window.windowScene?.windows.filter {
                    $0 is PresentationOverlayWindow && !$0.isHidden && $0.alpha > 0.01
                } ?? []
            return [window] + overlays.sorted { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
        }

        private func livePoint(_ image: PresentationImage, x: Double, y: Double) throws -> CGPoint {
            try Task.checkCancellation()
            guard image.identity == identity, image.bounds == bounds, image.scrollOffsets == scrollOffsets,
                x.isFinite, y.isFinite, (0..<1).contains(x), (0..<1).contains(y)
            else { throw PresentationCaptureError.staleSnapshot }
            let point = CGPoint(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height)
            guard
                !sceneWindows.dropFirst().contains(where: {
                    let local = $0.convert(point, from: window)
                    return $0.hitTest(local, with: nil) != nil
                })
            else { throw PresentationCaptureError.unsupportedInput }
            return point
        }

        private var controls: [ObjectIdentifier: (view: PresentationTapView, frame: CGRect)] {
            var result: [ObjectIdentifier: (view: PresentationTapView, frame: CGRect)] = [:]
            visit(view) { child, frame in
                if let tap = child as? PresentationTapView, tap.enabled,
                    pageID == nil || tap.pageID == pageID || (pageID == "home" && tap.pageID == nil)
                {
                    result[ObjectIdentifier(tap)] = (tap, frame)
                }
            }
            return result
        }

        private var scrollOffsets: [ObjectIdentifier: CGPoint] {
            var result: [ObjectIdentifier: CGPoint] = [:]
            visit(view) { child, _ in
                if let scroll = child as? UIScrollView { result[ObjectIdentifier(scroll)] = scroll.contentOffset }
            }
            return result
        }

        private func scrollView(at point: CGPoint) -> UIScrollView? {
            guard let hit = window.hitTest(point, with: nil), hit === view || hit.isDescendant(of: view) else {
                return nil
            }
            var candidate: UIScrollView?
            var current: UIView? = hit
            while let child = current {
                guard !(child is any PresentationInputExcluded) else { return nil }
                if candidate == nil, let scroll = child as? UIScrollView, scroll.isScrollEnabled,
                    scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom
                        > scroll.bounds.height + 0.5
                {
                    candidate = scroll
                }
                if child === view { return candidate }
                current = child.superview
            }
            return nil
        }

        private func controller(for view: UIView) -> UIViewController? {
            var current: UIResponder? = view
            while let responder = current {
                if let controller = responder as? UIViewController { return controller }
                current = responder.next
            }
            return nil
        }

        private func visit(_ root: UIView, _ operation: (UIView, CGRect) -> Void) {
            var pending: [(UIView, CGRect)] = [(root, bounds)]
            var visited = 0
            while let (child, clip) = pending.popLast(), visited < 4096 {
                visited += 1
                guard !child.isHidden, child.alpha > 0.01, !(child is any PresentationInputExcluded) else { continue }
                let frame = window.convert(child.bounds, from: child).intersection(clip)
                guard !frame.isNull, !frame.isEmpty else { continue }
                operation(child, frame)
                let childClip = child.clipsToBounds ? frame : clip
                for subview in child.subviews.reversed() { pending.append((subview, childClip)) }
            }
        }
    }

    @MainActor public struct PresentationImage {
        public let data: Data
        public let width: Int
        public let height: Int
        fileprivate let identity: ObjectIdentifier
        fileprivate let bounds: CGRect
        fileprivate let controls: [ObjectIdentifier: CGRect]
        fileprivate let scrollOffsets: [ObjectIdentifier: CGPoint]

        fileprivate init(
            data: Data, width: Int, height: Int, surface: PresentationSurface,
            controls: [ObjectIdentifier: CGRect], scrollOffsets: [ObjectIdentifier: CGPoint]
        ) {
            self.data = data
            self.width = width
            self.height = height
            identity = surface.identity
            bounds = surface.bounds
            self.controls = controls
            self.scrollOffsets = scrollOffsets
        }
    }

    @MainActor private final class PresentationTapView: UIView {
        var action: () -> Void = {}
        var enabled = false
        var pageID: String?
    }

    private struct PresentationInputPageKey: EnvironmentKey {
        static let defaultValue: String? = nil
    }

    extension EnvironmentValues {
        var presentationInputPageID: String? {
            get { self[PresentationInputPageKey.self] }
            set { self[PresentationInputPageKey.self] = newValue }
        }
    }

    @MainActor private struct PresentationTapMarker: UIViewRepresentable {
        @Environment(\.isEnabled) private var enabled
        @Environment(\.presentationInputPageID) private var pageID
        let action: () -> Void
        func makeUIView(context: Context) -> UIView {
            let marker = PresentationTapView()
            marker.isUserInteractionEnabled = false
            marker.isAccessibilityElement = false
            return marker
        }
        func updateUIView(_ view: UIView, context: Context) {
            guard let marker = view as? PresentationTapView else { return }
            marker.action = action
            marker.enabled = enabled
            marker.pageID = pageID
        }
    }

    extension View {
        @MainActor func presentationTap(_ action: @escaping () -> Void) -> some View {
            background { PresentationTapMarker(action: action).allowsHitTesting(false) }
        }
    }
#endif
