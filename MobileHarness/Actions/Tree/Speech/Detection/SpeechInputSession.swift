import Foundation
import FunctionContracts
import ModelKit
import OSLog
import PlatformKit
import StorageFiles
import UI

/// A single authorized voice run. Only this actor consumes the ordered microphone stream.
package actor SpeechInputSession {
    enum Lifecycle { case registered, running, paused, stopped }
    let input = OrderedEventInput<SpeechInputEvent>()
    let nodes: SpeechEventNodes
    var features = DetectionFeatures()
    var enhancementActive = false
    var recognitionEnabled = true
    var locale = "auto"

    package func listen(_ handler: @escaping @Sendable (SpeechInputEvent) async throws -> Void) async throws {
        try await input.listen(handler)
    }

    package func bindVocabulary(_ read: @escaping @Sendable () async throws -> SpeechVocabulary) {
        keywordSettings = read
    }

    package nonisolated var listeningEnabled: Bool {
        nodes.runtime.bindings.withLock { $0.input === self && $0.listening.enabled }
    }
    package nonisolated var listeningTicket: UUID? {
        nodes.runtime.bindings.withLock { $0.input === self ? $0.ticket : nil }
    }
    func listeningChanged(_ policy: SpeechActions.ListeningPolicy, userInitiated: Bool) async {
        guard residentListening, listeningTicket != nil else { return }
        if !policy.enabled {
            revokedRecognitionGeneration = vadGeneration
            recognitionSuspended = true
        }
        await deliver(.listening(policy, userInitiated: userInitiated))
    }

    package func statistics() -> (count: Int, suppressed: Int, active: Bool) {
        (processed, suppressedMicrophonePackets, phase == .speaking || phase == .processing)
    }

    func deliver(_ event: SpeechInputEvent) async {
        do { try await input.emit(event) } catch {
            Logger(subsystem: "dev.mobileharness", category: "SpeechInput").error(
                "Input publication failed: \(String(describing: error), privacy: .public)")
        }
    }

    let microphoneSpectrum: (any SpectrumPresenting)?
    let microphoneInput: (any AudioCaptureObserving)?
    let microphoneObservation: (@MainActor @Sendable (MicrophoneObservation) -> Void)?
    var nativeInput: Task<Void, any Error>?
    var nativeInputEpoch: UUID?
    var microphoneAdmissionOpenedAt: ContinuousClock.Instant?
    var nativeProcessing = false
    private var changingInput = false
    private var waitingReader: CheckedContinuation<Void, Never>?

    private func beginChange() throws {
        guard !changingInput else { throw CapabilityError.inputBusy }
        changingInput = true
    }
    private func endChange() {
        changingInput = false
        resumeReader()
    }
    func resumeReader() {
        waitingReader?.resume()
        waitingReader = nil
    }
    func awaitConfiguration() async {
        if changingInput {
            await withCheckedContinuation { waitingReader = $0 }
        }
    }
    var nativePacketWaiters: [String: CheckedContinuation<Void, any Error>] = [:]
    package internal(set) var suppressedMicrophonePackets = 0
    var nativeCaptureGeneration: String?
    package enum Mode: Sendable { case speechAndSoundSource, soundSourceOnly, keywordTest }
    let mode: Mode
    let keywordTestAudio: (@Sendable ([Float]) async throws -> Void)?
    let keywordSpotting: (any KeywordSpottingCapability)?
    var keywordLexicon: SpeechVocabulary?
    var keywordSettings: (@Sendable () async throws -> SpeechVocabulary)?
    private let keywordDetection: @Sendable () async throws -> (enabled: Bool, threshold: Double)
    var keywordDetectionEnabled = false
    var keywordThreshold = SpeechKeyword.defaultThreshold
    var keywordProbe: SpeechKeywordProbe?
    var keywordRetirement: Task<Void, Never>?
    var wakeNames: SpeechWakeNameNode?
    var wakeCandidate = false
    var wakeProfile: WakeNameProfile?
    var unavailableWakeRevision: UUID?
    var wakeStream: SpeechAcousticSession?
    var wakeAlignment: [WakeNameAlignment] = []
    var interruptionHit: SpeechKeywordMatch?
    var wakeHit: SpeechKeywordMatch?
    var wakeLastVoice: Duration?
    var wakeOnset: Duration?
    var wakeTail: [Float] = []
    var wakePending: (label: String, time: Duration, detection: SpeechKeywordMatch.Detection?)?
    package func bindWakeNames(_ names: SpeechWakeNameNode) {
        wakeNames = names
    }
    var keywordPreRoll: [Float] = []
    var keywordSawSpeech = false
    let speechDetection: @Sendable () async throws -> (windows: Int, threshold: Double)
    var detectionSettings = (windows: 8, threshold: 0.65)
    var vadGeneration: String?
    private var revokedRecognitionGeneration: String?
    func acceptsRecognition(_ generation: String?) -> Bool {
        vadGeneration == generation && (!residentListening || listeningEnabled)
            && (generation == nil || generation != revokedRecognitionGeneration)
    }
    var recentVADWindows: [Duration] = []
    var vadWindowSequence: UInt64 = 0
    var lastRecognitionWindow: UInt64?
    var publishedVADWindowSequence: UInt64 = 0
    var utteranceEnergy: (utterance: String, policy: SpeechEnergyBands)?
    var speechFrameSequence: UInt64 = 0
    var calibrationFormat: (layout: MicrophoneChannelLayout, rate: Int)?
    let recognizer: any SpeechRecognitionCapability
    var pipeline: SpeechRecognitionPipeline
    private let speechEnhancementEnabled: @Sendable () async throws -> Bool
    var sessionID: String
    let detectsKeywords: Bool
    let residentListening: Bool
    var captureOpen: Bool
    var fullDuplex = false
    /// An onset candidate has been published and neither confirmed nor cleared yet.
    var onsetCandidatePublished = false
    var oldestWindowBeforeOnset: Duration?
    var recognitionEvents: SpeechRecognitionNode { nodes.recognition }
    var recognitionTurn: SpeechRecognitionNode.Turn?

    var publishedRecognitionFinal = false
    var lifecycle: Lifecycle = .registered
    var lastSequence: UInt64?
    var lastTimestamp: TimeInterval?
    package var processed = 0
    var recognitionSuspended = false
    package var suspended: Bool { recognitionSuspended }
    var playbackAdmission = UUID()
    var activeInput: SpeechInputContext?
    var currentTurn: SpeechTurn?
    var turnOrdinal: UInt64 = 0

    package var phase: SpeechPhase = .listening
    var soundEstimator = SoundSourceEstimator()
    var soundLayout: MicrophoneChannelLayout?
    var soundRate: Int?
    package init(
        recognition: any SpeechRecognitionCapability, vad: any VoiceActivityCapability,
        enhancement: (any SpeechEnhancementCapability)? = nil,
        speechEnhancementEnabled: @escaping @Sendable () async throws -> Bool = { false },
        keywordSpotting: (any KeywordSpottingCapability)? = nil,
        endpointConfirmation: (any SpeechEndpointCapability)? = nil,
        keywordDetection: @escaping @Sendable () async throws -> (enabled: Bool, threshold: Double) = { (false, 0.25) },
        sessionID: String, detectsKeywords: Bool = false,
        mode: Mode = .speechAndSoundSource, residentListening: Bool = false,
        microphoneInput: (any AudioCaptureObserving)? = nil,
        microphoneSpectrum: (any SpectrumPresenting)? = nil,
        microphoneObservation: (@MainActor @Sendable (MicrophoneObservation) -> Void)? = nil,
        keywordTestAudio: (@Sendable ([Float]) async throws -> Void)? = nil,
        speechDetection: @escaping @Sendable () async throws -> (windows: Int, threshold: Double) = { (8, 0.65) },
        events: SpeechEventNodes = .init(), vocabulary: SpeechVocabulary? = nil
    ) throws {
        recognizer = recognition
        nodes = events
        if residentListening {
            guard mode == .speechAndSoundSource else { throw SpeechAdmissionError.scopeClosed }
        }
        self.microphoneSpectrum = microphoneSpectrum
        self.microphoneInput = microphoneInput
        self.microphoneObservation = microphoneObservation
        self.pipeline = try SpeechRecognitionPipeline(
            recognition: recognition, vad: vad, enhancement: enhancement, endpoint: endpointConfirmation)
        self.speechEnhancementEnabled = speechEnhancementEnabled
        self.keywordSpotting = keywordSpotting
        keywordLexicon = vocabulary
        self.keywordDetection = keywordDetection
        self.speechDetection = speechDetection
        self.sessionID = sessionID
        self.detectsKeywords = detectsKeywords
        self.mode = mode
        self.keywordTestAudio = keywordTestAudio
        self.residentListening = residentListening
        self.captureOpen = !residentListening
    }
    package func start(source: String) async throws {
        guard lifecycle == .registered, !source.isEmpty else { throw SpeechAdmissionError.notRunning }
        nodes.runtime.bindings.withLock {
            $0.inputSource = source
            $0.input = self
            $0.ticket = UUID()
            $0.recognitionTurn = nil
        }

        if mode != .speechAndSoundSource || residentListening {
            try Task.checkCancellation()
            lifecycle = .running

            return
        }
        detectionSettings = try await speechDetection()
        let session = try await pipeline.open()
        guard lifecycle == .registered, !Task.isCancelled else {
            await session.cancel()
            throw CancellationError()
        }
        pipeline.install(session)
        lifecycle = .running

        prepareRecognitionTurn()
    }
    package func isUtteranceActive() -> Bool { phase == .speaking || phase == .processing }
    package func acquirePlaybackAdmission() async -> Bool {
        if fullDuplex { return lifecycle == .running }
        guard lifecycle == .running, !isUtteranceActive() else { return false }
        playbackAdmission = UUID()
        recognitionSuspended = true
        await endVADCapture()

        traceListening("playback.acquired")
        return true
    }
    package func pauseAudioAdmission() async throws {
        guard await acquirePlaybackAdmission() else { throw CapabilityError.inputBusy }
    }
    private func traceListening(_ point: String) {
        let value =
            "perception.\(point) enabled=\(listeningEnabled) capture=\(captureOpen) awaiting=\(recognitionSuspended) nativeProcessing=\(nativeProcessing) phase=\(phase.rawValue)"
        Logger(subsystem: "dev.mobileharness", category: "SpeechListening").notice("\(value, privacy: .public)")
    }
    /// Onset evidence for false-trigger analysis: gates and levels only, never audio or text.
    func traceOnset(
        _ onset: SpeechOnsetPolicy, playing: Bool, probability: Float, level: Float, gates: SpeechLevelAdmission.Gates
    ) {
        let value =
            "onset playing=\(playing) probability=\(probability) onsetThreshold=\(onset.onsetThreshold) windows=\(onset.onsetWindows) level=\(level)dBFS noiseFloor=\(gates.noiseFloor) onsetLevel=\(gates.onset) continuationLevel=\(gates.continuation) fullDuplex=\(fullDuplex)"
        Logger(subsystem: "dev.mobileharness", category: "SpeechOnset").notice("\(value, privacy: .public)")
    }
    package func resumeListening() async throws {
        traceListening("resume.begin")
        defer { traceListening("resume.end") }
        guard lifecycle == .running, recognitionSuspended else { return }
        guard !residentListening || (captureOpen && listeningEnabled) else { return }
        let admission = playbackAdmission
        // Wait for the current native packet before resetting its ASR/VAD state.
        try await joinNativePacket()
        traceListening("resume.joined")
        guard admission == playbackAdmission else { return }
        guard lifecycle == .running else { throw SpeechAdmissionError.notRunning }
        guard !residentListening || (captureOpen && listeningEnabled) else { return }
        guard let activeInput else {
            microphoneAdmissionOpenedAt = .now
            recognitionSuspended = false
            phase = .listening

            return
        }
        traceListening("resume.reset.begin")
        try await resetListening(after: activeInput, discardEarlierPCM: true)
        traceListening("resume.reset.end")
        guard !recognitionSuspended else { return }
        try await transition(to: .listening, input: activeInput)
    }
    package func pause() async -> Bool {
        lifecycle = .paused
        let keepAdmission = microphoneInput == nil && captureOpen
        await closeCapture()
        captureOpen = keepAdmission
        return keepAdmission
    }

    package func resume() throws {
        guard lifecycle == .paused else { throw SpeechAdmissionError.notRunning }
        lifecycle = .running
        if captureOpen { prepareRecognitionTurn() }
    }

    package func stop() async {

        lifecycle = .stopped
        nodes.runtime.bindings.withLock {
            if $0.input === self {
                $0.input = nil
                $0.inputSource = nil
                $0.ticket = UUID()
                $0.recognitionTurn = nil
            }
        }
        nativeInput?.cancel()
        await pipeline.cancel()
        await stopInput()
        await endVADCapture()

        soundEstimator.reset()
        pipeline.clear()
        activeInput = nil
        await input.close()
    }

    /// The native route decides whether capture can stay open during playback.
    package func setCaptureDuplex(_ supported: Bool) async {
        microphoneAdmissionOpenedAt = nil
        fullDuplex = supported
        nodes.setDuplex(supported)
    }
    package func openCapture(sessionID: String) async throws {
        guard residentListening, lifecycle == .running, listeningEnabled else {
            throw SpeechAdmissionError.notRunning
        }
        await closeCapture()
        guard lifecycle == .running, listeningEnabled else { throw SpeechAdmissionError.notRunning }
        self.sessionID = sessionID
        captureOpen = true
        recognitionEnabled = true
        locale = "auto"
        recognitionSuspended = false
        phase = .listening

        prepareRecognitionTurn()
    }
    package func closeCapture() async {
        captureOpen = false
        nodes.runtime.bindings.withLock { if $0.input === self { $0.recognitionTurn = nil } }

        nativeInput?.cancel()
        await pipeline.cancel()
        await stopInput()
        await endVADCapture()

        pipeline.clear()
        activeInput = nil
        currentTurn = nil
        lastSequence = nil
        lastTimestamp = nil
        soundEstimator.reset()
        await pipeline.resetAudio()
    }

    package func configureEnhancement() async throws {
        let enabled = mode != .soundSourceOnly ? try await speechEnhancementEnabled() : false
        try await pipeline.configure(enabled: enabled)
        enhancementActive = enabled
    }
    func readKeywordDetection() async -> (enabled: Bool, threshold: Float) {
        let defaults = (false, SpeechKeyword.defaultThreshold)
        guard mode == .speechAndSoundSource, keywordSpotting != nil else { return defaults }
        do {
            let settings = try await keywordDetection()
            return (settings.enabled, Float(settings.threshold))
        } catch is CancellationError {
            return defaults
        } catch {
            Logger(subsystem: "dev.mobileharness", category: "SpeechKeyword").error(
                "Fast interrupt preference unavailable: \(String(describing: error), privacy: .public)")
            return defaults
        }
    }
    package func bindMicrophoneGeneration(
        _ generation: String?,
        keywordDetection: (enabled: Bool, threshold: Float) = (false, SpeechKeyword.defaultThreshold)
    ) {
        resetKeywordProbe()
        keywordDetectionEnabled = generation != nil && keywordDetection.enabled
        keywordThreshold = keywordDetection.threshold
        nativeCaptureGeneration = generation
        calibrationFormat = nil
        speechFrameSequence = 0
        lastSequence = nil
        lastTimestamp = nil
        soundEstimator.reset()
        soundLayout = nil
        soundRate = nil
    }
}

