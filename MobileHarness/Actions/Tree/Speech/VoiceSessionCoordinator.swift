import Foundation
import PlatformKit

/// A capture fault never owns reply cancellation. One restart per explicit listening session,
/// one worker and one coalesced pending fault; user shutdown cancels and joins the worker.
@MainActor public final class VoiceCaptureRecovery {
    public enum Failure: Error { case timedOut }
    public private(set) var blocked = false
    private var attempted = false
    private var restartPermitted = true
    private var closed = false
    private var pending: (message: String, restart: Bool)?
    private var worker: Task<Void, Never>?
    private let retire: @MainActor () async throws -> Void
    private let restore: @MainActor () async throws -> Void
    private let resume: @MainActor () async throws -> Void
    private let interruptRestore: @MainActor () -> Void
    private let report: @MainActor (String) -> Void
    private let timeout: Duration

    public init(
        retire: @escaping @MainActor () async throws -> Void,
        restore: @escaping @MainActor () async throws -> Void,
        resume: @escaping @MainActor () async throws -> Void = {},
        interruptRestore: @escaping @MainActor () -> Void = {},
        report: @escaping @MainActor (String) -> Void,
        timeout: Duration = .seconds(10)
    ) {
        self.retire = retire
        self.restore = restore
        self.resume = resume
        self.interruptRestore = interruptRestore
        self.report = report
        self.timeout = timeout
    }

    public func request(_ message: String, restart: Bool = true) {
        guard !closed else { return }
        if !restart {
            restartPermitted = false
            interruptRestore()
            worker?.cancel()
        }
        blocked = true
        pending = (message, restart && (pending?.restart ?? true))
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while let fault = pending, !closed {
                pending = nil
                do {
                    try await retire()
                    try Task.checkCancellation()
                    guard !closed else { return }
                    guard fault.restart, restartPermitted, !attempted else {
                        report(fault.message + ". Start listening again.")
                        continue
                    }
                    attempted = true
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask { try await self.restoreAndResume() }
                        group.addTask {
                            try await Task.sleep(for: self.timeout)
                            await self.interruptRestore()
                            throw Failure.timedOut
                        }
                        defer { group.cancelAll() }
                        _ = try await group.next()
                    }
                    try Task.checkCancellation()
                    if !closed, pending == nil { blocked = false }
                } catch {
                    guard !closed else { return }
                    // A failed restart is terminal for this session, including cleanup failure.
                    blocked = true
                    attempted = true
                    do { try await retire() } catch {
                        report(fault.message + ". Listening cleanup failed: \(error)")
                    }
                    guard !closed else { return }
                    report(fault.message + ". Could not resume listening: \(error). Start listening again.")
                }
            }
        }
    }

    public func invalidate() {
        closed = true
        blocked = true
        pending = nil
        interruptRestore()
        worker?.cancel()
    }
    public func wait() async { await worker?.value }

    private func restoreAndResume() async throws {
        try await restore()
        try Task.checkCancellation()
        guard !closed, pending == nil else { return }
        // Let concurrent reply/video completion resume too; native admission coalesces the requests.
        blocked = false
        try await resume()
    }
}

/// A native audio handoff includes owner release, not just stopping microphone samples.
@MainActor enum VoiceRecordingAudioHandoff {
    static func run(audio: any AudioCaptureControlling, pause: () async throws -> Void) async throws {
        let primary: (any Error)?
        do {
            try await pause()
            primary = nil
        } catch { primary = error }
        await audio.stop()
        if let failure = audio.cleanupFailure {
            throw PlatformFailure(
                component: "audio", operation: "recordingHandoff",
                underlying: primary ?? failure, cleanupErrors: primary == nil ? [] : [failure], code: .cleanupFailed)
        }
        if let primary { throw primary }
        try Task.checkCancellation()
    }
}

/// The session owner joins execution and native playback before retiring shared audio handles.
/// cancelReply must join accepted calls even on failure; cleanup completes before that error is rethrown.
@MainActor
public enum VoiceReplyCancellation {
    public static func run(
        cancelReply: () async throws -> Void,
        waitForPlaybackStop: () async -> Void,
        cleanupAudio: () async -> Void
    ) async throws {
        let failure: (any Error)?
        do {
            try await cancelReply()
            failure = nil
        } catch {
            failure = error
        }
        await waitForPlaybackStop()
        await cleanupAudio()
        if let failure { throw failure }
    }
}

