import Foundation

/// All placement stays in UI. A single rounded rectangle grows; no custom neck or hardware mask artwork.
struct IslandPlacement: Equatable, Sendable {
    let compact: CGRect
    let frame: CGRect
    let header: CGRect
    /// Black artwork is independent of the full-width status/content container.
    var isExpanded: Bool { frame.height > compact.height }
    var background: CGRect { isExpanded ? frame : compact }
    /// The compact clipping shell also contains system status. Start expansion at the visible pill
    /// so both the shell and its glass can travel past the final width together.
    static func visibleFrame(shell: CGRect, backdrop: CGRect) -> CGRect {
        backdrop.offsetBy(dx: shell.minX, dy: shell.minY)
    }

    static func cornerRadius(for size: CGSize) -> CGFloat {
        min(50, min(size.width, size.height) / 2)
    }
    static func opaqueHeight(for height: CGFloat) -> CGFloat {
        min(height, max(IslandCompactMetrics.height, height * 0.38))
    }
    // Option B reserves only the compact header (~37 pt) above the detail and 28 pt below.
    // For equal insets (option A), set detailBottom to IslandCompactMetrics.height.
    static let detailBottom: CGFloat = 28
    static let detailInset: CGFloat = 24
    static let indicatorWidth: CGFloat = 24
    static let detailSpacing: CGFloat = 10
    static let thumbnailSize: CGFloat = 56

    static func shellWidth(viewportWidth: CGFloat) -> CGFloat {
        min(420, max(1, viewportWidth - 32))
    }

    static func textWidth(viewportWidth: CGFloat, hasThumbnail: Bool) -> CGFloat {
        let row = shellWidth(viewportWidth: viewportWidth) - 2 * detailInset
        let thumbnail = hasThumbnail ? thumbnailSize + detailSpacing : 0
        return max(40, row - indicatorWidth - detailSpacing - thumbnail)
    }

    let protected: CGRect?
    let leadingSlot: CGRect
    let trailingSlot: CGRect?
    let contentTop: Double
    /// Keep the SwiftUI header's canvas stable as indicators change width. UIKit moves
    /// its origin opposite to the animated shell, preserving scene-space alignment.
    func headerCanvas(viewport: CGSize, shell: CGRect) -> CGRect {
        CGRect(
            x: -shell.minX, y: -shell.minY + header.minY - compact.minY,
            width: viewport.width, height: viewport.height)
    }
    static func resolve(
        viewport: CGSize, safeTop: Double, safeBottom: Double, expanded: Bool, detailHeight: Double,
        hasSecondary: Bool = true, primaryWidth: CGFloat = IslandCompactMetrics.slotWidth,
        secondaryWidth: CGFloat = IslandCompactMetrics.slotWidth
    ) -> Self {
        let attached =
            safeTop >= 51 && viewport.height > viewport.width && viewport.width >= 390 && viewport.width < 600
        let metricsHeight = IslandCompactMetrics.height
        let slot = primaryWidth
        let padding = IslandCompactMetrics.outerPadding
        let top = attached ? max(8, safeTop - metricsHeight - IslandCompactMetrics.safeAreaBottomGap) : safeTop + 8
        let shield =
            attached
            ? CGRect(
                x: (viewport.width - IslandCompactMetrics.housingWidth) / 2,
                y: top, width: IslandCompactMetrics.housingWidth, height: metricsHeight) : nil
        let compact: CGRect
        if let shield {
            compact = CGRect(
                x: shield.minX - padding - slot, y: top,
                width: shield.width + padding + slot + (hasSecondary ? padding + secondaryWidth : 0),
                height: metricsHeight)
        } else {
            let businessWidth = hasSecondary ? padding * 2 + slot + secondaryWidth + 12 : 44
            compact = CGRect(
                x: (viewport.width - businessWidth) / 2, y: top, width: businessWidth, height: metricsHeight)
        }
        let header = compact
        let leading = CGRect(
            x: shield.map { $0.minX - slot } ?? (compact.minX + (hasSecondary ? padding : (compact.width - slot) / 2)),
            y: header.minY, width: slot, height: metricsHeight)
        let trailing =
            hasSecondary
            ? CGRect(
                x: shield?.maxX ?? (compact.maxX - padding - secondaryWidth),
                y: header.minY, width: secondaryWidth, height: metricsHeight) : nil
        let contentTop = metricsHeight
        let width = shellWidth(viewportWidth: viewport.width)
        let height = min(
            max(metricsHeight, viewport.height - top - safeBottom - 8),
            contentTop + min(180, max(44, detailHeight)) + Self.detailBottom)
        let frame = CGRect(
            x: (viewport.width - width) / 2, y: top, width: width,
            height: expanded ? height : metricsHeight)
        return .init(
            compact: compact, frame: frame, header: header, protected: shield, leadingSlot: leading,
            trailingSlot: trailing,
            contentTop: contentTop)
    }
}