extension SpeechInputSession {
    private func checkDetection(_ id: String) throws {
        try Task.checkCancellation()
        guard lifecycle == .running, captureOpen, !residentListening || listeningEnabled,
            nativeCaptureGeneration == id, nativeInputEpoch != nil
        else { throw ActionHostError.scopeClosed }
    }

    package func detection(for capture: String) throws -> NodeClient<Speech.Detection>? {
        guard residentListening else { return nil }
        guard capture == sessionID, nativeInputEpoch == nil else {
            if capture != sessionID { throw SpeechAdmissionError.scopeClosed }
            throw CapabilityError.inputBusy
        }
        let context = try nodes.runtime.bindings.withLock { value in
            guard value.input === self, let source = value.inputSource else {
                throw ActionHostError.scopeClosed
            }
            return ActionExecutionContext(source: source, inputID: capture)
        }
        return nodes.client(Speech.Detection.self, context: context, grant: self)
    }

    func startDetection(
        capture: String,
        _ voice: Bool?, _ keyword: Bool?, _ direction: Bool?, _ spectrum: Bool?,
        _ enhanced: Bool?
    ) async throws -> String {
        guard residentListening, listeningEnabled, captureOpen else { throw ActionHostError.unauthorized }
        guard sessionID == capture else { throw ActionHostError.scopeClosed }
        let created = nativeInput == nil
        if created { try await startInput(sessionID: sessionID) }
        guard let id = nativeCaptureGeneration else { throw ActionHostError.scopeClosed }
        do {
            try await configureDetection(id, voice, keyword, direction, spectrum, enhanced)
            return id
        } catch {
            if created { await stopInput() }
            throw error
        }
    }

