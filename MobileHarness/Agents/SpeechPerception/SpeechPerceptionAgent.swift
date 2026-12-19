import Actions
import AgentCore
import Foundation
import FunctionContracts
import OSLog
import UI

/// Forwards listening intent and owns semantic input decisions, presentation and peer publication.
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
    static let transcript = InternalTool(Avatar.Members.setTranscript)
    static let voiceState = InternalTool(Avatar.Members.setVoiceState)
    static let finishTranscript = InternalTool(Avatar.Members.finishTranscript)
    static let toast = InternalTool(System.UI.Toast.Members.show)
    static let expression = InternalTool(System.Expression.Members.express)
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
            && (!residentListening || actions.listeningEnabled) && (!recognitionSuspended || phase == .processing)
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
    func bindWakeNames(_ names: SpeechWakeNameNode) async {
        await actions.bindWakeNames(names)
    }
    var sessionID: String
    let interactionSessionID: String?
    let residentListening: Bool
    var captureOpen: Bool
    private var listeningAdmissionEpoch = UUID()
    private let policyPublicationFailure: @Sendable (any Error) -> Void
    private var peerMessaging: AgentMessaging?
    public func bindMessaging(_ messaging: AgentMessaging) async { peerMessaging = messaging }
    private func publishListeningPolicy(
        enabled: Bool, cancelsReply: Bool, resumeSpeaking: Bool, changedAt: ContinuousClock.Instant, parent: AgentInput
    ) async {
        let change = ListeningPolicyChange(
            enabled: enabled, cancelsReply: cancelsReply, resumeSpeaking: resumeSpeaking,
            elapsed: ListeningPolicyChange.clockOrigin.duration(to: changedAt))
        do {
            guard let peerMessaging else { throw CommunicationError.unavailableTarget }
            try await peerMessaging.publish(change.message(), parent: parent)
        } catch {
            policyPublicationFailure(error)
        }
    }
    private static let listeningUpdate = InternalTool(Speech.Members.update, optional: [])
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
                ? [.communication, .nodeRequest, .control] : [.communication, .control],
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
                InternalTool(Speech.Members.prepare),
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
        guard residentListening, lifecycle == .running, actions.listeningEnabled else { throw HarnessError.notRunning }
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
        guard message.contract == ListeningIntent.contract,
            input.metadata.origin == .local, input.metadata.source == "user",
            let intent = message.content(as: ListeningIntent.self)
        else { throw CommunicationError.unauthorized }
        let epoch = listeningAdmissionEpoch
        guard let ticket = actions.listeningTicket else { throw CommunicationError.scopeClosed }
        try await prepareSignal(input)
        let generation = await uiHome?.listeningRequests.generation.uuidString
        guard epoch == listeningAdmissionEpoch, ticket == actions.listeningTicket,
            lifecycle == .running || (lifecycle == .paused && intent.enabled == false),
            generation == nil || generation == input.metadata.generation
        else { throw CommunicationError.scopeClosed }
        let context = ProcessingContext(
            sessionID: input.sessionID, generation: input.context.generation, source: descriptor.id.rawValue,
            rootID: input.metadata.rootID, parentID: input.id)
        let request = Speech.update(intent: intent.enabled.map(String.init) ?? "toggle", ticket: ticket.uuidString)
        try emit(.nodeRequest(request.identified()), context: context)
    }

    func forwardListening(_ policy: SpeechActions.ListeningPolicy, userInitiated: Bool) async {
        guard let interactionSessionID, lifecycle != .stopped else { return }
        if !policy.enabled { recognitionSuspended = true }
        await publishListeningPolicy(
            enabled: policy.enabled, cancelsReply: !policy.enabled && userInitiated,
            resumeSpeaking: policy.enabled && userInitiated, changedAt: policy.committedAt,
            parent: ProcessingContext(sessionID: interactionSessionID).input(.event("listening.policy")))
        await refreshIsland()
    }

    // MARK: - Input processing

    public func receive(_ input: AgentInput) async throws {

        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        if case .observation(let message) = input.payload,
            message.contract == ListeningIntent.contract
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
    public func contextSnapshot() async throws -> AgentContext<SpeechPerceptionContextState> {
        try await contextRepository.snapshot()
    }
}
