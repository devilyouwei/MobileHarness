import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

import struct Actions.ForegroundTaskJournal

struct AssistantChatRoundFailure: Error, CustomStringConvertible {
    let cause: any Error
    let cleanup: String
    var description: String {
        let detail = (cause as? any ChatFailureProviding)?.chatFailure.description ?? String(describing: cause)
        return "\(detail); round closure: \(cleanup)"
    }
}

/// Model-backed assistant; concrete model selection belongs exclusively to the composition root.
public actor AssistantChatWorker<State: AssistantChatState>: Agent {

    public nonisolated let descriptor: AgentDescriptor
    public nonisolated let outputs: AsyncStream<OutputEnvelope>
    public nonisolated let taskUpdates: AsyncStream<ForegroundTaskJournal>
    let taskContinuation: AsyncStream<ForegroundTaskJournal>.Continuation

    private(set) var speechOutput: (any AssistantSpeechProducing)?
    public func bindSpeechOutput(_ value: any AssistantSpeechProducing) throws {
        guard speechOutput == nil, worker == nil, lifecycle != .stopped else { throw HarnessError.invalidTransition }
        speechOutput = value
    }

    let taskRecords: (any AssistantTaskRepository)?
    let communications: (any AgentMessageRepository)?
    func requireCommunications() throws -> any AgentMessageRepository {
        guard let communications else { throw RecordStorageError.notReady }
        return communications
    }
    var taskControlInProgress = false
    var triggerWorkActive = false
    let speakingPolicyChanges: ActionStateChanges?
    let foregroundTaskChanges: ActionStateChanges?
    let inputAdmission = AgentAdmissionGate(capacity: 32)
    let contextRepository: AgentContextRepository<State>
    let contextBuilder = AssistantChatRequestBuilder<State>()

    let continuation: AsyncStream<OutputEnvelope>.Continuation
    var messaging: AgentMessaging?
    struct TrackedTask {
        let token: UUID
        let producer: AgentID
        let sessionID: String
        var originDialog: String?
        var dynamicSubscription: AgentEventSubscription?
    }
    /// In-memory only: reports that arrive while untracked, including after a restart, are missed.
    var trackedTasks: [String: TrackedTask] = [:]
    public private(set) var messageRecordFailure: String?
    public var trackedTaskCount: Int { trackedTasks.count }
    public func bindMessaging(_ messaging: AgentMessaging) async throws {
        self.messaging = messaging
    }
    @discardableResult func trackTask(reference: String, producer: AgentID, sessionID: String) async throws
        -> Bool
    {
        if let existing = trackedTasks[reference] {
            guard existing.producer == producer, existing.sessionID == sessionID else {
                throw CommunicationError.unauthorized
            }
            return false
        }
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        guard let messaging, trackedTasks.count < 256 else { throw CommunicationError.capacityExceeded }
        let token = UUID()
        trackedTasks[reference] = .init(token: token, producer: producer, sessionID: sessionID)
        do {
            if !hasStaticTaskSubscription(from: producer) {
                guard let channel = communicationPolicy.eventChannels[AgentTaskResponse.contract] else {
                    throw CommunicationError.unsupportedContract
                }
                let subscription = try await messaging.subscribe(
                    .init(
                        channel: channel, protocolID: AgentTaskResponse.contract, sources: [producer],
                        scope: reference,
                        sessionID: sessionID))
                guard trackedTasks[reference]?.token == token else {
                    await subscription.cancel()
                    throw CancellationError()
                }
                trackedTasks[reference]?.dynamicSubscription = subscription
            }
            try Task.checkCancellation()
            return true
        } catch {
            if trackedTasks[reference]?.token == token { await stopTrackingTask(reference) }
            throw error
        }
    }
    func hasStaticTaskSubscription(from producer: AgentID) -> Bool {
        communicationPolicy.subscriptions.contains {
            $0.protocol == AgentTaskResponse.contract
                && $0.sources.contains(producer.rawValue)
        }
    }
    func stopTrackingTask(_ reference: String) async {
        if let owned = trackedTasks.removeValue(forKey: reference) { await owned.dynamicSubscription?.cancel() }
    }
    /// The receiver records each received peer message for tracing; the record never drives processing.
    func recordReceived(_ report: AgentTaskResponse, reference: String, input: AgentInput) async {
        do {
            let id = (try? AgentTaskContent.decode(report.signal).event?.eventID) ?? input.id
            let records = try requireCommunications()
            try await records.enqueueAgentMessage(
                .init(
                    id: id, sender: input.metadata.source, receiver: descriptor.id.rawValue,
                    contract: AgentTaskResponse.contract, payload: try JSONEncoder().encode(report),
                    correlationID: reference, replyTo: reference,
                    sourceSessionID: input.sessionID, dedupeKey: id))
            try await records.receiveAgentMessage(id, receiver: descriptor.id.rawValue, consumed: true)
            messageRecordFailure = nil
        } catch {
            messageRecordFailure = String(String(describing: error).prefix(1024))
        }
    }
    var containerFailures: [ContainerFailureEvent] = []
    public private(set) var containerFailureEvictions: UInt64 = 0
    public func receivedContainerFailures() -> [ContainerFailureEvent] { containerFailures }
    public func observeFailure(_ event: ContainerFailureEvent) throws {
        try event.validate()
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        if let index = containerFailures.firstIndex(where: { $0.id == event.id && $0.scopeID == event.scopeID }) {
            if event.occurrences >= containerFailures[index].occurrences { containerFailures[index] = event }
        } else {
            if containerFailures.count == 128 {
                containerFailures.removeFirst()
                containerFailureEvictions += 1
            }
            containerFailures.append(event)
        }
    }
    var executionCancellationBarrier = false
    /// Fills unadmitted call slots only once the execution owner has closed the round.
    func settleCancelledCalls(_ parked: inout PendingRound, roundID: String) async throws {
        for index in parked.calls.indices where parked.calls[index].result == nil {
            let result = ToolResult(
                callID: parked.calls[index].id,
                value: try AgentPrompts.text("Assistant/ExecutionFeedback", "interrupted"),
                isError: true, failureCode: "cancelled", completion: .completed, roundID: roundID)
            if parked.calls[index].tool {
                try await conversations.recordToolOutcome(
                    result.callID, for: parked.input.id, state: .cancelled,
                    output: result.value, error: result.failureCode)
            }
            parked.calls[index].result = result
        }
    }

    struct ActiveInterruption {
        let id: String
        let sessionID: String
        let replyInputID: String
        let cause: AssistantReplyTruncation.Cause?
        let keywordUtterance: SpeechUtteranceIdentity?
        var replyActions: ReplyActions?
        var generationJoined = false
        var cleanupConfirmed = false
        var settling = false
    }
    var activeInterruption: ActiveInterruption?
    var executionRoundSources: [String: ProcessingContext] = [:]
    var executionStartedCalls: [String: Set<String>] = [:]
    private var closedExecutionRounds: [String] = []
    func retireExecutionFeedback(_ id: String) {
        executionRoundSources[id] = nil
        executionStartedCalls[id] = nil
        closedExecutionRounds.append(id)
        if closedExecutionRounds.count > 128 { closedExecutionRounds.removeFirst() }
    }
    func hasClosedExecutionRound(_ id: String) -> Bool { closedExecutionRounds.contains(id) }
    var coordination: [String: AssistantInputCoordination] = [:]
    /// Replies cut off by an interrupt decision while still generating; consumed when their generation settles.
    var interruptedInputs: Set<String> = []
    var semanticMessages: [String: AssistantInputMessage] = [:]
    var semanticSequence: UInt64 = 0
    let clockDate = Date()
    let clockUptime = ProcessInfo.processInfo.systemUptime
    var blockedSessions: Set<String> = []
    var interruptionFeedback: (@Sendable (String) async -> Void)?
    func bindInterruptionFeedback(_ callback: @escaping @Sendable (String) async -> Void) {
        interruptionFeedback = callback
    }
    let inputQueueStatus: @Sendable (Int, Int) async -> Void
    func publishInputQueue() async { await inputQueueStatus(queue.count, await decisionQueue.count) }
    let fullDuplex: Bool
    let inputDecision: AssistantInputDecision?
    let decisionLog: (@MainActor @Sendable (InputDecisionSnapshot, InputDecisionOutcome, Duration) -> Void)?
    let keywordLog: (@MainActor @Sendable (DecisionLogItem) -> Void)?
    let controlLog: (any RuntimeLogWriting)?
    struct DecisionTurn {
        let id: UUID
        let inputID: String
        let sessionID: String
        let includesSpeechFinal: Bool
        let startedAt = SpeechSignalClock.offset(at: .now)
        var assistant: String = ""
        var replyActions: ReplyActions?
    }
    struct ReplyActions {
        struct Token {
            let actionCount: Int
            let paired: Bool
            var callIDs: [String] = []
            var closingSource: Range<Int>?
        }

        let requestID: String
        private var tokens: [Range<Int>: Token] = [:]
        private var openTokens: [Range<Int>] = []
        private var actionPaths: [String: ActionPath] = [:]
        private var completed: Set<String> = []

        init(requestID: String) { self.requestID = requestID }

        mutating func expect(_ source: Range<Int>, actionCount: Int, paired: Bool) {
            guard tokens[source] == nil else { return }
            tokens[source] = .init(actionCount: actionCount, paired: paired)
        }

        mutating func append(id: String, path: ActionPath, source: Range<Int>, opensScope: Bool) {
            actionPaths[id] = path
            tokens[source]?.callIDs.append(id)
            if opensScope { openTokens.append(source) }
        }

        mutating func close(_ source: Range<Int>) {
            guard let opening = openTokens.popLast() else { return }
            tokens[opening]?.closingSource = source
        }

        mutating func confirm(_ result: ActionResult) {
            guard result.roundID == requestID, result.status == .succeeded, result.effect == .contractCompleted,
                let id = result.callID, actionPaths[id] == result.path
            else { return }
            completed.insert(id)
        }

        var completedTokens: (callIDs: [String], fragments: [Range<Int>]) {
            let retained = tokens.sorted { $0.key.lowerBound < $1.key.lowerBound }.filter { _, token in
                token.actionCount > 0 && token.callIDs.count == token.actionCount
                    && token.callIDs.allSatisfy(completed.contains)
                    && (!token.paired || token.closingSource != nil)
            }
            return (
                retained.flatMap { $0.value.callIDs },
                retained.flatMap { source, token in
                    [source] + (token.closingSource.map { [$0] } ?? [])
                }.sorted { $0.lowerBound < $1.lowerBound }
            )
        }
    }
    var decisionTurn: DecisionTurn?
    let decisionQueue = AssistantDecisionQueue()
    var interruptReceipts: [String] = []
    struct SpeechUtteranceIdentity: Equatable {
        let generation: String
        let utterance: String
    }
    let allowsInterruptionKeyword: @Sendable (String, String) async throws -> Bool
    var speechTerminals: [String] = []
    var keywordCleanup: (id: String, task: Task<Void, Never>)?
    let speechSessionID: String?
    var interruptionState: SpeechInterruptionState
    var closeScheduledSession: (@Sendable (String) async throws -> Void)?
    func bindScheduledSessionClose(_ close: @escaping @Sendable (String) async throws -> Void) {
        closeScheduledSession = close
    }
    var inputInterruption: (@Sendable (String, String) async throws -> Void)?
    var speechUtterances: Set<String> = []
    // Retained through the first speech batch dispatch to separate later finals from that batch.
    var interruptionBatchStartedAt: Duration?
    var activePlaybackExecutionID: String?
    var playbackStateVersion: UInt64 = 0

    public func currentReplyID(sessionID: String) async -> UUID? {
        guard let turn = decisionTurn, turn.sessionID == sessionID else { return nil }
        let active = await hasActiveReply(sessionID: sessionID)
        return active && decisionTurn?.id == turn.id ? turn.id : nil
    }

    func completeInputDecision(
        _ snapshot: InputDecisionSnapshot, outcome result: InputDecisionOutcome, duration: Duration
    ) async {
        guard !Task.isCancelled, lifecycle != .stopped else { return }
        let input = snapshot.input
        if result.interruptStatus == "interrupt_failed" {
            emit(.control("decision.error: \(result.reason ?? "Interruption failed")"), for: input)
        }
        if var evidence = coordination[input.id], evidence.route != DecisionLogItem.Route.keyword.rawValue {
            evidence.interrupt = result.modelResult.map { _ in result.interruptStatus == "interrupted" }
            evidence.route = result.route.rawValue
            coordination[input.id] = evidence
            do { try await conversations.recordCoordination(evidence, for: input.id) } catch {
                emit(.control("agent.historyError: \(error)"), for: input)
            }
        }
        await decisionLog?(snapshot, result, duration)
    }

    var lifecycle: AgentLifecycle = .registered
    var queue: SignalInbox
    var admitting = 0
    var admittingInputs: [String: String] = [:]
    var admittingSpeechFinals: Set<String> = []
    var cancelledAdmissions: Set<String> = []
    struct ContinuationRound: Sendable {
        let request: ChatRequest
        let ordinal: Int
        let budget: AgentTaskBudget
        let protectedSuffixCount: Int
        let readyAt: Date
        let capability: any ChatCapability
        let requestTaskID: String?
        let nativeResults: [ChatMessage]
        let actionObservations: String?
        let language: String
    }
    var continuationRounds: [String: ContinuationRound] = [:]
    var currentOrdinal = 0
    var roundCoordinator: AgentRoundCoordinator?

    var processed = 0
    let capacity: Int
    let chatProvider: @Sendable () async throws -> any ChatCapability
    let communicationPolicy: CommunicationDeclaration
    var modelCapabilities: CapabilityRegistry
    let usesActionTree: Bool
    var requestCatalog: CapabilityRegistry?
    /// The current request's Actions publication and the manifest of declarations it presented.
    var requestActionContext: (publication: AgentActionSessions.Publication, manifest: ActionCallManifest)?
    let language: @Sendable () -> String
    let prompt: @Sendable (CapabilityRegistry) throws -> String
    var hostCancellationInProgress = false
    var hostCancellationSession: String?
    var reportHostCancellationFailure = false
    var hostCancelledInput: (id: String, round: String?)?
    var worker: Task<Void, Never>?
    var activeInput: AgentInput?
    var begunInputID: String?
    var begunSession: String?
    var begunTurn: AgentTurn?
    var begunRoundID: String?
    var outputSequence: UInt64 = 0
    let conversations: AssistantHistoryStore
    let observations:
        @Sendable ([AssistantChatObservation], AgentInput, any ChatCapability) async throws -> [ChatMessage]
    let modelName: @Sendable () async throws -> String
    var generationFinishReason: String?
    struct RoundCall {
        let id: String
        let path: String
        let tool: Bool
        let native: ChatToolCall?
        var result: ToolResult?
        var actionResult: ActionResult?
        var rejection: CallRejection?
        var modelGenerated = true
    }
    struct RoundSuspended: Error {}
    struct PendingRound {
        let input: AgentInput
        let initial: ChatRequest
        let text: String
        let userIntent: String
        let chat: any ChatCapability
        let generationError: (any Error)?
        let ordinal: Int
        let budget: AgentTaskBudget?
        let requestTaskID: String?
        let catalog: CapabilityRegistry?
        let capabilities: CapabilityRegistry
        var coordinator: AgentRoundCoordinator?
        var calls: [RoundCall]
        var receipt: ExecutionEnd?
        var resultBytes: Int
        let finishReason: String?
        let imageIDs: Set<String>
        let language: String
        var cancelled = false
        var settling = false
    }
    var pendingRounds: [String: PendingRound] = [:]
    var readyRoundSettlements: [String] = []
    var settlementAdmissions: Set<String> = []
    var batchMembers: [String: [AgentInput]] = [:]
    var batchTexts: [String: String] = [:]
    var roundID: String?
    var roundCalls: [RoundCall] = []
    var roundReceipt: ExecutionEnd?
    var generationCalls = 0
    var roundSuffixCount = 1
    var budget: AgentTaskBudget?
    var resultBytes = 0
    var feedbackFailure: String?

    var pendingInteractions: [String] = []
    var foregroundInteraction: String?
    let presentsReply: Bool
    var replyInputs: Set<String> = []
    var inputInteractions: [String: [AgentTaskView]] = [:]
    var immediateInputs: Set<String> = []
    var routingWorkers: [String: Task<Void, Never>] = [:]
    var routingSessions: [String: String] = [:]
    struct PeerTaskNotice {
        let input: AgentInput
        let scopeID: String
        let originDialog: String
        let kind: AgentTaskEvent.Kind?
        let interactionID: String?
        let text: String
    }
    var peerNotices: [PeerTaskNotice] = []
    var activePeerTaskNoticeID: String?

    // Beginning the model-generated reply must be scheduled before its captions on the Caption channel.
    static var beginReply: InternalAction {
        InternalAction(
            domain: "Avatar", module: "", function: "beginReplyTurn")
    }
    var activeReplyWaitingID: String?
    var replyPresentation: (@Sendable (Bool) async -> Void)?
    /// Generic request-latency facts. The role owns content and calls its own presentation tools.
    var deliverWaitingTool: (@Sendable (OutputEnvelope) async -> Void)?
    func bindReplyWaiting(
        deliver: (@Sendable (OutputEnvelope) async -> Void)? = nil,
        _ callback: @escaping @Sendable (Bool) async -> Void
    ) {
        deliverWaitingTool = deliver
        replyPresentation = callback
    }
    static var replyWaiting: InternalTool {
        InternalTool(path: "Expression.setReplyWaiting", required: ["enabled", "requestID"])
    }
    // The Speech.Playback channel schedules model-generated reply audio after text-to-speech preparation.
    static var playback: InternalAction {
        InternalAction(
            domain: "Speech", module: "Playback", function: "speak", required: ["audioID"])
    }
    static var wakePlayback: InternalTool {
        InternalTool(path: "Speech.Playback.speak", required: ["fileID"])
    }
    static var playbackVolume: InternalTool {
        InternalTool(path: "Speech.Playback.setVolume", required: ["volume"])
    }
    // Captions render model-generated text through the ordered Caption channel.
    static var caption: InternalAction {
        InternalAction(
            domain: "Avatar", module: "", function: "print", required: ["text"])
    }

    let uiHome: UIHomeContainer?
    let uiSessionID: String?
    var uiTextOrdinal: UInt64 = 0
    let actionSessions: AgentActionSessions?
    let quietTimeout: @Sendable () -> Int
    var captureWindows: UInt64 = 0
    var lastRecognizedWindow: UInt64 = 0
    let savedWakeReply: @Sendable (UUID?) async throws -> (text: String, fileID: UUID)?
    let wakeIdentity: @Sendable () async throws -> (name: String?, revision: UUID?, wake: Bool, interrupt: Bool)
    var recentWakeUtterances: [(id: String, acknowledge: Bool)] = []
    let listening: (any ListeningControlling)?
    /// One speaking policy change can apply at a time.
    var speakingChangeInProgress = false
    var ephemeralImageIDs: Set<String> = []

    public init(
        actionSessions: AgentActionSessions? = nil,
        speechOutput: (any AssistantSpeechProducing)? = nil,
        inputDecision: AssistantInputDecision? = nil, fullDuplex: Bool = false,
        decisionLog: (@MainActor @Sendable (InputDecisionSnapshot, InputDecisionOutcome, Duration) -> Void)? = nil,
        keywordLog: (@MainActor @Sendable (DecisionLogItem) -> Void)? = nil,
        controlLog: (any RuntimeLogWriting)? = nil,
        inputQueueStatus: @escaping @Sendable (Int, Int) async -> Void = { _, _ in },
        uiHome: UIHomeContainer? = nil, uiSessionID: String? = nil, speechSessionID: String? = nil,
        listeningInitiallyEnabled: Bool = true,
        capacity: Int = 32, presentsReply: Bool = false,
        outputCapacity: Int = 256, chat: (any ChatCapability)? = nil,
        chatProvider: (@Sendable () async throws -> any ChatCapability)? = nil,
        configuration: AgentConfiguration? = nil,
        conversations: AssistantHistoryStore = AssistantHistoryStore(),
        communications: (any AgentMessageRepository)? = nil,
        listening: (any ListeningControlling)? = nil,
        allowsInterruptionKeyword: (@Sendable (String, String) async throws -> Bool)? = nil,
        wakeIdentity:
            @escaping @Sendable () async throws -> (name: String?, revision: UUID?, wake: Bool, interrupt: Bool) = {
                (nil, nil, false, false)
            },
        quietTimeout: @escaping @Sendable () -> Int = { 60 },
        savedWakeReply: @escaping @Sendable (UUID?) async throws -> (text: String, fileID: UUID)? = { _ in nil },
        modelName: @escaping @Sendable () async throws -> String = { "Unspecified model" },
        observations:
            @escaping @Sendable ([AssistantChatObservation], AgentInput, any ChatCapability) async throws ->
            [ChatMessage] =
            { _, _, _ in [] },
        context: AgentContextRepository<State>,
        speakingPolicyChanges: ActionStateChanges? = nil,
        foregroundTaskChanges: ActionStateChanges? = nil,
        capabilities: CapabilityRegistry? = nil,
        prompt: (@Sendable (CapabilityRegistry) throws -> String)? = nil,
        language: @escaping @Sendable () -> String = { "en" }
    ) throws {
        self.inputQueueStatus = inputQueueStatus
        self.speakingPolicyChanges = speakingPolicyChanges
        self.foregroundTaskChanges = foregroundTaskChanges
        self.fullDuplex = fullDuplex
        self.inputDecision = inputDecision
        self.decisionLog = decisionLog
        self.keywordLog = keywordLog
        self.controlLog = controlLog
        self.speechOutput = speechOutput
        self.uiHome = uiHome
        self.uiSessionID = uiSessionID
        self.speechSessionID = speechSessionID
        self.interruptionState = .init(listeningEnabled: listeningInitiallyEnabled)
        guard uiHome == nil || uiSessionID != nil else { throw CommunicationError.invalidPayload }
        guard (1...8191).contains(capacity), (1...8192).contains(outputCapacity) else {
            throw CommunicationError.invalidPayload
        }
        let taskStream = AsyncStream<ForegroundTaskJournal>.makeStream(bufferingPolicy: .bufferingNewest(1))
        taskUpdates = taskStream.stream
        taskContinuation = taskStream.continuation
        self.actionSessions = actionSessions
        self.presentsReply = presentsReply
        queue = try SignalInbox(capacity: capacity + 1)
        self.contextRepository = context
        guard contextRepository.agentID == State.agentID else { throw AgentConfigurationError.identityMismatch }
        let configuration = try configuration ?? AgentConfigurations.load(named: State.configurationName)
        guard configuration.agentID == State.agentID else { throw AgentConfigurationError.identityMismatch }
        let runtimeCapabilities = try State.runtimeCapabilities(capabilities ?? configuration.capabilities)
        descriptor = AgentDescriptor(
            category: configuration.category, publicationChannels: configuration.communication.publicationChannels,
            id: configuration.agentID, name: State.configurationName,
            inputs: configuration.inputKinds,
            executionContracts: configuration.executionFeedback,
            outputs: [.communication, .actionCall, .toolCall, .control],
            capabilities: runtimeCapabilities)
        self.capacity = capacity
        self.chatProvider =
            chatProvider ?? {
                guard let chat else { throw CapabilityError.unavailable("Chat capability not configured") }
                return chat
            }
        usesActionTree = State.usesActionTree
        guard !usesActionTree || actionSessions != nil else {
            throw AgentConfigurationError.invalidField("State context required")
        }
        if usesActionTree, let communications {
            guard conversations.tasks.storageScope == communications.storageScope else {
                throw RecordStorageError.invalidRecord
            }
        }
        taskRecords = usesActionTree ? conversations.tasks : nil
        self.communicationPolicy = configuration.communication
        let labels = try InterruptionKeywordPolicy.load()
        self.allowsInterruptionKeyword = allowsInterruptionKeyword ?? { label, _ in labels.contains(label) }
        self.quietTimeout = quietTimeout
        self.savedWakeReply = savedWakeReply
        self.wakeIdentity = wakeIdentity
        self.listening = listening
        self.modelCapabilities = runtimeCapabilities
        let templates = try AgentPrompts.load(named: State.configurationName)
        let requiredTemplates: Set<String> = [
            "actionObservations", "historicalExecution", "replyInterruptedMarker", "toolFailure",
        ]
        guard requiredTemplates.isSubset(of: templates.names) else { throw PromptTemplateError.invalidDocument }
        self.language = language
        self.prompt = prompt ?? State.systemPrompt
        self.observations = observations
        self.conversations = conversations
        self.communications = communications
        self.modelName = modelName
        let stream = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(outputCapacity))
        outputs = stream.stream
        continuation = stream.continuation
    }

    /// Shared with explicit model diagnostics; capability declarations remain in role JSON.
    public nonisolated static func systemPrompt(capabilities: CapabilityRegistry) throws -> String {
        try State.systemPrompt(capabilities)
    }

    /// Complete fixed capabilities, including code-owned calls declared by the role.
    public nonisolated static func runtimeCapabilities(_ model: CapabilityRegistry) throws -> CapabilityRegistry {
        try State.runtimeCapabilities(model)
    }

    /// Speech and caption grants shared by every chat State; States add their own on top.
    nonisolated static func chatRuntimeCapabilities(_ model: CapabilityRegistry) throws -> CapabilityRegistry {
        try model.adding(
            internalActions: [playback, beginReply, caption]
                .filter { grant in
                    !model.internalActions.contains { $0.path == grant.path }
                },
            internalTools: [wakePlayback, playbackVolume, replyWaiting].filter { grant in
                !model.internalTools.contains { $0.path == grant.path }
            })
    }

    /// Shared speech/caption latency policy, independent of shared lexical parsing.
    public nonisolated static var textSegmentation: TextSegmentationPolicy {
        get throws {
            try TextSegmentationPolicy(hanziLimit: 60, otherLimit: 120, firstHanziLimit: 20, firstOtherLimit: 60)
        }
    }

    /// Agent-owned text expansion. Speech text becomes an audioID before Actions admission.
    public nonisolated static func mapText(_ text: String) throws -> [GenerationEvent] {
        [
            .action(
                ActionCall(actionPath: playback.path, parameters: ["text": text])),
            .action(try caption.call(["text": text])),
        ]
    }
}