    func configureDetection(
        _ id: String, _ voice: Bool?, _ keyword: Bool?, _ direction: Bool?,
        _ spectrum: Bool?, _ enhanced: Bool?
    ) async throws {
        try checkDetection(id)
        try beginChange()
        defer { endChange() }
        let next = DetectionFeatures(
            voiceActivity: voice ?? features.voiceActivity,
            keyword: keyword ?? (voice == false ? false : features.keyword),
            soundDirection: direction ?? features.soundDirection, spectrum: spectrum ?? features.spectrum,
            enhancement: enhanced ?? features.enhancement)
        guard next != features else { return }
        guard !nativeProcessing, currentTurn == nil else { throw CapabilityError.inputBusy }
        guard !next.keyword || keywordSpotting != nil, !next.spectrum || microphoneSpectrum != nil,
            next.voiceActivity || !next.keyword
        else { throw ActionExecutionError.invalidInvocation }
        if next.enhancement != enhancementActive {
            try await pipeline.configure(enabled: next.enhancement)
            try checkDetection(id)
            enhancementActive = next.enhancement
        }
        if !next.keyword { resetKeywordProbe() }
        keywordDetectionEnabled = next.keyword
        features = next
        nodes.detection.configured(next)
        if !next.voiceActivity {
            recognitionEnabled = false
            await endVADCapture()
        }
    }