#if os(iOS)

    import FunctionContracts

    import ModelKit
    import OSLog
    import StorageFiles
    import UI
    import UIKit

    @MainActor
    public final class VoiceSessionCoordinator: VoiceOutputHandling, UIFeedbackCapability {
        let state: any ConversationPresenting
        private let runtime: VoiceSessionConnections
        private var speechPlayback: SpeechPlayback?
        private var presentationPhase: VoicePhase = .loading { didSet { updatePhase() } }
        private var playbackActive = false { didSet { updatePhase() } }
        private lazy var projection = ConversationPresentationController(
            state: state, effects: runtime.endpoints.presentation.homeEffects,
            expressions: runtime.endpoints.presentation.expressions,
            acceptsRecognition: { [weak self] turn in
                guard let self, let turn else { return false }
                return self.speechRuntime.bindings.withLock { $0.recognitionTurn == turn && $0.listening.enabled }
            },
            captureAvailable: { [weak self] in self?.captureTask != nil },
            handlingTurn: { [weak self] in self?.handlingTurn ?? false },
            phaseChanged: { [weak self] in self?.presentationPhase = $0 })
        private var conversationPresentation: ConversationPresentation {
            get { projection.conversationPresentation }
            set { projection.conversationPresentation = newValue }
        }
        private func updatePhase() { state.present(.voicePhase(playbackActive ? .speaking : presentationPhase)) }
        private var settingsChanges = 0
        private var changingSettings: Bool { settingsChanges > 0 }
        public var beforeVoiceStart: @MainActor () async -> Void = {}
        private var startupTask: Task<Void, Error>?
        private var startupID: String?
        private lazy var nativeEffects = VoiceNativeEffects(
            audio: audio, state: state, cue: cue, haptic: haptic, spectrum: runtime.playbackSpectrum)
        private var voiceGeneration: String? {
            didSet {
                if voiceGeneration == nil {
                    state.present(.isVoiceActive(false))
                    state.present(.listeningAnimationID(nil))
                    runtime.endpoints.presentation.homeEffects.replyDidBegin()
                }
            }
        }
        private let cue: any CuePlaying
        private let haptic: any HapticFeedbackProviding
        private let audio: any AudioInputOutput
        private let voiceActivity: any VoiceActivityCapability
        private let synthesis: any SpeechSynthesisCapability
        private let recognition: any SpeechRecognitionCapability
        private var started = false
        private var captureTask: Task<Void, Never>?
        private var captureEpoch: String?
        private lazy var captureRecovery = makeCaptureRecovery()
        private var replyCancellationTask: Task<Void, Never>?
        private lazy var microphone = ListeningCaptureWorkflow(
            start: { [weak self] in
                guard let self else { throw CancellationError() }
                try await self.startMicrophone()
            }, stop: { [weak self] in await self?.stopMicrophone() })
        private var speechAudioStore: AudioCache?
        private var speech: (any VoicePerceptionHandling)?
        private var routeTask: Task<Void, Never>?
        private var cleanupTask: Task<Void, Never>?
        private var speechRuntime: SpeechRuntime { runtime.endpoints.speech.events.runtime }
        private var listeningRevision: UInt64 { speechRuntime.listening.revision }
        private var videoAudioHeld = false { didSet { updateListeningHold() } }
        private func updateListeningHold() { speechRuntime.hold(videoAudioHeld || hasPlaybackBarrier) }
        private var videoListeningGeneration: String?
        public func holdVideoAudioOnBinding() { videoAudioHeld = true }
        public func beginVideoAudio() async throws {
            guard !videoAudioHeld else { throw AudioIOError.busy }
            videoAudioHeld = true
            videoListeningGeneration = voiceGeneration
            try await VoiceRecordingAudioHandoff.run(audio: audio) {
                try await microphone.setEnabled(false)
            }
            let oldEvents = routeTask
            routeTask = nil
            oldEvents?.cancel()
            await oldEvents?.value
            handlingTurn = true
            presentationPhase = .processing
            state.present(.voiceStatus("Recording · Listening paused"))
        }
        public func endVideoAudio(resume: Bool) async throws {
            let previous = videoListeningGeneration
            videoListeningGeneration = nil
            videoAudioHeld = false
            if resume, let previous, previous == voiceGeneration, state.isReady, !changingSettings {
                try await resumeListening(generation: previous)
            }
        }
        private var playbackCount = 0 {
            didSet {
                updateListeningHold()
                state.present(.isReplyActive(playbackCount > 0))
            }
        }
        private var listeningStatus: String {
            let context = audio.captureContext
            guard context.supportsFullDuplex else { return "Limited listening · Recognition pauses while speaking" }
            switch context.echoCancellation {
            case .systemInput: return "Full-duplex listening · System echo cancellation"
            case .voiceProcessing: return "Full-duplex listening · Voice echo cancellation"
            case .unknown, .unavailable: return "Full-duplex listening · Speak during replies"
            }
        }
        private var hasPlaybackBarrier: Bool { playbackCount > 0 && !audio.captureContext.supportsFullDuplex }
        private var handlingTurn = false
        private let log = Logger(subsystem: "dev.mobileharness", category: "AppLifecycle")
        private let wakeTiming = OSSignposter(subsystem: "dev.mobileharness", category: .pointsOfInterest)

        private let audioFiles: (any FileStore)?

        public init(
            runtime: VoiceSessionConnections, state: any ConversationPresenting,
            audio: any AudioInputOutput, cue: any CuePlaying, haptic: any HapticFeedbackProviding,
            synthesis: any SpeechSynthesisCapability, recognition: any SpeechRecognitionCapability,
            voiceActivity: any VoiceActivityCapability, audioFiles: (any FileStore)? = nil
        ) {
            self.audioFiles = audioFiles
            self.runtime = runtime
            self.state = state
            self.cue = cue
            self.haptic = haptic
            self.audio = audio
            self.synthesis = synthesis
            self.recognition = recognition
            self.voiceActivity = voiceActivity
        }

        public func makeReplies(report: @escaping @Sendable (String, String, any Error) -> Void) -> SpeechReplySession {
            SpeechReplySession(synthesis: synthesis, report: report, events: runtime.endpoints.speech.events)
        }

        public func start(perception: any VoicePerceptionHandling, replies: SpeechReplySession) async throws {
            guard !started else { return }
            started = true
            do { try runtime.endpoints.bindVoice(self) } catch {
                started = false
                presentationPhase = .failed
                state.present(.voiceStatus("Voice display is busy"))
                throw ActionHostError.scopeClosed
            }
            do {
                speechAudioStore = replies.store
                speechPlayback = SpeechPlayback(store: replies.store)
                speech = perception
                presentationPhase = .idle
                let request = try UIActions.CueRequest(cue: .wake, volume: 0.85)
                try await nativeEffects.prepareCue(request)
                try Task.checkCancellation()
                nativeEffects.haptic.prepare()
                state.present(.isReady(true))
            } catch {
                await shutdown()
                throw error
            }
        }

        public func shutdown() async {
            guard started else { return }
            state.present(.isReady(false))
            stopVoice()
            await replyCancellationTask?.value
            await cleanupTask?.value
            await speech?.stop()
            speech = nil
            speechAudioStore = nil
            runtime.endpoints.unbindVoice(self)
            speechPlayback = nil
            started = false
        }

        private func startVoice(invocation: any FunctionInput, feedback: SpeechActions.ListeningFeedback) async throws {
            guard speechRuntime.listening.enabled, state.isReady, !changingSettings, !videoAudioHeld,
                voiceGeneration == nil
            else {
                throw CancellationError()
            }
            await beforeVoiceStart()
            guard speechRuntime.listening.enabled, state.isReady, !changingSettings, !videoAudioHeld,
                voiceGeneration == nil, !Task.isCancelled
            else {
                throw CancellationError()
            }
            await replyCancellationTask?.value
            await cleanupTask?.value
            try Task.checkCancellation()
            guard speechRuntime.listening.enabled, state.isReady, !changingSettings, !videoAudioHeld,
                voiceGeneration == nil
            else {
                throw CancellationError()
            }
            projection.beginPresentationSession()
            captureRecovery = makeCaptureRecovery()
            let generation = UUID().uuidString
            voiceGeneration = generation
            resetExpression()
            conversationPresentation.beginRecognitionScope()
            presentationPhase = .loading
            state.present(.voiceStatus("Waking up…"))
            let wakeInterval = wakeTiming.beginInterval("Wake.Activation", id: wakeTiming.makeSignpostID())
            defer { wakeTiming.endInterval("Wake.Activation", wakeInterval) }
            do {
                let feedbackStart = ListeningFeedbackStart()
                nativeEffects.feedbackStart = (invocation.context, feedbackStart)
                defer {
                    feedbackStart.resolve(.failure(CancellationError()))
                    if nativeEffects.feedbackStart?.gate === feedbackStart { nativeEffects.feedbackStart = nil }
                }
                try await ListeningActivationFeedback.run(
                    invocation: invocation, configuration: feedback, feedback: self,
                    prepare: { [self] in try await prepareVoice(generation: generation) },
                    capture: { [self] in try await admitVoice(generation: generation) })
                guard voiceGeneration == generation, !Task.isCancelled else { throw CancellationError() }
                if presentationPhase == .loading {
                    presentationPhase = handlingTurn ? .processing : .listening
                    state.present(
                        .voiceStatus(handlingTurn ? "Replying · Listening paused" : "Listening · Pause to transcribe"))
                }
                try observeAudioEvents(generation: generation)
            } catch {
                if voiceGeneration == generation {
                    let description: String
                    if let failure = error as? ListeningActivationFeedback.Failure {
                        description =
                            failure.actionReport.failureDescription ?? "Listening feedback did not finish. Try again."
                    } else {
                        description = String(describing: error)
                    }
                    stopVoice(
                        message: error is CancellationError
                            ? "Voice stopped" : "Could not start voice input: " + description)
                }
                throw error
            }
        }

        private func observeAudioEvents(generation: String) throws {
            routeTask?.cancel()
            let events = try audio.listenEvents()
            routeTask = Task { [weak self] in
                do {
                    for try await event in events {
                        guard !Task.isCancelled, let self, self.voiceGeneration == generation else { break }
                        self.captureFault(
                            event == .mediaServicesReset
                                ? "System audio service reset"
                                : (event == .interrupted ? "System interrupted audio" : "Audio device changed"),
                            restart: event == .mediaServicesReset)
                        break
                    }
                } catch {
                    if !Task.isCancelled, let self, self.voiceGeneration == generation {
                        self.captureFault("Could not connect to audio events: \(error)")
                    }
                }
                await events.cancel()
                await events.join()
            }
        }

        private func prepareVoice(generation: String) async throws {
            try Task.checkCancellation()
            guard voiceGeneration == generation else { throw CancellationError() }
            if case .unavailable(let reason) = await recognition.availability {
                throw CapabilityError.unavailable(reason)
            }
            guard voiceGeneration == generation else { throw CancellationError() }
            if case .unavailable(let reason) = await voiceActivity.availability {
                throw CapabilityError.unavailable(reason)
            }
            state.present(.voiceStatus("Preparing microphone…"))
            try await audio.requestPermissions()
            guard voiceGeneration == generation else { throw CancellationError() }
            try Task.checkCancellation()
            guard started, speech != nil else { throw CapabilityError.sessionClosed }
        }

        private func admitVoice(generation: String) async throws {
            try Task.checkCancellation()
            guard voiceGeneration == generation, let speech else { throw CancellationError() }
            try await speech.openCapture(sessionID: generation)
            try Task.checkCancellation()
            guard voiceGeneration == generation else { throw CancellationError() }
            handlingTurn = hasPlaybackBarrier || videoAudioHeld
            if !handlingTurn {
                try await microphone.setEnabled(true)
            }
        }

        private func validateFeedback(_ invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            let context = invocation.context
            if context.correlationID == nil {
                guard voiceGeneration != nil else { throw CancellationError() }
            } else {
                guard acceptsPlayback(context) else { throw CancellationError() }
            }
        }

        public func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws {
            try await nativeEffects.playCue(request, invocation: invocation) {
                guard !self.videoAudioHeld else { throw AudioIOError.busy }
                try self.validateFeedback(invocation)
            }
        }
        public func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws {
            try await nativeEffects.vibrate(request, invocation: invocation) { try self.validateFeedback(invocation) }
        }

        private func startMicrophone() async throws {
            try Task.checkCancellation()
            guard let generation = voiceGeneration, speechRuntime.listening.enabled, !hasPlaybackBarrier,
                !videoAudioHeld, let speech
            else {
                throw CancellationError()
            }
            try await audio.startCapture(preferSpatial: false)
            try Task.checkCancellation()
            guard voiceGeneration == generation, speechRuntime.listening.enabled, !hasPlaybackBarrier, !videoAudioHeld
            else {
                throw CancellationError()
            }
            let epoch = UUID().uuidString
            captureEpoch = epoch
            state.present(.isVoiceActive(true))
            state.present(.listeningAnimationID(generation))
            state.present(.voiceStatus(listeningStatus))
            try await speech.startInput(sessionID: generation)
            captureTask = Task { [weak self] in
                do {
                    try await speech.waitForInput()
                    guard !Task.isCancelled, let self, self.voiceGeneration == generation, self.captureEpoch == epoch
                    else {
                        return
                    }
                    await self.stopPerception(message: "Recording ended. Start listening again.")
                } catch is CancellationError {
                    guard !Task.isCancelled, let self, self.voiceGeneration == generation, self.captureEpoch == epoch
                    else { return }
                    await self.stopPerception(message: "Voice input stopped. Start listening again.")
                } catch {
                    guard let self, self.voiceGeneration == generation, self.captureEpoch == epoch else { return }
                    let message: String
                    if let gap = error as? AudioCaptureDiscontinuity {
                        if gap.previousSampleRate != gap.actualSampleRate {
                            message = "Audio sample rate changed. Hold to retry."
                        } else {
                            message = String(
                                format: "Audio capture timing error (%.1f ms). Hold to retry.", gap.gapSeconds * 1000)
                        }
                    } else if error as? AudioIOError == .overflow {
                        message = "Recording buffer filled. Hold to retry."
                    } else {
                        message = "Recording interrupted: \(String(describing: error))"
                    }
                    await self.stopPerception(message: message, restart: error as? AudioIOError != .interrupted)
                }
            }
        }

        private func stopMicrophone() async {
            captureEpoch = nil
            let retiring = captureTask
            captureTask = nil
            retiring?.cancel()
            await audio.stopCapture()
            await speech?.stopInput()
            await retiring?.value
            state.present(.microphoneSpectrum(AudioSpectrum.silence))
        }

        public func beginSettingsChange() async {
            settingsChanges += 1
            stopVoice()
            await cleanupTask?.value
            await replyCancellationTask?.value
        }

        public func stopVoiceAndWait() async {
            // A pending voice start may be joining diagnostic cleanup; only stop an admitted voice session.
            if voiceGeneration != nil { stopVoice() }
            await cleanupTask?.value
            await replyCancellationTask?.value
        }

        public func endSettingsChange() {
            settingsChanges = max(0, settingsChanges - 1)
        }

        public func prepareListening(pressed: Bool, invocation: any FunctionInput) async throws {
            try Task.checkCancellation()
            guard started, !changingSettings
            else { throw ActionHostError.unauthorized }
            guard pressed else { return }
            let request = try UIActions.CueRequest(cue: .wake, volume: 0.85)
            try await nativeEffects.prepareCue(request)
        }
        private func requestReplyCancellation() {
            guard replyCancellationTask == nil else { return }
            replyCancellationTask = Task { [weak self] in
                guard let self else { return }
                defer { replyCancellationTask = nil }
                await cancelReplyWork()
            }
        }
        private func cancelReplyWork() async {
            do {
                try await VoiceReplyCancellation.run(
                    cancelReply: runtime.cancelReply,
                    waitForPlaybackStop: { await self.audio.waitForPlaybackStop() },
                    cleanupAudio: {
                        await self.speechAudioStore?.cancelAll()
                    })
            } catch is CancellationError {} catch {
                state.present(.listeningControlMessage("Could not stop the reply：\(error)"))
                record(state.listeningControlMessage ?? "Could not stop the reply")
            }
        }

        public func requireListeningStart() throws {
            guard started, state.isReady, !changingSettings, !videoAudioHeld, speech != nil
            else { throw SpeechActionError.listeningUnavailable }
        }

        public func applyListening(
            _ policy: SpeechActions.ListeningPolicy, userInitiated: Bool,
            feedback: SpeechActions.ListeningFeedback, invocation: any FunctionInput
        ) async throws {
            guard listeningRevision == policy.revision else { throw CancellationError() }
            updateListeningHold()
            traceListening("policy.applied")
            if !policy.enabled {
                if userInitiated { requestReplyCancellation() }
                stopVoice(message: "Voice stopped", cancelReply: userInitiated)
                await cleanupTask?.value
                if let failure = audio.cleanupFailure { throw failure }
                return
            }
            do {
                try await activateListening(feedback: feedback, invocation: invocation)
            } catch {
                if listeningRevision == policy.revision, voiceGeneration == nil,
                    let revoked = speechRuntime.retireListening()
                {
                    await speechRuntime.notify(revoked, userInitiated: true)
                }
                throw error
            }
            guard listeningRevision == policy.revision else { throw CancellationError() }
            if captureRecovery.blocked, let generation = voiceGeneration {
                let previous = captureRecovery
                previous.invalidate()
                await previous.wait()
                try Task.checkCancellation()
                guard voiceGeneration == generation, listeningRevision == policy.revision else {
                    throw CancellationError()
                }
                let replacement = makeCaptureRecovery()
                captureRecovery = replacement
                replacement.request("Start listening again")
                await replacement.wait()
                try Task.checkCancellation()
                if replacement.blocked { throw SpeechActionError.listeningUnavailable }
            }
        }

        private func activateListening(
            feedback: SpeechActions.ListeningFeedback, invocation: any FunctionInput
        ) async throws {
            try Task.checkCancellation()
            if voiceGeneration == nil {
                startupTask?.cancel()
                let id = UUID().uuidString
                startupID = id
                let task = Task { [weak self] in
                    guard let self else { throw CancellationError() }
                    try await self.startVoice(invocation: invocation, feedback: feedback)
                }
                startupTask = task
                try await withTaskCancellationHandler {
                    try await task.value
                    try Task.checkCancellation()
                } onCancel: {
                    task.cancel()
                    Task { @MainActor [weak self] in
                        guard let self, self.startupID == id else { return }
                        self.stopVoice()
                    }
                }
                return
            }
            guard let generation = voiceGeneration else { return }
            if !hasPlaybackBarrier && !videoAudioHeld { try await resumeListening(generation: generation) }
        }

        private func stopPerception(message: String, restart: Bool = true) async {
            captureFault(message, restart: restart)
        }

        private func captureFault(_ message: String, restart: Bool = true) {
            guard voiceGeneration != nil else { return }
            // Schedule retirement separately: the capture/event consumer must return before it is joined.
            captureEpoch = nil
            routeTask?.cancel()
            state.present(.isVoiceActive(false))
            state.present(.listeningAnimationID(nil))
            presentationPhase = .failed
            state.present(.voiceStatus(restart ? "Resuming listening…" : "Listening stopped. Hold to try again."))
            record(message)
            captureRecovery.request(message, restart: restart)
        }

        private func makeCaptureRecovery() -> VoiceCaptureRecovery {
            VoiceCaptureRecovery(
                retire: { [weak self] in
                    guard let self else { throw CancellationError() }
                    let events = self.routeTask
                    self.routeTask = nil
                    events?.cancel()
                    await events?.value
                    await self.microphone.stop()
                    await self.audio.stop()
                    await self.speech?.closeCapture()
                    if let failure = self.audio.cleanupFailure { throw failure }
                },
                restore: { [weak self] in
                    guard let self, let generation = self.voiceGeneration,
                        self.state.isReady, !self.changingSettings
                    else { throw CancellationError() }
                    try Task.checkCancellation()
                    try await self.speech?.openCapture(sessionID: generation)
                    try Task.checkCancellation()
                    guard self.voiceGeneration == generation else { throw CancellationError() }
                },
                resume: { [weak self] in
                    guard let self, let generation = self.voiceGeneration else { throw CancellationError() }
                    try await self.resumeListening(generation: generation)
                },
                interruptRestore: { [weak self] in self?.microphone.invalidate() },
                report: { [weak self] message in
                    self?.state.present(.isVoiceActive(false))
                    self?.state.present(.listeningAnimationID(nil))
                    self?.state.present(.voiceStatus("Listening stopped. Hold to try again."))
                    self?.presentationPhase = .failed
                    self?.record(message)
                })
        }

        public func stopVoice(message: String = "Voice stopped") {
            stopVoice(message: message, cancelReply: true)
        }

        private func stopVoice(message: String, cancelReply: Bool) {
            let previousRecovery = captureRecovery
            previousRecovery.invalidate()
            let oldGeneration = voiceGeneration
            if cancelReply,
                oldGeneration != nil || startupTask != nil || handlingTurn || hasPlaybackBarrier || state.isReplyActive
            {
                requestReplyCancellation()
            }
            if cancelReply {
                conversationPresentation.suspendReplies()
                nativeEffects.cue.stop()
                audio.stopPlayback()
                playbackActive = false
                resetExpression()
                state.present(.playbackSpectrum(AudioSpectrum.silence))
            }
            let revocation = speechRuntime.retireListening()
            voiceGeneration = nil
            captureEpoch = nil
            microphone.invalidate()
            presentationPhase =
                message == "Voice stopped" || message == "Speech submitted and stopped" ? .idle : .failed
            state.present(.microphoneSpectrum(AudioSpectrum.silence))
            startupTask?.cancel()
            // Before voice admission this task only joins diagnostics; joining it here would form a cleanup cycle.
            let previousStartup = oldGeneration == nil ? nil : startupTask
            startupTask = nil
            startupID = nil
            let previousCleanup = cleanupTask
            let previousSpeech = speech
            let previousEvents = routeTask
            routeTask = nil
            previousEvents?.cancel()
            cleanupTask = Task {
                async let notification: Void = speechRuntime.notify(revocation, userInitiated: true)
                await previousCleanup?.value
                await previousRecovery.wait()
                await previousEvents?.value
                if cancelReply { await audio.waitForPlaybackStop() }
                await microphone.stop()
                _ = try? await previousStartup?.value
                if cancelReply {
                    await audio.stop()
                } else {
                    await audio.stopCapture()
                }
                await previousSpeech?.closeCapture()
                await notification
            }
            captureTask?.cancel()
            routeTask?.cancel()
            routeTask = nil
            state.present(.microphoneSpectrum(AudioSpectrum.silence))
            handlingTurn = false
            state.present(.voiceStatus(message))
        }

        public func observeTranscript(_ text: String, turnID: String) {
            guard speechRuntime.bindings.withLock({ $0.recognitionTurn == turnID }) else { return }
            record("User (voice): \(text)")
        }
        private func traceListening(_ point: String) {
            let value =
                "voice.\(point) revision=\(listeningRevision) paused=\(speechRuntime.listening.paused) playback=\(playbackCount) generation=\(voiceGeneration != nil) capture=\(captureEpoch != nil) handling=\(handlingTurn) video=\(videoAudioHeld)"
            Logger(subsystem: "dev.mobileharness", category: "SpeechListening").notice("\(value, privacy: .public)")
        }
        private func resumeListening(generation: String) async throws {
            traceListening("resume.begin")
            defer { traceListening("resume.end") }
            func canResume() -> Bool {
                voiceGeneration == generation && speechRuntime.listening.enabled && !hasPlaybackBarrier
                    && !videoAudioHeld
                    && !captureRecovery.blocked
            }
            guard canResume() else { return }
            do { try await speech?.resumeListening() } catch is CancellationError {
                traceListening("resume.cancelled")
                try Task.checkCancellation()
            } catch {
                record("Could not resume speech recognition: \(error)")
                state.present(.voiceStatus("Listening stopped. Hold to try again."))
                throw error
            }
            traceListening("resume.perceptionReturned")
            guard voiceGeneration == generation else { return }
            guard canResume() else {
                _ = await speech?.acquirePlaybackAdmission()
                return
            }
            handlingTurn = false
            do { try await microphone.setEnabled(true) } catch is CancellationError {
                throw CancellationError()
            } catch {
                if voiceGeneration == generation { captureFault("Could not resume microphone capture: \(error)") }
                throw error
            }
            guard canResume() else { return }
            try observeAudioEvents(generation: generation)
            // Commit after resume acknowledgment; its emitted perception update may arrive while admission is closed.
            presentationPhase = .listening
            state.present(.voiceStatus(listeningStatus))
            traceListening("resume.committed")
        }
        private var targetPlaybackVolume: Double = 1
        private var activeSpeechPlayback: SpeechPlaybackControl?

        public func setVolume(_ volume: Double) {
            targetPlaybackVolume = volume
            activeSpeechPlayback?.setVolume(volume)
        }

        public func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws {
            try invocation.requireActiveCall()
            guard !videoAudioHeld else { throw AudioIOError.busy }
            guard let speechPlayback else { throw ActionHostError.scopeClosed }
            guard acceptsPlayback(invocation.context) else { throw CancellationError() }
            let playbackNode = runtime.endpoints.speech.events.playback
            let audioID: String?
            switch source {
            case .cached(let id): audioID = id
            case .file: audioID = nil
            }
            let identity = PlaybackIdentity(executionID: invocation.executionID, audioID: audioID)
            playbackCount += 1
            var playbackFailure: (any Error)?
            do {
                try Task.checkCancellation()
                // A confirmed utterance completes before output takes microphone admission.
                if let speech {
                    while !(await speech.acquirePlaybackAdmission()) {
                        try Task.checkCancellation()
                        guard acceptsPlayback(invocation.context), !videoAudioHeld else {
                            throw CancellationError()
                        }
                        guard await speech.isRunning() else { throw CapabilityError.sessionClosed }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
                handlingTurn = true
                // Playback admission already suppresses VAD/ASR; retain the native capture generation.
                guard acceptsPlayback(invocation.context), !videoAudioHeld else { throw CancellationError() }
                guard activeSpeechPlayback == nil else { throw AudioIOError.busy }
                let playbackControl = SpeechPlaybackControl()
                playbackControl.didPause = { playbackNode.pauseChanged(identity, isPaused: $0) }
                playbackControl.setVolume(targetPlaybackVolume)
                activeSpeechPlayback = playbackControl
                defer {
                    activeSpeechPlayback = nil
                    playbackControl.audioControl.close()
                }
                if let register = ActionControlRegistration.register { try await register(playbackControl) }
                let envelope = invocation.context
                let executionID = invocation.executionID
                let cachedID: String?
                switch source {
                case .cached(let id): cachedID = id
                case .file: cachedID = nil
                }
                let play: @Sendable (AudioStream, any FunctionInput) async throws -> Void = { [weak self] stream, _ in
                    guard let self else { throw CancellationError() }
                    try await self.play(
                        stream, executionID: executionID, cachedID: cachedID, envelope: envelope,
                        control: playbackControl.audioControl)
                }
                switch source {
                case .cached(let id):
                    try await speechPlayback.play(audioID: id, invocation: invocation, using: play)
                case .file(let id):
                    guard let audioFiles else { throw ActionHostError.scopeClosed }
                    try await speechPlayback.play(fileID: id, files: audioFiles, invocation: invocation, using: play)
                }
            } catch {
                playbackFailure = error
            }
            playbackNode.ended(identity, error: playbackFailure ?? (Task.isCancelled ? CancellationError() : nil))
            let restorationFailure = await finishPlayback()
            if let failure = playbackFailure ?? restorationFailure { throw runtime.adaptFailure(failure) }
            try Task.checkCancellation()
        }

        private func finishPlayback() async -> (any Error)? {
            playbackCount -= 1
            traceListening("playback.finished")
            guard let generation = voiceGeneration else { return nil }
            // Join immediate restoration even if the playback Action was cancelled. Consent/session/policy
            // fences inside resumeListening prevent a user-off or another reply from reopening capture.
            let restoration = Task { try await resumeListening(generation: generation) }
            do {
                try await restoration.value
                return nil
            } catch is CancellationError {
                return CancellationError()
            } catch {
                record("Could not resume listening: \(error)")
                captureFault("Could not resume listening: \(error)")
                return error
            }
        }

        private func play(
            _ stream: AudioStream, executionID: String, cachedID: String?, envelope: ActionExecutionContext,
            control: AudioPlaybackControl
        ) async throws {
            guard let output = runtime.endpoints.speech.events.runtime.bindings.withLock({ $0.output }) else {
                throw SpeechQueueError.notRunning
            }
            try await output.preparePlayback(
                execution: executionID, cachedID: cachedID, input: envelope.inputID)
            var started = false
            try await nativeEffects.play(
                stream, control: control,
                validate: { [weak self] in
                    guard let self, self.acceptsPlayback(envelope), !self.videoAudioHeld else {
                        throw CancellationError()
                    }
                }, playbackAllowed: { [weak self] in self?.acceptsPlayback(envelope) ?? false },
                activeChanged: { [weak self] active, time in
                    guard let self else { return }
                    if active, !started {
                        started = true
                        self.runtime.endpoints.speech.events.playback.began(
                            .init(executionID: executionID, audioID: cachedID), stream: stream, time: time)
                    }
                    if started { self.playbackActive = active }
                    await output.playbackChanged(audioID: executionID, active: active)
                })
        }

        private func acceptsPlayback(_ context: ActionExecutionContext) -> Bool {
            started && state.isReady && conversationPresentation.acceptsPlayback(context)
        }

        private func resetExpression() { projection.resetExpression() }
        public func presentTranscript(_ text: String, invocation: any FunctionInput) throws {
            try projection.presentTranscript(text, invocation: invocation)
        }
        public func finishTranscript(invocation: any FunctionInput) throws {
            try projection.finishTranscript(invocation: invocation)
        }
        public func beginReplyTurn(invocation: any FunctionInput) throws {
            try projection.beginReplyTurn(invocation: invocation)
        }
        public func presentVoiceState(_ value: UIActions.VoiceState, invocation: any FunctionInput) throws {
            try projection.presentVoiceState(value, invocation: invocation)
        }
        public func setExpression(_ value: UIActions.Emotion, invocation: any FunctionInput) throws {
            try projection.setExpression(value, invocation: invocation)
        }
        public func presentExpression(_ value: UIActions.Emotion, invocation: any FunctionInput) async throws {
            try await projection.presentExpression(value, invocation: invocation)
        }
        public func restoreExpression(invocation: any FunctionInput) async throws {
            try await projection.restoreExpression(invocation: invocation)
        }
        public func present(_ text: String, invocation: any FunctionInput) throws {
            try projection.present(text, invocation: invocation)
            record(text)
        }

        public func show(_ envelope: ActionOutputObservation) async {
            switch envelope.kind {
            case .tool(let path): record("Tool call: \(path)")
            case .control(let state):
                record("Status: \(state)")
            // Factual Agent errors are projected by the root failure observer, never copied into captions.
            case .other: break
            }
        }
        private func record(_ text: String) {
            log.debug("\(text, privacy: .private)")
        }
    }

#endif
