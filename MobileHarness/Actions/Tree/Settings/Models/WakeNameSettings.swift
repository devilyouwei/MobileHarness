#if os(iOS)
    import SwiftUI
    import UI

    @MainActor struct WakeNameSettings: View {
        @Environment(\.locale) private var locale
        private var copy: AppLanguage { AppLanguage(preferredLanguage: locale.identifier) }
        let state: AudioDetectionState
        let detection: UIRequests<AudioDetectionInput, Void>
        let modelReady: Bool
        @FeatureViewState private var name: String?
        @FeatureViewState private var editing = false
        @FeatureViewState private var error: String?

        var body: some View {
            Button {
                editing = true
            } label: {
                LabeledContent(copy.text("Wake word"), value: name ?? copy.text("Set wake word"))
            }
            .accessibilityIdentifier("settings.speech.wakeName")
            .task { await refresh() }
            .sheet(
                isPresented: $editing, onDismiss: { Task { await refresh() } },
                content: {
                    WakeNameEditor(state: state, detection: detection, modelReady: modelReady)
                })
            if let error { Text(copy.text(error)).foregroundStyle(.red) }
        }

        private func refresh() async {
            do {
                name = try await state.wakeNameRequests.submit(.read).name
                error = nil
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    @MainActor private struct WakeNameEditor: View {
        @Environment(\.dismiss) private var dismiss
        @Environment(\.locale) private var locale
        private var copy: AppLanguage { AppLanguage(preferredLanguage: locale.identifier) }
        let state: AudioDetectionState
        let detection: UIRequests<AudioDetectionInput, Void>
        let modelReady: Bool
        @FeatureViewState private var id = UUID()
        @FeatureViewState private var name = ""
        @FeatureViewState private var hadProfile = false
        @FeatureViewState private var wakeWhenCalled = true
        @FeatureViewState private var interruptWhenCalled = true
        @FeatureViewState private var initial: WakeNameViewValue?
        @FocusState private var editingName: Bool
        @FeatureViewState private var progress = WakeNameProgress()
        @FeatureViewState private var runID: UUID?
        @FeatureViewState private var nameBeforeRun = ""
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @FeatureViewState private var editingSamples = false
        @FeatureViewState private var busy = false
        @FeatureViewState private var opened = false
        @FeatureViewState private var error: String?
        @FeatureViewState private var capture: Task<Void, Never>?
        @FeatureViewState private var replyText = ""
        @FeatureViewState private var quietSeconds = 60
        @FeatureViewState private var needsNewRecordings = false

        var body: some View {
            NavigationStack {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 24) {
                            Spacer(minLength: 16)
                            VStack(spacing: 8) {
                                Text(copy.text("Name")).font(.subheadline).foregroundStyle(.secondary)
                                TextField(copy.text("Assistant name"), text: $name)
                                    .font(.largeTitle.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                    .focused($editingName)
                                    .submitLabel(.done)
                                    .accessibilityIdentifier("settings.wakeWord.name")
                                Divider()
                            }
                            .frame(maxWidth: 300)
                            VStack(spacing: 8) {
                                Text(copy.text("Wake reply")).font(.subheadline).foregroundStyle(.secondary)
                                TextField(copy.text("Wake reply"), text: $replyText)
                                    .multilineTextAlignment(.center)
                                    .accessibilityIdentifier("settings.wakeWord.reply")
                                Divider()
                            }
                            .frame(maxWidth: 300)
                            Spacer(minLength: 8)
                            VStack(spacing: 12) {
                                Toggle(copy.text("Interrupt when called"), isOn: $interruptWhenCalled)
                                    .accessibilityIdentifier("settings.wakeWord.interrupt")
                                Divider()
                                Toggle(copy.text("Wake when called"), isOn: $wakeWhenCalled)
                                    .accessibilityIdentifier("settings.wakeWord.wake")
                            }
                            .padding()
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                            if hadProfile && initial?.replyText == nil {
                                Text(copy.text("Save to generate the wake reply.")).font(.callout)
                            }
                            if needsNewRecordings && !editingSamples {
                                Text(copy.text("Record the name again for the current model.")).font(.callout)
                            }
                            if let error { Text(copy.text(error)).font(.callout).foregroundStyle(.red) }
                            Spacer(minLength: 16)
                            if editingSamples {
                                recordingControl
                            } else if hadProfile {
                                Button(copy.text("Reset wake word")) { editingSamples = true }
                                    .buttonStyle(.bordered).controlSize(.large)
                                    .disabled(!modelReady || busy)
                            }
                            LabeledContent(copy.text("Enter quiet mode after silence")) {
                                Picker(
                                    copy.text("Enter quiet mode after silence"),
                                    selection: Binding(
                                        get: { quietSeconds },
                                        set: { seconds in
                                            busy = true
                                            Task {
                                                defer { busy = false }
                                                do {
                                                    let value = try await state.wakeNameRequests.submit(
                                                        .setQuietTimeout(id, seconds: seconds))
                                                    quietSeconds = value.quietTimeoutSeconds
                                                } catch { self.error = error.localizedDescription }
                                            }
                                        }
                                    )
                                ) {
                                    ForEach(WakeNameViewValue.quietTimeoutOptions, id: \.self) { seconds in
                                        Text(copy.format("%d seconds", seconds)).tag(seconds)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .disabled(!opened || busy)
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: geometry.size.height)
                    }
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(copy.text("Wake word"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(copy.text("Cancel")) { dismiss() } }
                    if hadProfile && !editingSamples {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button(copy.text("Delete wake word"), role: .destructive) { finish(.delete(id)) }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel(copy.text("More"))
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
                            finish(
                                .save(
                                    id, name, wake: wakeWhenCalled, interrupt: interruptWhenCalled,
                                    replyText: trimmed.isEmpty ? copy.text("I'm here.") : trimmed))
                        } label: {
                            if busy { ProgressView() } else { Text(copy.text("Save")) }
                        }
                        .disabled(!canSave)
                    }
                }
            }
            .task {
                do {
                    let value = try await state.wakeNameRequests.submit(.open(id))
                    try Task.checkCancellation()
                    name = value.name ?? ""
                    hadProfile = value.name != nil
                    replyText = value.replyText ?? copy.text("I'm here.")
                    quietSeconds = value.quietTimeoutSeconds
                    initial = value
                    wakeWhenCalled = value.wakeWhenCalled
                    interruptWhenCalled = value.interruptWhenCalled
                    needsNewRecordings = value.needsNewRecordings
                    opened = true
                    editingSamples = !hadProfile
                } catch { self.error = error.localizedDescription }
            }
            .onDisappear {
                capture?.cancel()
                Task { _ = try? await state.wakeNameRequests.submitControl(.close(id)) }
            }
        }
        private var canSave: Bool {
            guard opened, !busy, capture == nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            if editingSamples { return progress.accepted == 3 }
            return hadProfile
        }

        private var recordingControl: some View {
            let complete = progress.accepted == 3
            let active = capture != nil && !complete
            let preparing = active && !(state.snapshot.wakeNameRecording && state.phase == .running)
            let tint: Color = active ? .red : .accentColor
            let idleStatus =
                modelReady ? "Tap to start recording" : "Select and prepare Zipformer in Speech settings first."
            let instruction = "Say the name three times, pausing between each."
            let status =
                complete
                ? "Recording complete" : preparing ? "Preparing microphone…" : active ? instruction : idleStatus
            let count = progress.accepted + progress.pending
            let action = complete ? "Reset recording" : active ? "Cancel recording" : "Start recording"
            return VStack(spacing: 12) {
                Button {
                    toggleRecording()
                } label: {
                    ZStack {
                        if active && progress.speaking {
                            Circle().fill(tint.opacity(0.18))
                                .scaleEffect(reduceMotion ? 1.08 : 1.10 + 0.30 * min(1, state.snapshot.level))
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: state.snapshot.level)
                        }
                        ForEach(0..<3) { index in
                            Circle()
                                .trim(from: CGFloat(index) / 3 + 0.008, to: CGFloat(index + 1) / 3 - 0.008)
                                .stroke(
                                    index < progress.accepted
                                        ? Color.accentColor
                                        : index < count ? Color.orange : Color.secondary.opacity(0.2),
                                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                        }
                        Circle().fill(tint).padding(10)
                        if preparing {
                            ProgressView().progressViewStyle(.circular).tint(.white)
                        } else {
                            Image(systemName: complete ? "checkmark" : active ? "stop.fill" : "mic.fill")
                                .font(.largeTitle).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 124, height: 124)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!opened || busy || (!active && !complete && !modelReady))
                .accessibilityLabel(copy.text(action))
                .accessibilityValue(copy.format("Recorded %d/3 times", count))
                .accessibilityIdentifier("settings.wakeWord.record")
                // Reserve the tallest localized status at the current width and Dynamic Type size.
                ZStack {
                    ForEach([idleStatus, "Preparing microphone…", instruction, "Recording complete"], id: \.self) {
                        key in
                        Text(copy.text(key))
                            .opacity(key == status ? 1 : 0)
                            .accessibilityHidden(key != status)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                Text(copy.format("Recorded %d/3 times", count)).font(.caption).monospacedDigit().foregroundStyle(
                    .secondary)
            }
        }

        private func toggleRecording() {
            if progress.accepted == 3, let token = runID {
                busy = true
                let finishing = capture
                Task {
                    defer { busy = false }
                    await finishing?.value
                    do {
                        _ = try await state.wakeNameRequests.submit(.cancel(id, run: token))
                        error = nil
                        resetDraft()
                    } catch { self.error = error.localizedDescription }
                }
                return
            }
            if let capture {
                error = nil
                capture.cancel()
                return
            }
            let token = UUID()
            runID = token
            nameBeforeRun = name
            editingName = false
            error = nil
            capture = Task {
                defer { capture = nil }
                do {
                    let reply = try await state.wakeNameRequests.submit(.begin(id, run: token))
                    try Task.checkCancellation()
                    guard let updates = reply.updates else { throw UIRequestError.unavailable }
                    try await detection.submit(.startWakeName(token))
                    for try await next in updates {
                        try Task.checkCancellation()
                        if next.error != nil && next.accepted + next.pending < progress.accepted + progress.pending {
                            try await Task.sleep(for: .milliseconds(180))
                        }
                        if next.accepted > progress.accepted, let text = next.suggestion, !text.isEmpty { name = text }
                        progress = next
                        self.error = next.error
                    }
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
                let discard = Task.isCancelled || progress.accepted < 3
                // Cleanup must also run after the view or the recording task has been cancelled.
                await Task {
                    async let stopMicrophone: Void = detection.submitControl(.stopWakeName(token))
                    do {
                        if discard { _ = try await state.wakeNameRequests.submit(.cancel(id, run: token)) }
                    } catch { self.error = error.localizedDescription }
                    do { try await stopMicrophone } catch {
                        self.error = error.localizedDescription
                    }
                }.value
                if discard { resetDraft() }
            }
        }

        private func resetDraft() {
            progress = WakeNameProgress()
            runID = nil
            name = nameBeforeRun
        }

        private func finish(_ command: WakeNameInput) {
            guard !busy else { return }
            busy = true
            Task {
                defer { busy = false }
                do {
                    _ = try await state.wakeNameRequests.submit(command)
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        }
    }
#endif