    func stopDetection(_ id: String) async throws {
        try checkDetection(id)
        await stopInput()
    }

    func startRecognition(_ id: String, locale selected: String?) async throws -> String {
        try checkDetection(id)
        try beginChange()
        defer { endChange() }
        guard features.voiceActivity, !recognitionSuspended else { throw CapabilityError.inputBusy }
        let requested = selected ?? "auto"
        guard !requested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, requested.utf8.count <= 64 else {
            throw SpeechValidationError.invalidRequest
        }
        if recognitionEnabled, let vadGeneration, requested == locale { return vadGeneration }
        guard !nativeProcessing, currentTurn == nil else { throw CapabilityError.inputBusy }
        await endVADCapture()
        try checkDetection(id)
        locale = requested
        recognitionEnabled = true
        prepareRecognitionTurn()
        await beginVADCapture()
        guard let vadGeneration else { throw ActionHostError.scopeClosed }
        return vadGeneration
    }

    func stopRecognition(_ id: String, mode: String) async throws {
        guard recognitionEnabled, vadGeneration == id else { throw ActionHostError.scopeClosed }
        guard mode == "finish" || mode == "cancel" else { throw SpeechValidationError.invalidRequest }
        try beginChange()
        defer { endChange() }
        if mode == "cancel" {
            revokedRecognitionGeneration = id
            await pipeline.cancelTurn()
        }
        try await joinNativePacket()
        guard vadGeneration == id else { throw ActionHostError.scopeClosed }
        recognitionEnabled = false
        var failure: (any Error)?
        if mode == "finish", let activeInput, currentTurn != nil {
            do {
                let text = try await pipeline.finishTurn()
                guard acceptsRecognition(id) else { throw CancellationError() }
                recognitionTurn?.publish(text, final: true)
                try await input.emit(
                    .result(
                        .init(
                            generation: id, precedingWindow: oldestWindowBeforeOnset, name: wakeHit,
                            nameOnly: nil, interruption: interruptionHit, text: text, error: nil), activeInput))
            } catch {
                recognitionTurn?.fail(String(String(describing: error).prefix(512)))
                failure = error
            }
        }
        guard vadGeneration == id else { throw CancellationError() }
        await pipeline.cancelTurn()
        guard vadGeneration == id else { throw CancellationError() }
        let capture = nativeCaptureGeneration
        await endVADCapture()
        guard lifecycle == .running, captureOpen, nativeCaptureGeneration == capture else { throw CancellationError() }
        prepareRecognitionTurn()
        phase = .listening
        try await pipeline.reset(requireFreshOnset: true, acceptedTranscript: false)
        if let activeInput { try await transition(to: .listening, input: activeInput) }
        if let failure { throw failure }
    }

