import Foundation
import Observation

/// Display-only values; the App maps native capture facts and Agent observations here.
public struct AudioDetectionSnapshot: Sendable, Equatable {
    public enum Input: String, CaseIterable, Sendable { case unknown, builtInMicrophone, headset, external }
    public enum Support: String, CaseIterable, Sendable { case unknown, supported, unsupported, inputUnavailable }
    public enum Capture: String, CaseIterable, Sendable { case waiting, spatial, mono }
    public enum Fallback: String, CaseIterable, Sendable { case inputUnavailable, unsupported, startupFailed }
    public enum Signal: String, CaseIterable, Sendable { case waiting, receiving, noAudio }
    public enum Direction: String, CaseIterable, Sendable { case waiting, active, inactive, uncertain, unavailable }
    public struct KeywordHit: Sendable, Equatable {
        public let sequence: Int
        public let phrase: String
        public let silentTail: Bool
        public init(phrase: String, silentTail: Bool, sequence: Int = 0) {
            self.sequence = sequence
            self.phrase = phrase
            self.silentTail = silentTail
        }
    }
    public var keywordTest = false
    public var wakeNameRecording = false
    public var keywordHit: KeywordHit?
    public var keywordInputSamples = 0
    public var keywordInputLevel = 0.0
    public var permissionGranted: Bool?
    public var input: Input = .unknown
    public var support: Support = .unknown
    public var capture: Capture = .waiting
    public var fallback: Fallback?
    public var sampleRate = 0
    public var signal: Signal = .waiting
    public var level = 0.0
    public var direction: Direction = .waiting
    public var azimuthDegrees: Double?
    public var elevationDegrees: Double?
    public var capturedAt: ContinuousClock.Instant?
    public var directionExpiresAt: ContinuousClock.Instant?
    public init() {}
}

@MainActor
@Observable
public final class AudioDetectionState {
    public let interruptionKeywordRequests = UIRequests<InterruptionKeywordInput, [String]>(
        producer: "ui.settings.interruptionKeywords")
    public let wakeNameRequests = UIRequests<WakeNameInput, WakeNameViewValue>(producer: "ui.settings.wakeName")
    public func stateSnapshot() async throws -> UIStateSnapshot {
        try Task.checkCancellation()
        let observation = snapshot
        let now = ContinuousClock.now
        let age = observation.capturedAt.map { $0.duration(to: now) }
        let seconds = age.map { max(0, Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18) }
        let directionFresh: UIStateSnapshot.Value =
            observation.direction == .active
            ? observation.directionExpiresAt.map { .flag(now < $0) } ?? .unknown : .flag(false)
        return .init(
            path: "ui.diagnostics.audio",
            business: [
                "input": .text(observation.input.rawValue), "signal": .text(observation.signal.rawValue),
                "direction": .text(observation.direction.rawValue), "level": .number(observation.level),
                "azimuthDegrees": observation.azimuthDegrees.map { .number($0) } ?? .unknown,
                "elevationDegrees": observation.elevationDegrees.map { .number($0) } ?? .unknown,
                "permissionGranted": observation.permissionGranted.map { .flag($0) } ?? .unknown,
                "sampleAgeSeconds": seconds.map { .number($0) } ?? .unknown,
                "signalFresh": seconds.map { .flag($0 <= 1) } ?? .unknown,
                "directionFresh": directionFresh,
                "keyword": observation.keywordHit.map { .text($0.phrase) } ?? .unknown,
                "keywordSilentTail": observation.keywordHit.map { .flag($0.silentTail) } ?? .unknown,
                "keywordInputSeconds": .number(Double(observation.keywordInputSamples) / 16000),
            ],
            runtime: [
                "phase": .text(phase.rawValue), "support": .text(observation.support.rawValue),
                "capture": .text(observation.capture.rawValue), "sampleRate": .count(observation.sampleRate),
                "fallback": observation.fallback.map { .text($0.rawValue) } ?? .unknown,
                "available": .flag(isPresentationAvailable),
                "keywordTest": .flag(observation.keywordTest),
            ],
            meanings: [
                "business.direction":
                    "Retained direction observation; directionFresh determines whether the angle evidence is current",
                "business.level":
                    "Displayed level; signalFresh distinguishes recent sample evidence from retained display values",
                "business.signalFresh":
                    "A sample receipt exists with age at most one second; unknown before receipt",
                "business.directionFresh":
                    "Active direction has a future expiry deadline; unknown without that deadline",
                "runtime.phase": "Diagnostic workflow phase, not a user listening/speaking phase",
            ],
            units: [
                "business.azimuthDegrees": "degrees", "business.elevationDegrees": "degrees",
                "runtime.sampleRate": "Hz", "business.sampleAgeSeconds": "seconds",
            ],
            stateValues: [
                "business.input": AudioDetectionSnapshot.Input.allCases.map(\.rawValue),
                "business.signal": AudioDetectionSnapshot.Signal.allCases.map(\.rawValue),
                "business.direction": AudioDetectionSnapshot.Direction.allCases.map(\.rawValue),
                "runtime.phase": AudioDetectionState.Phase.allCases.map(\.rawValue),
                "runtime.support": AudioDetectionSnapshot.Support.allCases.map(\.rawValue),
                "runtime.capture": AudioDetectionSnapshot.Capture.allCases.map(\.rawValue),
                "runtime.fallback": AudioDetectionSnapshot.Fallback.allCases.map(\.rawValue),
            ])
    }

