#if os(iOS)
    import SwiftUI
    import UIKit
    import UI

    @MainActor extension CameraCoordinator {
        func installWindow(
            in installation: AppSurfaceInstallation, camera: CameraState,
            controls: any CameraControlling, windows: WindowState
        ) throws {
            try installation.window(.camera, lifecycle: self) { [weak windows] item in
                guard let windows else { return AnyView(EmptyView()) }
                return AnyView(
                    CameraWindowContent(camera: camera, controls: controls, rendersPreview: !windows.isCovered(item.id))
                    {
                        CameraFrameView(state: camera, showsPose: false).id(camera.videoGeneration)
                    }
                    .onChange(of: camera.photoAspect, initial: true) { _, aspect in
                        windows.resizeContent(item.id, sizing: .image(aspect: aspect, controlsHeight: 0))
                    })
            }
        }
    }

    @MainActor public struct CameraWindowContent<Preview: View>: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let camera: CameraState
        let controls: any CameraControlling
        let rendersPreview: Bool
        let preview: () -> Preview
        @Environment(\.openURL) private var openURL
        public init(
            camera: CameraState, controls: any CameraControlling, rendersPreview: Bool,
            @ViewBuilder preview: @escaping () -> Preview
        ) {
            self.camera = camera
            self.controls = controls
            self.rendersPreview = rendersPreview
            self.preview = preview
        }
        public var body: some View {
            ZStack(alignment: .bottom) {
                ZStack {
                    Color.black
                    if rendersPreview && camera.isEnabled && camera.isVisible
                        && (camera.recordedVideo == nil || camera.settings.mode == "photo")
                    {
                        preview().frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                    }
                    if let video = camera.recordedVideo, rendersPreview, camera.settings.mode == "video" {
                        LocalVideoPlayer(file: video.file)
                    }
                    if let count = camera.countdown {
                        Text("\(count)").font(.system(size: 72, weight: .medium, design: .rounded))
                            .monospacedDigit()
                    }
                    if camera.isBusy || camera.recording.phase == .starting || camera.recording.phase == .finishing {
                        ProgressView().tint(.white)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                    .overlay(alignment: .top) {
                        if let message = camera.controlMessage ?? camera.photoRendererFailure ?? camera.message
                            ?? camera.photoMessage
                        {
                            Text(appCopy.text(message)).font(.caption).multilineTextAlignment(.center).padding(8)
                                .background(
                                    .black.opacity(0.6))
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if camera.recording.phase == .recording, let started = camera.recording.startedAt {
                            HStack(spacing: 8) {
                                Circle().fill(.red).frame(width: 8, height: 8)
                                Text(started, style: .timer).monospacedDigit()
                                Text(appCopy.text("Listening paused")).font(.caption)
                            }.padding(8).background(.black.opacity(0.65), in: Capsule()).padding(8).padding(
                                .bottom, 140)
                        } else if let id = camera.recording.id,
                            camera.recording.phase == .ready || camera.recording.phase == .failed
                        {
                            HStack(spacing: 20) {
                                Button(appCopy.text("Save video")) { controls.saveVideo(id) }
                                Button(appCopy.text("Discard")) { controls.ignoreVideo(id) }
                            }.padding(12).background(.black.opacity(0.75), in: Capsule())
                                .disabled(camera.controlBusy).padding(8).padding(.bottom, 140)
                        }
                    }
                VStack(spacing: 8) {
                    HStack(spacing: 16) {
                        ForEach(["photo", "video"], id: \.self) { mode in
                            Button(mode == "photo" ? appCopy.text("Photo") : appCopy.text("Video")) {
                                updateSettings {
                                    $0.mode = mode
                                    $0.flash = "off"
                                }
                            }
                            .foregroundStyle(camera.settings.mode == mode ? .yellow : .white)
                            .frame(minWidth: 52, minHeight: 44)
                            .disabled(settingsLocked)
                        }
                        settingsMenu
                    }.font(.subheadline)
                    HStack(spacing: 24) {
                        Button(action: controls.switchCamera) {
                            Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 48, height: 48)
                        }.accessibilityLabel(appCopy.text("Switch camera"))
                            .presentationTap(controls.switchCamera)
                            .disabled(!camera.canSwitchCamera)
                        shutter
                        Menu {
                            ForEach([1.0, 2.0, 3.0, 6.0].filter { $0 <= camera.settings.maximumZoom }, id: \.self) {
                                zoom in
                                Button(String(format: "%.0f×", zoom)) { updateSettings { $0.zoom = zoom } }
                            }
                        } label: {
                            Text(String(format: "%.1f×", camera.settings.zoom)).monospacedDigit().frame(
                                width: 48, height: 48)
                        }.accessibilityLabel(appCopy.text("Zoom")).disabled(settingsLocked)
                    }
                }.buttonStyle(.plain).frame(height: 140).frame(maxWidth: .infinity)
                    .background(
                        LinearGradient(
                            colors: [.black.opacity(0.15), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                if rendersPreview {
                    CameraGalleryView(camera: camera, controls: controls)
                    if let photo = camera.capturedPhoto {
                        CapturedPhotoView(photo: photo).id(photo.id)
                    }
                }
            }.foregroundStyle(.white).background(.black)
        }
        private var settingsLocked: Bool {
            !camera.isVisible || !camera.isEnabled || camera.controlBusy || camera.photoBusy || camera.isBusy
                || camera.recording.active || camera.recordedVideo != nil
                || (camera.recording.phase == .failed && camera.recording.id != nil)
        }
        private func updateSettings(_ change: (inout CameraSettings) -> Void) {
            var settings = camera.settings
            change(&settings)
            controls.configure(settings)
        }
        private var settingsMenu: some View {
            Menu {
                if camera.settings.mode == "photo" {
                    Menu(appCopy.format("Countdown: %@ sec", String(camera.settings.delaySeconds))) {
                        ForEach([0, 3, 5, 10], id: \.self) { delay in
                            Button(delay == 0 ? appCopy.text("Shoot now") : appCopy.format("%@ sec", String(delay))) {
                                updateSettings { $0.delaySeconds = delay }
                            }
                        }
                    }
                    Menu(appCopy.text("Flash")) {
                        ForEach(camera.settings.supportedFlash, id: \.self) { flash in
                            Button(
                                flash == "off"
                                    ? appCopy.text("Off") : flash == "on" ? appCopy.text("On") : appCopy.text("Auto")
                            ) {
                                updateSettings { $0.flash = flash }
                            }
                        }
                    }
                } else {
                    Menu(appCopy.format("Maximum recording: %@ sec", String(camera.settings.durationSeconds))) {
                        ForEach([10, 30, 60, 300, 600], id: \.self) { duration in
                            Button(appCopy.format("%@ sec", String(duration))) {
                                updateSettings { $0.durationSeconds = duration }
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
            }.accessibilityLabel(appCopy.text("Capture settings")).disabled(settingsLocked)
        }
        @ViewBuilder private var shutter: some View {
            if camera.recording.phase == .recording {
                Button(action: controls.stopRecording) {
                    RoundedRectangle(cornerRadius: 5).fill(.red).frame(width: 28, height: 28)
                        .frame(width: 64, height: 64).overlay(Circle().stroke(.white, lineWidth: 2))
                }.accessibilityLabel(appCopy.text("Stop recording")).accessibilityIdentifier("camera.record.stop")
                    .presentationTap(controls.stopRecording)
                    .disabled(camera.controlBusy)
            } else if camera.isEnabled && camera.isVisible {
                Button(action: runShutter) {
                    Circle().fill(camera.settings.mode == "video" ? .red : .white).frame(width: 54, height: 54).padding(
                        5
                    )
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                }.accessibilityLabel(
                    camera.settings.mode == "video" ? appCopy.text("Start recording") : appCopy.text("Take photo")
                )
                .accessibilityIdentifier("camera.capture").presentationTap(runShutter).disabled(
                    settingsLocked || camera.countdown != nil)
            } else if camera.needsSettings {
                Button(appCopy.text("Open System Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }.frame(minHeight: 44)
            } else {
                Button(appCopy.text("Start camera"), action: controls.open).frame(minHeight: 44)
                    .presentationTap(controls.open).disabled(camera.controlBusy || camera.isBusy)
            }
        }

        private func runShutter() {
            if camera.settings.mode == "video" { controls.startRecording() } else { controls.takePhoto() }
        }
    }
#endif