    func recognitionStatus() async -> RecognitionStatus {
        let (ready, buffered) = await pipeline.readiness()
        let active = recognitionEnabled && vadGeneration != nil
        return RecognitionStatus(
            phase: !active
                ? "idle"
                : phase == .processing
                    ? "finalizing" : currentTurn == nil ? "listening" : ready ? "recognizing" : "preparing",
            bufferedDuration: buffered, modelReady: ready, active: active)
    }

    func transcribe(_ id: UUID, files: any FileStore, locale: String?) async throws -> String {
        guard lifecycle == .running else { throw ActionHostError.scopeClosed }
        let language = locale ?? "auto"
        guard !language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, language.utf8.count <= 64 else {
            throw SpeechValidationError.invalidRequest
        }
        let file = try await PersistentAudioFile.read(id, from: files)
        let converter = try StreamingMonoPCMResampler(outputSampleRate: 16000)
        var pcm: [Float] = []
        for offset in stride(from: 0, to: file.samples.count, by: 32768) {
            try Task.checkCancellation()
            let chunk = file.samples[offset..<min(offset + 32768, file.samples.count)]
            let values = chunk.withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: 4).map { bytes.loadUnaligned(fromByteOffset: $0, as: Float.self) }
            }
            guard values.allSatisfy(\.isFinite) else { throw SpeechValidationError.invalidRequest }
            let packets = try await converter.process(
                .init(samples: values, sampleRate: file.sampleRate, sequence: UInt64(offset / 32768)))
            for packet in packets {
                guard pcm.count + packet.samples.count <= 480000 else { throw CapabilityError.bufferOverflow }
                pcm += packet.samples
            }
        }
        return try await SpeechRecognitionPipeline.transcribeRecording(pcm, using: recognizer, locale: language)
    }
}