/// Deliberate upward swipe only; shared by the entire expanded surface, independent of its content.
enum IslandInteraction {
    /// The central black housing is part of the interactive pill, not a touch exclusion.
    static func contains(_ point: CGPoint, frame: CGRect) -> Bool {
        guard frame.contains(point) else { return false }
        let radius = IslandPlacement.cornerRadius(for: frame.size)
        let x = min(max(point.x, frame.minX + radius), frame.maxX - radius)
        let y = min(max(point.y, frame.minY + radius), frame.maxY - radius)
        return hypot(point.x - x, point.y - y) <= radius
    }

    static func shouldCollapse(translation: CGSize) -> Bool {
        translation.height <= -36 && -translation.height > abs(translation.width) * 1.5
    }
}

#if os(iOS)
    import SwiftUI
    import UIKit

    /// Scene-local renderer. Business callers use IslandState/IslandContent, never placement or animation knobs.
    struct IslandHost: UIViewRepresentable {
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        let state: IslandState
        let revision: UInt64
        let available: Bool
        let status: IslandDeviceStatus
        let statusDate: Date
        init(state: IslandState) {
            self.state = state
            revision = state.localRevision
            available = state.available && state.sceneActive
            status = state.statusBar.value
            statusDate = state.statusBar.date
        }
        func makeUIView(context: Context) -> IslandAnchor { IslandAnchor() }
        func updateUIView(_ view: IslandAnchor, context: Context) {
            view.update(state, reduceTransparency: reduceTransparency)
        }
        static func dismantleUIView(_ view: IslandAnchor, coordinator: ()) { view.detach() }
    }

    @MainActor final class IslandOverlayWindow: PresentationOverlayWindow {
        weak var renderer: IslandAnchor?
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard renderer?.accepts(point) == true else { return nil }
            return super.hitTest(point, with: event)
        }
    }
    @MainActor final class IslandOverlayController: UIViewController {
        weak var renderer: IslandAnchor?
        override var prefersStatusBarHidden: Bool { true }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            renderer?.render()
        }
    }
    extension IslandPlacement {
        fileprivate static func corners(for size: CGSize) -> UICornerConfiguration {
            .uniformCorners(radius: .fixed(cornerRadius(for: size)))
        }
    }

    private final class IslandShade: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
    }

    /// A solid cover animates instead of changing the opacity of live glass or its ancestors.
    private final class IslandBackdrop: UIView {
        private let glass = UIVisualEffectView(effect: UIGlassEffect(style: .clear))
        private let band = UIView()
        private let shade = IslandShade()
        private let cover = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            layer.cornerCurve = .continuous
            band.backgroundColor = .black
            cover.backgroundColor = .black
            if let gradient = shade.layer as? CAGradientLayer {
                gradient.colors = [1.0, 0.91, 0.68, 0.43, 0.08].map { UIColor.black.withAlphaComponent($0).cgColor }
                gradient.locations = [0, 0.20, 0.50, 0.82, 1]
            }
            for view in [glass, band, shade, cover] {
                view.isUserInteractionEnabled = false
                addSubview(view)
            }
            reset()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        func place(_ rect: CGRect) {
            frame = rect
            let corners = IslandPlacement.corners(for: rect.size)
            cornerConfiguration = corners
            glass.cornerConfiguration = corners
            glass.frame = bounds
            let height = IslandPlacement.opaqueHeight(for: bounds.height)
            band.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
            shade.frame = CGRect(x: 0, y: height, width: bounds.width, height: bounds.height - height)
            cover.frame = bounds
        }

        var visibleCover: CGFloat { CGFloat(cover.layer.presentation()?.opacity ?? cover.layer.opacity) }
        func prepare(coverAlpha: CGFloat, style: IslandBackgroundStyle) {
            cover.alpha = coverAlpha
            if style == .gradientGlass { glass.isHidden = false }
        }
        func transition(to style: IslandBackgroundStyle) {
            cover.alpha = style == .black ? 1 : 0
        }
        func reset() {
            cover.alpha = 1
            glass.isHidden = true
        }
    }

    @MainActor final class IslandAnchor: UIView {
        private weak var state: IslandState?
        private var overlay: IslandOverlayWindow?
        private var controller: IslandOverlayController?
        private var hosting: UIHostingController<IslandLocalBody>?
        private var headerHosting: UIHostingController<IslandLocalHeader>?
        private let surface = UIView()
        private let backdrop = IslandBackdrop(frame: .zero)
        private var reduceTransparency = false
        private var backgroundStyle = IslandBackgroundStyle.black
        private let statusBar = IslandStatusBarView()
        private var viewport = CGSize.zero
        private var animator: UIViewPropertyAnimator?
        private var animationID = UUID()
        private var lastRevision: UInt64?
        private var lastGeneration: UUID?
        private var placement: IslandPlacement?
        private var safeTop = 0.0
        private var closing = false
        private var isRendering = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { render() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            render()
        }
        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            render()
        }
        func update(_ state: IslandState, reduceTransparency: Bool) {
            self.reduceTransparency = reduceTransparency
            self.state = state
            render()
        }
        func detach() {
            animationID = UUID()
            animator?.stopAnimation(true)
            animator = nil
            overlay?.isHidden = true
            hosting?.willMove(toParent: nil)
            hosting?.view.removeFromSuperview()
            hosting?.removeFromParent()
            headerHosting?.willMove(toParent: nil)
            headerHosting?.view.removeFromSuperview()
            headerHosting?.removeFromParent()
            headerHosting = nil
            backdrop.reset()
            backgroundStyle = .black
            surface.removeFromSuperview()
            statusBar.removeFromSuperview()
            overlay?.rootViewController = nil
            overlay = nil
            controller = nil
            hosting = nil
            placement = nil
            closing = false
            lastRevision = nil
            lastGeneration = nil
            state?.localDetached()
        }
        func accepts(_ point: CGPoint) -> Bool {
            guard let state, state.available, state.sceneActive,
                !state.holdsExpandedShell, state.localContent != nil, placement != nil
            else {
                return false
            }
            let container = surface.layer.presentation()?.frame ?? surface.frame
            let background = backdrop.layer.presentation()?.frame ?? backdrop.frame
            let frame = IslandPlacement.visibleFrame(shell: container, backdrop: background)
            return IslandInteraction.contains(point, frame: frame)
        }
        private func placeSurface(_ frame: CGRect) {
            surface.frame = frame
            surface.cornerConfiguration = IslandPlacement.corners(for: frame.size)
        }
        private func close(_ state: IslandState) {
            guard !closing else { return }
            guard overlay != nil, let placement else {
                state.localCompleted(generation: state.generation, revision: state.localRevision)
                return
            }
            closing = true
            let current = surface.layer.presentation()?.frame ?? surface.frame
            let currentHeader = headerHosting?.view.layer.presentation()?.frame ?? headerHosting?.view.frame
            let statusVisual = statusBar.visualState
            let currentBackground = backdrop.layer.presentation()?.frame ?? backdrop.frame
            let cover = backdrop.visibleCover
            animator?.stopAnimation(true)
            placeSurface(current)
            backdrop.place(currentBackground)
            backdrop.prepare(coverAlpha: cover, style: .black)
            if let currentHeader { headerHosting?.view.frame = currentHeader }
            statusBar.frame = IslandStatusBarLayout.contentFrame(viewport: viewport, shell: current)
            statusBar.restore(statusVisual)
            let generation = state.generation
            let revision = state.localRevision
            let token = UUID()
            animationID = token
            let animator = UIViewPropertyAnimator(
                duration: UIAccessibility.isReduceMotionEnabled ? 0.12 : 0.26, curve: .easeOut
            ) {
                self.placeSurface(
                    placement.protected ?? placement.compact.insetBy(dx: min(12, placement.compact.width / 4), dy: 0))
                self.backdrop.place(self.surface.bounds)
                self.backdrop.transition(to: .black)
                self.headerHosting?.view.frame = IslandStatusBarLayout.contentFrame(
                    viewport: self.viewport, shell: self.surface.frame)
                self.statusBar.frame = IslandStatusBarLayout.contentFrame(
                    viewport: self.viewport, shell: self.surface.frame)
                self.hosting?.view.alpha = 0
                self.headerHosting?.view.alpha = 0
            }
            animator.addCompletion { [weak self, weak state] position in
                guard let self, self.animationID == token, position == .end else { return }
                self.detach()
                self.surface.alpha = 1
                state?.localCompleted(generation: generation, revision: revision)
            }
            self.animator = animator
            animator.startAnimation()
        }
        func render() {
            guard !isRendering else {
                setNeedsLayout()
                return
            }
            isRendering = true
            defer { isRendering = false }
            guard let state, let source = window, let scene = source.windowScene, state.available, state.sceneActive
            else {
                if overlay != nil { detach() }
                return
            }
            if state.holdsExpandedShell, overlay != nil { return }
            guard let content = state.localContent else {
                close(state)
                return
            }
            let continuing = !closing && placement?.isExpanded == true && state.expanded
            closing = false
            let detail = state.detail
            let header = state.localHeader
            if source.safeAreaInsets.top > 0 || viewport != source.bounds.size {
                safeTop = Double(source.safeAreaInsets.top)
            }
            viewport = source.bounds.size
            let font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                for: .systemFont(ofSize: 15, weight: .medium), compatibleWith: source.traitCollection)
            let textWidth = IslandPlacement.textWidth(
                viewportWidth: viewport.width, hasThumbnail: detail?.thumbnail != nil)
            let textHeight =
                detail.map {
                    (($0.text ?? "") as NSString).boundingRect(
                        with: CGSize(width: textWidth, height: 1000),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
                    ).height
                } ?? 0
            let next = IslandPlacement.resolve(
                viewport: source.bounds.size, safeTop: safeTop,
                safeBottom: Double(source.safeAreaInsets.bottom), expanded: detail != nil,
                detailHeight: max(ceil(textHeight), detail?.thumbnail == nil ? 44 : IslandPlacement.thumbnailSize),
                hasSecondary: header?.secondary != nil, primaryWidth: header?.primary.compactWidth ?? 0,
                secondaryWidth: header?.secondary?.compactWidth ?? IslandCompactMetrics.slotWidth)
            state.reserveLocalFrame(next.frame)
            let fresh = overlay == nil
            let style = state.localBackground(reduceTransparency: reduceTransparency)
            let changed =
                fresh || backgroundStyle != style || placement != next || lastRevision != state.localRevision
                || lastGeneration != state.generation
            statusBar.update(state: state.statusBar, language: state.language)
            guard changed else {
                state.localMounted()
                return
            }
            // Keep the status layer hidden across interrupted collapses until compact settlement.
            if fresh || next.isExpanded { statusBar.isHidden = next.isExpanded }
            let body = IslandLocalBody(
                state: state, content: state.detailActivity?.content ?? content, detail: detail, placement: next)
            let headerBody = IslandLocalHeader(
                state: state, content: header, placement: next)
            let headerFrame = next.headerCanvas(viewport: viewport, shell: next.frame)
            if fresh {
                let overlay = IslandOverlayWindow(windowScene: scene)
                overlay.renderer = self
                overlay.frame = source.bounds
                // Keep compact indicators above the status bar for the entire mounted lifetime.
                overlay.windowLevel = .alert
                overlay.backgroundColor = .clear
                let controller = IslandOverlayController()
                controller.overrideUserInterfaceStyle = .dark
                controller.renderer = self
                controller.view.backgroundColor = .clear
                overlay.rootViewController = controller
                let hosting = UIHostingController(rootView: body)
                hosting.safeAreaRegions = []
                hosting.view.backgroundColor = .clear
                hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                controller.addChild(hosting)
                surface.backgroundColor = .clear
                surface.clipsToBounds = true
                surface.layer.cornerCurve = .continuous
                controller.view.addSubview(surface)
                surface.addSubview(backdrop)
                backdrop.addSubview(hosting.view)
                let headerHosting = UIHostingController(rootView: headerBody)
                headerHosting.safeAreaRegions = []
                headerHosting.view.backgroundColor = .clear
                headerHosting.view.isUserInteractionEnabled = false
                controller.addChild(headerHosting)
                surface.addSubview(headerHosting.view)
                headerHosting.didMove(toParent: controller)
                self.headerHosting = headerHosting
                surface.addSubview(statusBar)
                hosting.didMove(toParent: controller)
                self.overlay = overlay
                self.controller = controller
                self.hosting = hosting
                placeSurface(next.protected ?? next.compact.insetBy(dx: 12, dy: 0))
                backdrop.place(surface.bounds)
                hosting.view.frame = backdrop.bounds
                headerHosting.view.frame = next.headerCanvas(viewport: viewport, shell: surface.frame)
                statusBar.frame = IslandStatusBarLayout.contentFrame(viewport: source.bounds.size, shell: surface.frame)
                statusBar.arrange(placement: next)
                overlay.isHidden = false
            }
            state.localMounted()
            overlay?.frame = source.bounds
            let currentFrame = surface.layer.presentation()?.frame ?? surface.frame
            let currentHeader = headerHosting?.view.layer.presentation()?.frame ?? headerHosting?.view.frame
            let statusVisual = statusBar.visualState
            let currentBackground = backdrop.layer.presentation()?.frame ?? backdrop.frame
            let cover = backdrop.visibleCover
            let reduced = UIAccessibility.isReduceMotionEnabled
            let opening = detail != nil && !continuing && !reduced
            let startFrame =
                opening
                ? IslandPlacement.visibleFrame(shell: currentFrame, backdrop: currentBackground) : currentFrame
            animator?.stopAnimation(true)
            UIView.performWithoutAnimation {
                placeSurface(startFrame)
                backdrop.place(opening ? surface.bounds : currentBackground)
                backdrop.prepare(coverAlpha: cover, style: style)
                statusBar.frame = IslandStatusBarLayout.contentFrame(viewport: source.bounds.size, shell: startFrame)
                statusBar.restore(statusVisual)
                hosting?.rootView = body
                headerHosting?.rootView = headerBody
                if opening {
                    headerHosting?.view.frame = next.headerCanvas(viewport: viewport, shell: startFrame)
                } else if let currentHeader {
                    headerHosting?.view.frame = currentHeader
                }
                hosting?.view.frame = backdrop.bounds
            }
            backgroundStyle = style
            placement = next
            lastRevision = state.localRevision
            lastGeneration = state.generation
            let generation = state.generation
            let revision = state.localRevision
            let token = UUID()
            animationID = token
            if reduced {
                placeSurface(next.frame)
                if !continuing { hosting?.view.alpha = 0.7 }
            }
            let background = next.background.offsetBy(dx: -next.frame.minX, dy: -next.frame.minY)
            if reduced {
                backdrop.place(background)
            }
            let animator: UIViewPropertyAnimator
            if opening {
                animator = UIViewPropertyAnimator(duration: 0.46, dampingRatio: 0.74, animations: nil)
            } else {
                animator = UIViewPropertyAnimator(
                    duration: reduced ? 0.12 : continuing ? 0.22 : 0.26,
                    controlPoint1: CGPoint(x: 0.15, y: 0.55), controlPoint2: CGPoint(x: 0.32, y: 1),
                    animations: nil)
            }
            animator.addAnimations {
                self.surface.alpha = 1
                self.placeSurface(next.frame)
                self.backdrop.place(background)
                self.backdrop.transition(to: style)
                self.hosting?.view.alpha = 1
                self.hosting?.view.frame = self.backdrop.bounds
                self.headerHosting?.view.alpha = 1
                self.headerHosting?.view.frame = headerFrame
                self.statusBar.frame = IslandStatusBarLayout.contentFrame(
                    viewport: source.bounds.size, shell: next.frame)
                self.statusBar.arrange(placement: next)
                self.surface.layoutIfNeeded()
            }
            animator.addCompletion { [weak self, weak state] position in
                guard let self, self.animationID == token, position == .end else { return }
                self.animator = nil
                self.settleLayout(next)
                state?.localCompleted(generation: generation, revision: revision)
            }
            self.animator = animator
            animator.startAnimation()
        }
        private func settleLayout(_ target: IslandPlacement) {
            let wasRendering = isRendering
            isRendering = true
            defer { isRendering = wasRendering }
            UIView.performWithoutAnimation {
                placeSurface(target.frame)
                surface.alpha = 1
                backdrop.place(
                    target.background.offsetBy(dx: -target.frame.minX, dy: -target.frame.minY))
                if backgroundStyle == .black { backdrop.reset() }
                hosting?.view.frame = backdrop.bounds
                headerHosting?.view.frame = target.headerCanvas(viewport: viewport, shell: target.frame)
                statusBar.frame = IslandStatusBarLayout.contentFrame(viewport: viewport, shell: target.frame)
                statusBar.arrange(placement: target)
                statusBar.isHidden = target.isExpanded
                surface.layoutIfNeeded()
            }
        }
    }

    private struct IslandLocalHeader: View {
        let state: IslandState
        let content: IslandContent?
        let placement: IslandPlacement
        var body: some View {
            ZStack(alignment: .topLeading) {
                if let content {
                    IslandCompactView(
                        content: content, bands: state.bands, spectrumActive: state.spectrumActive,
                        housingWidth: placement.protected?.width ?? 0
                    )
                    .frame(width: placement.compact.width, height: placement.compact.height)
                    .position(x: placement.compact.midX, y: placement.compact.midY)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.locale, state.language.locale)
        }
    }

    private struct IslandLocalBody: View {
        let state: IslandState
        let content: IslandContent
        let detail: IslandDetail?
        let placement: IslandPlacement
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var focused = false

        var body: some View {
            GeometryReader { _ in
                ZStack(alignment: .top) {
                    Color.clear
                    if let detail {
                        IslandExpandedView(
                            primary: content.detailIndicator, detail: detail, tone: content.tone,
                            thumbnailData: state.thumbnailData(detail.thumbnail),
                            bands: state.bands, spectrumActive: state.spectrumActive, onCollapse: collapse
                        )
                        .frame(
                            height: max(
                                44, placement.frame.height - placement.contentTop - IslandPlacement.detailBottom)
                        )
                        .padding(.horizontal, IslandPlacement.detailInset)
                        .frame(width: placement.frame.width)
                        .blur(radius: focused || reduceMotion ? 0 : 5)
                        .opacity(focused || reduceMotion ? 1 : 0)
                        .offset(y: placement.contentTop)
                        .transition(AsymmetricTransition(insertion: .identity, removal: .blurReplace))
                        .onAppear {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.21).delay(0.10)) { focused = true }
                        }
                        .onDisappear { focused = false }
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(reduceMotion || detail != nil ? nil : .easeOut(duration: 0.12), value: detail != nil)
            }
            .contentShape(Rectangle())
            .gesture(
                TapGesture().onEnded {
                    do { try state.setExpanded(detail == nil) } catch { state.report(error) }
                }, including: state.detailActivity == nil ? .subviews : .all
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 12).onEnded { value in
                    if detail != nil, IslandInteraction.shouldCollapse(translation: value.translation) { collapse() }
                }
            )
            .preferredColorScheme(.dark)
            .environment(\.locale, state.language.locale)
        }
        private func collapse() {
            do { try state.setExpanded(false) } catch { state.report(error) }
        }
    }

    public struct IslandCompactView: View {
        public let content: IslandContent
        public let bands: [Float]
        public let spectrumActive: Bool
        public let housingWidth: CGFloat
        public init(
            content: IslandContent, bands: [Float] = [], spectrumActive: Bool = false,
            housingWidth: CGFloat = IslandCompactMetrics.housingWidth
        ) {
            self.content = content.leadingLoading
            self.bands = bands
            self.spectrumActive = spectrumActive
            self.housingWidth = housingWidth
        }
        public var body: some View {
            HStack(spacing: 0) {
                IslandIndicatorView(
                    value: content.primary, size: IslandCompactMetrics.symbolSize, bands: bands,
                    spectrumActive: spectrumActive
                )
                .frame(width: content.primary.compactWidth, height: IslandCompactMetrics.height)
                if housingWidth > 0 {
                    Color.clear.frame(width: housingWidth)
                } else if content.secondary != nil {
                    Color.clear.frame(width: 12)
                }
                if let secondary = content.secondary {
                    IslandIndicatorView(
                        value: secondary, size: IslandCompactMetrics.symbolSize, bands: bands,
                        spectrumActive: spectrumActive
                    )
                    .frame(width: secondary.compactWidth, height: IslandCompactMetrics.height)
                }
            }
            .padding(.leading, IslandCompactMetrics.outerPadding)
            .padding(.trailing, housingWidth > 0 && content.secondary == nil ? 0 : IslandCompactMetrics.outerPadding)
            .frame(height: IslandCompactMetrics.height)
            .foregroundStyle(content.tone == .recording ? Color.red : content.tone == .purple ? .purple : .cyan)
            .accessibilityElement(children: .ignore).accessibilityLabel(content.title)
        }
    }

    public struct IslandExpandedView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        public let primary: IslandIndicator
        public let detail: IslandDetail
        public let tone: IslandTone
        public let thumbnailData: Data?
        public let bands: [Float]
        public let spectrumActive: Bool
        public let onCollapse: (() -> Void)?
        @ScaledMetric(relativeTo: .subheadline) private var textSize = 15.0
        public init(
            primary: IslandIndicator, detail: IslandDetail, tone: IslandTone = .neutral, thumbnailData: Data? = nil,
            bands: [Float] = [], spectrumActive: Bool = false, onCollapse: (() -> Void)? = nil
        ) {
            self.primary = primary
            self.tone = tone
            self.detail = detail
            self.thumbnailData = thumbnailData
            self.bands = bands
            self.spectrumActive = spectrumActive
            self.onCollapse = onCollapse
        }
        public var body: some View {
            HStack(alignment: .center, spacing: IslandPlacement.detailSpacing) {
                if primary != .loading {
                    IslandIndicatorView(value: primary, size: 24, bands: bands, spectrumActive: spectrumActive)
                        .foregroundStyle(tone == .recording ? Color.red : tone == .purple ? .purple : .cyan).frame(
                            width: IslandPlacement.indicatorWidth, height: 32)
                }
                if let text = detail.normalized?.text {
                    ViewThatFits(in: .vertical) {
                        description(text)
                        ScrollView { description(text) }.scrollIndicators(.hidden)
                    }
                }
                if let thumbnailData {
                    IslandThumbnailView(data: thumbnailData)
                        .frame(width: IslandPlacement.thumbnailSize, height: IslandPlacement.thumbnailSize)
                }
                if detail.normalized?.text == nil { Spacer(minLength: 0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityActions {
                if let onCollapse {
                    Button(appCopy.text("Hide details"), action: onCollapse)
                }
            }
        }
        private func description(_ text: String) -> some View {
            Text(text).font(.system(size: textSize, weight: .medium)).foregroundStyle(.white)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private struct IslandThumbnailView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let data: Data
        @State private var image: UIImage?
        var body: some View {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(appCopy.text("Thumbnail"))
            .task(id: data) { image = UIImage(data: data) }
        }
    }
#endif
