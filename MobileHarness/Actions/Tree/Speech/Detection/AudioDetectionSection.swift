#if os(iOS)
    import SwiftUI
    import UI

    @MainActor
    struct AudioDetectionSection: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Bindable var state: AudioDetectionState
        let starting: Bool
        let toggle: (Bool) -> Void
        var body: some View {
            Section {
                Button(isActive || starting ? appCopy.text("Stop detection") : appCopy.text("Start detection")) {
                    toggle(isActive || starting)
                }
                .disabled(state.phase == .stopping || (state.isActive && !isActive))
                .accessibilityValue(status)
                .accessibilityIdentifier("settings.recognition.detect")
                if state.phase != .idle && !state.snapshot.keywordTest && !state.snapshot.wakeNameRecording {
                    LabeledContent(appCopy.text("Capture mode"), value: capture)
                        .accessibilityIdentifier("settings.recognition.capture")
                    if let fallback = state.snapshot.fallback {
                        Text(reason(fallback)).font(.caption).foregroundStyle(.secondary)
                    }
                    LabeledContent(appCopy.text("Microphone"), value: input)
                    LabeledContent(appCopy.text("Spatial capture"), value: support)
                    HStack {
                        Text(signal)
                        Spacer()
                        ProgressView(value: state.snapshot.level)
                            .frame(width: 90)
                            .accessibilityLabel(appCopy.text("Sound level"))
                    }
                    LabeledContent(appCopy.text("Sound direction"), value: direction)
                        .accessibilityIdentifier("settings.recognition.direction")
                }
                if !state.snapshot.keywordTest && !state.snapshot.wakeNameRecording, let error = state.error {
                    Text(appCopy.text(error)).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text(appCopy.text("Sound source localization"))
            }
        }
        private var isActive: Bool {
            state.isActive && !state.snapshot.keywordTest && !state.snapshot.wakeNameRecording
        }
        private var capture: String {
            switch state.snapshot.capture {
            case .waiting: appCopy.text("Waiting for audio")
            case .spatial: appCopy.text("Spatial capture · 4 channels")
            case .mono: appCopy.text("Standard recording · Mono")
            }
        }
        private var input: String {
            if state.snapshot.permissionGranted == false { return appCopy.text("Permission denied") }
            switch state.snapshot.input {
            case .unknown: return appCopy.text("Waiting for detection")
            case .builtInMicrophone: return appCopy.text("Built-in microphone")
            case .headset: return appCopy.text("Headset")
            case .external: return appCopy.text("External microphone")
            }
        }
        private var support: String {
            switch state.snapshot.support {
            case .unknown: appCopy.text("Unconfirmed")
            case .supported: appCopy.text("Supported")
            case .unsupported: appCopy.text("Unsupported")
            case .inputUnavailable: appCopy.text("Input unsupported")
            }
        }
        private var signal: String {
            switch state.snapshot.signal {
            case .waiting: appCopy.text("Waiting for audio")
            case .receiving: appCopy.text("Receiving audio")
            case .noAudio: appCopy.text("No audio")
            }
        }
        private var direction: String {
            if !state.isActive && state.snapshot.direction != .unavailable { return appCopy.text("Detection ended") }
            switch state.snapshot.direction {
            case .active:
                if let azimuth = state.snapshot.azimuthDegrees, let elevation = state.snapshot.elevationDegrees {
                    return appCopy.format("Azimuth %+.0f° · Elevation %+.0f°", azimuth, elevation)
                }
                return appCopy.text("Waiting for an update")
            case .waiting: return appCopy.text("Waiting for an update")
            case .inactive: return appCopy.text("Quiet")
            case .uncertain: return appCopy.text("Direction uncertain")
            case .unavailable: return appCopy.text("Direction unavailable")
            }
        }
        private func reason(_ fallback: AudioDetectionSnapshot.Fallback) -> String {
            switch fallback {
            case .inputUnavailable:
                appCopy.text("The microphone does not support spatial capture. Using standard recording.")
            case .unsupported: appCopy.text("The device does not support spatial capture. Using standard recording.")
            case .startupFailed: appCopy.text("Spatial capture failed to start. Using standard recording.")
            }
        }
        private var status: String {
            switch state.phase {
            case .idle: ""
            case .preparing: appCopy.text("Preparing microphone…")
            case .running: appCopy.text("Detecting")
            case .stopping: appCopy.text("Stopping…")
            case .finished: appCopy.text("Detection completed")
            case .stopped: appCopy.text("Stopped")
            case .failed: appCopy.text("Detection failed")
            }
        }
    }

    @MainActor struct KeywordDetectionControls: View {
        @Environment(\.locale) private var locale
        @Bindable var state: AudioDetectionState
        let requests: UIRequests<AudioDetectionInput, Void>
        let modelSelected: Bool

        private var copy: AppLanguage { AppLanguage(preferredLanguage: locale.identifier) }
        @FeatureViewState private var showing = false

        var body: some View {
            Button(copy.text("Interruption keywords")) { showing = true }
                .accessibilityIdentifier("settings.speech.keywordSpotting.test")
                .sheet(isPresented: $showing) {
                    InterruptionKeywordEditor(state: state, requests: requests, modelSelected: modelSelected)
                }
        }
    }

    @MainActor private struct InterruptionKeywordEditor: View {
        @Environment(\.dismiss) private var dismiss
        @Environment(\.locale) private var locale
        private var copy: AppLanguage { AppLanguage(preferredLanguage: locale.identifier) }
        let state: AudioDetectionState
        let requests: UIRequests<AudioDetectionInput, Void>
        let modelSelected: Bool
        @FeatureViewState private var phrases: [String] = []
        @FeatureViewState private var original: String?
        @FeatureViewState private var draft = ""
        @FeatureViewState private var editing = false
        @FeatureViewState private var saving = false
        @FeatureViewState private var loaded = false
        @FeatureViewState private var starting: Task<Void, Never>?
        @FeatureViewState private var ownsTest = false
        @FeatureViewState private var stopping = false
        @FeatureViewState private var highlighted: String?
        @FeatureViewState private var error: String?
        private var active: Bool { state.isActive && state.snapshot.keywordTest }
        private var locked: Bool { saving || ownsTest || active }

        var body: some View {
            NavigationStack {
                ScrollViewReader { scroll in
                    List {
                        ForEach(phrases, id: \.self) { phrase in
                            HStack {
                                Text(phrase)
                                    .fontWeight(highlighted == phrase ? .bold : .regular)
                                    .foregroundStyle(highlighted == phrase ? Color.accentColor : .primary)
                                    .scaleEffect(highlighted == phrase ? 1.18 : 1, anchor: .leading)
                                Spacer()
                                Button {
                                    original = phrase
                                    draft = phrase
                                    editing = true
                                } label: {
                                    Image(systemName: "pencil")
                                }.disabled(locked).accessibilityLabel(copy.text("Edit"))
                                Button(role: .destructive) {
                                    save(.delete(phrase))
                                } label: {
                                    Image(systemName: "trash")
                                }.disabled(locked).accessibilityLabel(copy.text("Delete"))
                            }
                            .id(phrase)
                            .buttonStyle(.borderless)
                            .animation(.easeInOut(duration: 0.15), value: highlighted)
                        }
                        Button {
                            original = nil
                            draft = ""
                            editing = true
                        } label: {
                            Label(copy.text("Add keyword"), systemImage: "plus")
                        }
                        .disabled(!loaded || locked)
                    }
                    .onChange(of: highlighted) { _, phrase in
                        if let phrase { withAnimation { scroll.scrollTo(phrase, anchor: .center) } }
                    }
                }
                .safeAreaInset(edge: .bottom) { testControls }
                .navigationTitle(copy.text("Interruption keywords"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(copy.text("Done")) { dismiss() } }
                .alert(copy.text(original == nil ? "Add keyword" : "Edit keyword"), isPresented: $editing) {
                    TextField(copy.text("Keyword"), text: $draft)
                    Button(copy.text("Cancel"), role: .cancel) {}
                    Button(copy.text("Save")) { save(.save(previous: original, phrase: draft)) }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                do {
                    phrases = try await state.interruptionKeywordRequests.submit(.list)
                    loaded = true
                } catch { self.error = error.localizedDescription }
            }
            .task(id: state.snapshot.keywordHit?.sequence) {
                guard ownsTest, active, let hit = state.snapshot.keywordHit else {
                    highlighted = nil
                    return
                }
                do {
                    if highlighted == hit.phrase {
                        highlighted = nil
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    highlighted = hit.phrase
                    try await Task.sleep(for: .milliseconds(550))
                    highlighted = nil
                } catch {}
            }
            .onChange(of: state.phase) { _, phase in
                if phase == .failed || phase == .finished || phase == .stopped {
                    ownsTest = false
                    highlighted = nil
                }
            }
            .onDisappear { if ownsTest { stop() } }
        }
        private var testControls: some View {
            VStack(spacing: 8) {
                Button(copy.text(active || ownsTest ? "Stop test" : "Start test")) {
                    if active || ownsTest { stop() } else { start() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    stopping || saving
                        || (!active && !ownsTest && (!modelSelected || phrases.isEmpty || state.isActive)))
                if !modelSelected { Text(copy.text("Select a keyword model to test.")).font(.caption) }
                if let message = error ?? (state.snapshot.keywordTest ? state.error : nil) {
                    Text(copy.text(message)).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(.bar)
        }
        private func save(_ command: InterruptionKeywordInput) {
            guard !locked else { return }
            saving = true
            Task {
                defer { saving = false }
                do {
                    phrases = try await state.interruptionKeywordRequests.submit(command)
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
        private func start() {
            ownsTest = true
            error = nil
            starting = Task {
                do { try await requests.submit(.startKeywordTest) } catch is CancellationError {
                    ownsTest = false
                } catch {
                    ownsTest = false
                    self.error = error.localizedDescription
                }
            }
        }
        private func stop() {
            guard !stopping else { return }
            stopping = true
            starting?.cancel()
            Task {
                defer {
                    ownsTest = false
                    stopping = false
                    highlighted = nil
                }
                do { try await requests.submitControl(.stop) } catch { self.error = error.localizedDescription }
            }
        }
    }
#endif