    @ObservationIgnored var presentationAdmission: UIPresentationAdmission?
    public var isPresentationAvailable: Bool { presentationAdmission.map { $0.started && !$0.stopped } ?? true }

    public enum Phase: String, CaseIterable, Sendable {
        case idle, preparing, running, stopping, finished, stopped, failed
    }
    public internal(set) var phase: Phase = .idle
    public internal(set) var snapshot = AudioDetectionSnapshot()
    public internal(set) var error: String?
    public var isActive: Bool { phase == .preparing || phase == .running || phase == .stopping }
    public init() {}
    public func refresh(at now: ContinuousClock.Instant = .now) {
        guard presentationAdmission?.acceptsRetained() ?? true else { return }
        if let capturedAt = snapshot.capturedAt, capturedAt.duration(to: now) > .seconds(1) {
            snapshot.signal = .noAudio
            snapshot.level = 0
        }
        if let deadline = snapshot.directionExpiresAt, deadline <= now {
            if snapshot.direction == .active { clearDirection() } else { snapshot.directionExpiresAt = nil }
        }
    }
    public func clearDirection() {
        guard presentationAdmission?.acceptsRetained() ?? true else { return }
        if snapshot.direction != .unavailable { snapshot.direction = .waiting }
        snapshot.azimuthDegrees = nil
        snapshot.elevationDegrees = nil
        snapshot.directionExpiresAt = nil
    }

    @discardableResult
    public func present(_ update: AudioDetectionUpdate) -> Bool {
        guard presentationAdmission?.acceptsRetained() ?? true else { return false }
        apply(update)
        return true
    }
    func apply(_ update: AudioDetectionUpdate) {
        switch update {
        case .level(let value): snapshot.level = value
        case .phase(let value): phase = value
        case .snapshot(let value): snapshot = value
        case .error(let value): error = value
        }
    }
}

/// Whole diagnostic endpoint supplied by App; neither UI nor the workflow constructs an Agent/device.
@MainActor
public protocol AudioDetectionRunning: AnyObject {
    func run(update: @escaping @MainActor @Sendable (AudioDetectionSnapshot) -> Void) async throws
}

public enum AudioDetectionUpdate {
    case level(Double)
    case phase(AudioDetectionState.Phase)
    case snapshot(AudioDetectionSnapshot)
    case error(String?)
}

@MainActor
public protocol AudioDetectionPresenting: UIPresentationAccess {
    var phase: AudioDetectionState.Phase { get }
    var snapshot: AudioDetectionSnapshot { get }
    var error: String? { get }
    var isActive: Bool { get }
    @discardableResult
    func present(_ update: AudioDetectionUpdate) -> Bool
    func refresh(at now: ContinuousClock.Instant)
    func clearDirection()
}

extension AudioDetectionState: AudioDetectionPresenting {}

extension AudioDetectionPresenting {
    public func refresh() { refresh(at: .now) }
}

#if os(iOS)
    import SwiftUI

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
        @State private var showing = false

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
        @State private var phrases: [String] = []
        @State private var original: String?
        @State private var draft = ""
        @State private var editing = false
        @State private var saving = false
        @State private var loaded = false
        @State private var starting: Task<Void, Never>?
        @State private var ownsTest = false
        @State private var stopping = false
        @State private var highlighted: String?
        @State private var error: String?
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

public enum AudioDetectionInput: Sendable, Equatable {
    case start, startKeywordTest
    case startWakeName(UUID)
    case stopWakeName(UUID)
    case stop
}

public enum InterruptionKeywordInput: Sendable {
    case list
    case save(previous: String?, phrase: String)
    case delete(String)
}

public enum WakeNameInput: Sendable {
    case setQuietTimeout(UUID, seconds: Int)
    case read
    case open(UUID)
    case close(UUID)
    case begin(UUID, run: UUID)
    case cancel(UUID, run: UUID)
    case save(UUID, String, wake: Bool, interrupt: Bool, replyText: String = "I'm here.")
    case delete(UUID)
}
public struct WakeNameProgress: Sendable {
    public var accepted = 0
    public var pending = 0
    public var speaking = false
    public var suggestion: String?
    public var error: String?
    public init() {}
}

public struct WakeNameViewValue: Sendable {
    public let name: String?
    public let wakeWhenCalled: Bool
    public let interruptWhenCalled: Bool
    public let updates: AsyncThrowingStream<WakeNameProgress, any Error>?
    public let replyText: String?
    public static let quietTimeoutOptions = [30, 60, 120, 300]
    public let quietTimeoutSeconds: Int
    public let needsNewRecordings: Bool
    public init(
        name: String?, wakeWhenCalled: Bool, interruptWhenCalled: Bool,
        updates: AsyncThrowingStream<WakeNameProgress, any Error>? = nil,
        needsNewRecordings: Bool = false, replyText: String? = nil, quietTimeoutSeconds: Int = 60
    ) {
        self.quietTimeoutSeconds = quietTimeoutSeconds
        self.replyText = replyText
        self.needsNewRecordings = needsNewRecordings
        self.name = name
        self.wakeWhenCalled = wakeWhenCalled
        self.interruptWhenCalled = interruptWhenCalled
        self.updates = updates
    }
}
