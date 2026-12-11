#if os(iOS)
    import SwiftUI
    import UIKit

    /// Independent background visual surface; photo content stays in the window host.
    @MainActor
    public struct CameraConversationSurface<Content: View>: View {
        let camera: CameraState
        let controls: any CameraControlling
        let blocksNewActions: Bool
        let openSettings: () -> Void
        @ViewBuilder let content: () -> Content
        public init(
            camera: CameraState, controls: any CameraControlling, blocksNewActions: Bool = false,
            openSettings: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content
        ) {
            self.camera = camera
            self.controls = controls
            self.blocksNewActions = blocksNewActions
            self.openSettings = openSettings
            self.content = content
        }
        public var body: some View {
            ZStack {
                if camera.perceptionEnabled && camera.isVisible && camera.faceVisible
                    && (camera.windows?.hasVisibleBackground() ?? true)
                {
                    CameraFrameView(state: camera)
                        .overlay {
                            LinearGradient(
                                colors: [
                                    Color(red: 0.015, green: 0.035, blue: 0.075).opacity(0.82),
                                    .black.opacity(0.45), Color(red: 0.01, green: 0.025, blue: 0.055).opacity(0.9),
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        }
                        .ignoresSafeArea().opacity(0.30)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                content().environment(\.eyeGaze, camera.displayGaze)
            }
            .overlay(alignment: .topTrailing) {
                CameraControlsOverlay(
                    camera: camera, controls: controls, blocksNewActions: blocksNewActions, openSettings: openSettings)
            }
            .overlay(alignment: .topLeading) { CameraStatisticsOverlay(camera: camera) }
            .preferredColorScheme(.dark)
        }
    }

    @MainActor
    private struct CameraControlsOverlay: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let camera: CameraState
        let controls: any CameraControlling
        let blocksNewActions: Bool
        let openSettings: () -> Void
        @Environment(\.openURL) private var openURL
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            VStack(alignment: .trailing, spacing: 12) {
                HStack(spacing: 12) {
                    Button(action: controls.togglePerception) {
                        Image(systemName: camera.perceptionEnabled ? "eye.fill" : "eye")
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel(
                        camera.perceptionEnabled ? appCopy.text("Turn off vision") : appCopy.text("Turn on vision")
                    )
                    .accessibilityValue(
                        camera.perceptionEnabled
                            ? (camera.isVisible ? appCopy.text("On") : appCopy.text("Waiting for camera"))
                            : appCopy.text("Off")
                    )
                    .accessibilityIdentifier("camera.toggle")
                    .disabled(camera.isBusy || camera.controlBusy || (blocksNewActions && !camera.perceptionEnabled))
                    if camera.perceptionEnabled {
                        HStack(spacing: 12) {
                            Button(action: controls.switchPerceptionCamera) {
                                Image(systemName: "arrow.triangle.2.circlepath.camera")
                                    .frame(width: 48, height: 48)
                            }
                            .disabled(!camera.canSwitch(.perception))
                            .accessibilityLabel(
                                camera.facing == .front
                                    ? appCopy.text("Switch to the rear camera")
                                    : appCopy.text("Switch to the front camera")
                            )
                            .accessibilityIdentifier("camera.switch")
                        }
                        .font(.system(size: 18, weight: .medium))
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
                    }
                    Button(action: openSettings) {
                        Image(systemName: "gearshape").frame(width: 48, height: 48)
                    }
                    .accessibilityLabel(appCopy.text("Settings"))
                    .accessibilityIdentifier("app.settings")
                }
                .font(.system(size: 20, weight: .medium))
                .buttonStyle(.plain)
                .background(.black.opacity(0.4), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                if let message = camera.controlMessage ?? camera.message ?? camera.visionMessage,
                    camera.perceptionEnabled
                {
                    VStack(alignment: .trailing, spacing: 8) {
                        Text(appCopy.text(message)).font(.footnote)
                            .multilineTextAlignment(.trailing)
                        if camera.needsSettings {
                            Button(appCopy.text("Open settings")) {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                        } else {
                            Button(appCopy.text("Retry"), action: controls.retryPerception).disabled(
                                blocksNewActions || camera.isBusy || camera.controlBusy)
                        }
                    }
                    .font(.footnote.weight(.medium))
                    .padding(12)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
                    .frame(maxWidth: 260, alignment: .trailing)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: camera.perceptionEnabled)
        }
    }
    @MainActor
    private struct CameraStatisticsOverlay: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let camera: CameraState
        @State private var statisticsExpanded = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            if camera.perceptionEnabled, camera.isVisible, camera.faceVisible,
                let statistics = camera.skeleton?.statistics
            {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            statisticsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("YOLO · \(metric(statistics.framesPerSecond, suffix: "FPS"))")
                                .fontWeight(.semibold)
                            Image(systemName: statisticsExpanded ? "chevron.up" : "chevron.down")
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        statisticsExpanded
                            ? appCopy.text("Hide performance metrics") : appCopy.text("Show performance metrics")
                    )
                    .accessibilityValue(statisticsExpanded ? appCopy.text("Expanded") : appCopy.text("Collapsed"))
                    .accessibilityIdentifier("camera.poseStatistics.toggle")
                    if statisticsExpanded {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(
                                appCopy.format(
                                    "Interval %@",
                                    String(describing: metric(statistics.detectionIntervalMilliseconds, suffix: "ms"))))
                            Text(
                                appCopy.format(
                                    "Image motion %@",
                                    String(describing: statistics.imageMotion.map { String(format: "%.2f", $0) } ?? "—")
                                ))
                            Text(
                                appCopy.format(
                                    "Wait %@", String(describing: metric(statistics.queueMilliseconds, suffix: "ms"))))
                            Text(
                                appCopy.format(
                                    "Inference %@",
                                    String(describing: metric(statistics.inferenceMilliseconds, suffix: "ms"))))
                            Text(
                                appCopy.format(
                                    "Total latency %@",
                                    String(describing: metric(statistics.totalMilliseconds, suffix: "ms"))))
                            Text(appCopy.format("Skipped %@ frames", String(describing: statistics.replacements)))
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                        .allowsHitTesting(false)
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                .padding(.leading, 20)
                .padding(.top, 8)
                .accessibilityIdentifier("camera.poseStatistics")
            }
        }
        private func metric(_ value: Double?, suffix: String) -> String {
            guard let value else { return "— \(suffix)" }
            return String(format: "%.1f %@", value, suffix)
        }
    }
#endif
