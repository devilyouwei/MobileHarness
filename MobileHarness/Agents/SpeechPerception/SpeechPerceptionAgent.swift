import Actions
import AgentCore
import Foundation
import FunctionContracts
import OSLog
import UI

/// Owns listening consent, semantic input decisions, presentation and peer publication.
public actor SpeechPerceptionAgent: Agent, VoicePerceptionHandling {

    // MARK: - Interface

    public nonisolated let descriptor: AgentDescriptor
    public nonisolated let outputs: AsyncStream<OutputEnvelope>

    // MARK: - State and dependencies

    let actions: SpeechInputSession
    public var suppressedMicrophonePackets: Int { get async { await actions.suppressedMicrophonePackets } }
    let uiHome: UIHomeContainer?
    var uiInputs = AgentUIInputs()
    let contextRepository: AgentContextRepository<SpeechPerceptionContextState>
    let preprocessor = SpeechPerceptionSignalPreprocessor()

    typealias Mode = SpeechInputSession.Mode
    let mode: Mode
    static let transcript = InternalTool(path: "Avatar.setTranscript", required: ["text"])
    static let voiceState = InternalTool(path: "Avatar.setVoiceState", required: ["state"])
    static let finishTranscript = InternalTool(path: "Avatar.finishTranscript")
    static let toast = InternalTool(path: "UI.Toast.show", required: ["text"])
    static let expression = InternalTool(path: "Expression.express", required: ["emotion"])
    private let island = AgentIslandPublication()
    private var islandListeningStart: Date?
    public var presentationFailure: String? { get async { await island.lastFailure } }
    public func bindPresentation(_ consumer: AgentExecutionPort) async {
        await island.bind(consumer: consumer, source: descriptor.id)
        await island.start()
        await refreshIsland()
    }
    func refreshIsland() async {
        let visible =
            lifecycle == .running && mode == .speechAndSoundSource && captureOpen
            && (!residentListening || listeningPolicy.enabled) && (!recognitionSuspended || phase == .processing)
        let content: IslandContent?
        if !visible {
            islandListeningStart = nil
            content = nil
        } else if phase == .processing {
            islandListeningStart = nil
            content = .init(
                title: "Recognizing speech", primary: .symbol(name: "waveform"), priority: .low,
                secondary: .loading, localizedLabels: true)
        } else {
            if islandListeningStart == nil { islandListeningStart = Date() }
            content = .init(
                title: phase == .speaking ? "Listening to you" : "Listening",
                primary: .symbol(name: "mic.fill", effect: .pulse), tone: .blue, priority: .normal,
                secondary: .elapsed(startedAt: islandListeningStart ?? Date()), localizedLabels: true)
        }
        await island.submit(content)
    }
    let continuation: AsyncStream<OutputEnvelope>.Continuation
    func bindKeywordSettings(_ settings: InterruptionKeywordSettings) async {
        await actions.bindVocabulary { try await settings.lexicon().vocabulary }
    }
    func bindWakeProfile(_ read: @escaping @Sendable () async throws -> WakeNameProfile?) async {
        await actions.bindWakeProfile(read)
    }
    var sessionID: String
    let interactionSessionID: String?
    let residentListening: Bool
    var captureOpen: Bool
    var listeningPolicy = SpeechListeningPolicy()
    private var listeningAdmissionEpoch = UUID()
    private let policyPublicationFailure: @Sendable (any Error) -> Void
    private var peerMessaging: AgentMessaging?
    public func bindMessaging(_ messaging: AgentMessaging) async { peerMessaging = messaging }
    private func publishListeningPolicy(enabled: Bool, cancelsReply: Bool, parent: AgentInput) async {
        let change = ListeningPolicyChange(
            enabled: enabled, cancelsReply: cancelsReply,
            elapsed: ListeningPolicyChange.clockOrigin.duration(to: .now))
        do {
            guard let peerMessaging else { throw CommunicationError.unavailableTarget }
            try await peerMessaging.publish(change.message(), parent: parent)
        } catch {
            policyPublicationFailure(error)
        }
    }
    private static let listeningUpdate = InternalTool(
        path: "Speech.update", required: ["enabled", "paused", "revision"])
    var lifecycle: AgentLifecycle = .registered
    var recognitionSuspended = false
    var outputSequence: UInt64 = 0
    var phase: SpeechPhase = .listening
    var pendingSound: (value: SoundSourceObservation, parent: AgentInput, capturedAt: ContinuousClock.Instant)?
    var soundPublisher: Task<Void, Never>?
    public internal(set) var soundPublicationRejections = 0
    public internal(set) var soundPublicationReplacements = 0

    // MARK: - Registration

    init(
        actions: SpeechInputSession,
        sessionID: String, interactionSessionID: String? = nil, configuration: AgentConfiguration? = nil,
        mode: Mode = .speechAndSoundSource, residentListening: Bool = false, uiHome: UIHomeContainer? = nil,
        policyPublicationFailure: @escaping @Sendable (any Error) -> Void = { error in
            Logger(subsystem: "dev.mobileharness", category: "SpeechListening").error(
                "Listening policy publication failed: \(String(describing: error), privacy: .public)")
        },
        context: AgentContextRepository<SpeechPerceptionContextState>
    ) throws {
        if residentListening {
            guard interactionSessionID != nil else { throw CommunicationError.scopeClosed }
            guard mode == .speechAndSoundSource else { throw CommunicationError.invalidPayload }
        }
        self.policyPublicationFailure = policyPublicationFailure
        self.actions = actions
        self.uiHome = uiHome
        self.contextRepository = context
        guard contextRepository.agentID == .speechPerception else { throw AgentConfigurationError.identityMismatch }
        let configuration = try configuration ?? AgentConfigurations.load(named: "SpeechPerception")
        guard configuration.agentID == .speechPerception else { throw AgentConfigurationError.identityMismatch }
        self.sessionID = sessionID
        self.interactionSessionID = interactionSessionID
        self.mode = mode
        self.residentListening = residentListening
        self.captureOpen = !residentListening
        descriptor = AgentDescriptor(
            category: configuration.category, publicationChannels: configuration.communication.publicationChannels,
            id: configuration.agentID, name: "Speech Perception",
            inputs: configuration.inputKinds, executionContracts: configuration.executionFeedback,
            outputs: mode == .speechAndSoundSource
                ? [.communication, .toolCall, .control] : [.communication, .control],
            capabilities: try mode == .speechAndSoundSource
                ? Self.runtimeCapabilities() : CapabilityRegistry())
        let stream = AsyncStream<OutputEnvelope>.makeStream(
            bufferingPolicy: .bufferingOldest(SpeechPerceptionSignalPreprocessor.outputCapacity))
        outputs = stream.stream
        continuation = stream.continuation
    }
    public nonisolated static func runtimeCapabilities() throws -> CapabilityRegistry {
        try CapabilityRegistry(
            internalTools: [
                transcript, voiceState, finishTranscript, listeningUpdate, toast, expression,
                InternalTool(path: "Speech.prepare", required: ["pressed"]),
            ] + AgentIslandPublication.permissions)
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard lifecycle == .registered else { throw HarnessError.invalidTransition }
        _ = try await contextRepository.snapshot()
        try await actions.listen { [weak self] event in
            guard let self else { throw CancellationError() }
            try await self.receiveSpeech(event)
        }
        try await actions.start(source: descriptor.id.rawValue)
        lifecycle = .running
        try await startUIInputs()
        await refreshIsland()
    }
    public func pause() async throws {
        listeningAdmissionEpoch = UUID()
        await stopUIInputs()
        guard lifecycle == .running else { throw HarnessError.invalidTransition }
        lifecycle = .paused
        captureOpen = await actions.pause()
        await retireMicrophonePublications()
        await refreshIsland()
    }
    public func resume() async throws {
        guard lifecycle == .paused else { throw HarnessError.invalidTransition }
        try await actions.resume()
        lifecycle = .running
        try await startUIInputs()
        await refreshIsland()
    }

    public func isUtteranceActive() async -> Bool { await actions.isUtteranceActive() }
    public func acquirePlaybackAdmission() async -> Bool {
        guard lifecycle == .running, await actions.acquirePlaybackAdmission() else { return false }
        recognitionSuspended = await actions.suspended
        await refreshIsland()
        return true
    }
    public func pauseAudioAdmission() async throws {
        try await actions.pauseAudioAdmission()
        recognitionSuspended = await actions.suspended
        await refreshIsland()
    }
    public func resumeListening() async throws {
        guard lifecycle == .running else { throw HarnessError.notRunning }
        try await actions.resumeListening()
        recognitionSuspended = await actions.suspended
        await refreshIsland()
    }
    public func stop() async {
        listeningAdmissionEpoch = UUID()
        await stopUIInputs()
        lifecycle = .stopped
        await actions.stop()
        await retireMicrophonePublications()
        await island.stop()
        continuation.finish()
    }
    public func openCapture(sessionID: String) async throws {
        guard residentListening, lifecycle == .running, listeningPolicy.enabled else { throw HarnessError.notRunning }
        try await actions.openCapture(sessionID: sessionID)
        self.sessionID = sessionID
        captureOpen = true
        recognitionSuspended = false
        phase = .listening
        await refreshIsland()
    }
    public func closeCapture() async {
        captureOpen = false
        await actions.closeCapture()
        await retireMicrophonePublications()
        await refreshIsland()
    }

    func receiveListening(_ input: AgentInput, message: AgentMessage) async throws {
        guard residentListening, input.sessionID == interactionSessionID else { throw CommunicationError.scopeClosed }
        if message.contract == ListeningIntent.contract {
            guard input.metadata.origin == .local, input.metadata.source == "user",
                let intent = message.content(as: ListeningIntent.self)
            else { throw CommunicationError.unauthorized }
            let epoch = listeningAdmissionEpoch
            try await prepareSignal(input)
            let generation = await uiHome?.listeningRequests.generation.uuidString
            guard epoch == listeningAdmissionEpoch,
                lifecycle == .running || (lifecycle == .paused && intent.enabled == false),
                generation == nil || generation == input.metadata.generation
            else { throw CommunicationError.scopeClosed }
            listeningPolicy.enabled = intent.enabled ?? !listeningPolicy.enabled
        } else if message.contract == SpeechCaptureEnded.contract {
            guard input.metadata.origin == .local, input.metadata.source == "phone.microphone",
                let ended = message.content(as: SpeechCaptureEnded.self)
            else { throw CommunicationError.unauthorized }
            try await prepareSignal(input)
            guard ended.revision == listeningPolicy.revision, listeningPolicy.enabled else { return }
            listeningPolicy.enabled = false
        } else {
            throw CommunicationError.unsupportedContract
        }
        try await applyListeningPolicy(parent: input)
    }
    private func applyListeningPolicy(parent: AgentInput) async throws {
        guard let interactionSessionID else { throw CommunicationError.scopeClosed }
        listeningPolicy.revision += 1
        let revision = listeningPolicy.revision
        let enabled = listeningPolicy.enabled
        if !enabled {
            recognitionSuspended = true
        }
        await actions.authorize(enabled)
        guard listeningPolicy.revision == revision else { return }
        await publishListeningPolicy(enabled: enabled, cancelsReply: !enabled, parent: parent)
        guard listeningPolicy.revision == revision, lifecycle != .stopped else { return }
        let context = ProcessingContext(
            sessionID: interactionSessionID, generation: parent.context.generation, source: descriptor.id.rawValue,
            rootID: parent.metadata.rootID, parentID: parent.id)
        try emit(
            .toolCall(
                Self.listeningUpdate.call([
                    "enabled": String(enabled), "paused": "false", "revision": String(revision),
                ])), context: context)
        await refreshIsland()
    }

    /// Action execution applies the returned revision directly; it must not enqueue a second Action.
    public func setListening(enabled: Bool, sessionID: String) async throws -> SpeechActions.ListeningPolicy {
        try Task.checkCancellation()
        guard residentListening, sessionID == interactionSessionID,
            lifecycle == .running || (lifecycle == .paused && !enabled)
        else { throw HarnessError.notRunning }
        listeningAdmissionEpoch = UUID()
        listeningPolicy.enabled = enabled
        if !enabled {
            recognitionSuspended = true
        }
        listeningPolicy.revision += 1
        let policy = SpeechActions.ListeningPolicy(
            enabled: listeningPolicy.enabled, paused: false, revision: listeningPolicy.revision)
        await actions.authorize(enabled)
        guard listeningPolicy.revision == policy.revision else { throw CancellationError() }
        await publishListeningPolicy(
            enabled: enabled, cancelsReply: false,
            parent: ProcessingContext(sessionID: sessionID).input(.event("listening.policy")))
        await refreshIsland()
        guard listeningPolicy.revision == policy.revision, lifecycle != .stopped else { throw CancellationError() }
        return policy
    }

    /// Lifecycle revocation is independent of UI availability and cannot grant renewed consent.
    public func stopListening(sessionID: String) async throws {
        guard residentListening, sessionID == interactionSessionID,
            lifecycle == .running || lifecycle == .paused
        else { throw HarnessError.notRunning }
        listeningAdmissionEpoch = UUID()
        let wasEnabled = listeningPolicy.enabled
        listeningPolicy.enabled = false
        guard wasEnabled else { return }
        let context = ProcessingContext(sessionID: sessionID, source: "runtime")
        try await applyListeningPolicy(parent: context.input(.event("listening.revoked")))
    }
    // MARK: - Input processing

    public func receive(_ input: AgentInput) async throws {

        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        if case .observation(let message) = input.payload,
            [ListeningIntent.contract, SpeechCaptureEnded.contract].contains(message.contract)
        {
            guard !input.metadata.expired else { throw CommunicationError.expired }
            try await receiveListening(input, message: message)
            return
        }
        guard input.sessionID == sessionID || (residentListening && input.sessionID == interactionSessionID) else {
            throw CommunicationError.scopeClosed
        }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        throw HarnessError.unsupportedInput
    }
    func retireMicrophonePublications() async {
        pendingSound = nil
        let publisher = soundPublisher
        publisher?.cancel()
        await publisher?.value
        soundPublisher = nil
    }
    // MARK: - Observability

    public func status() async -> AgentStatus {
        AgentStatus(lifecycle: lifecycle, queuedInputs: 0, processedInputs: await actions.processed)
    }

    public func isRunning() -> Bool { lifecycle == .running }
    public func captureEnded(revision: UInt64, sessionID: String) async throws {
        try await receive(SpeechCaptureEnded(revision: revision).input(sessionID: sessionID))
    }
    public func contextSnapshot() async throws -> AgentContext<SpeechPerceptionContextState> {
        try await contextRepository.snapshot()
    }
}
