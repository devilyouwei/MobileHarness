import AgentCore
import ExecutionRuntime
import Foundation
import FunctionContracts
import ModelKit
import ModelKitDefaults
import ModelKitRuntime
import StorageFiles
import StorageSQLite
import StorageTasks
import Synchronization
import Testing

@testable import Actions
@testable import Agents

/// Answers each request with the next scripted reply; an `Error` entry fails that request.
private final class ScriptedChat: ChatCapability, Sendable {
    private let script: Mutex<[Result<String, QuietTestFailure>]>
    private let received = Mutex<[ChatRequest]>([])
    private let delay: Duration
    init(_ script: [Result<String, QuietTestFailure>], delay: Duration = .zero) {
        self.script = Mutex(script)
        self.delay = delay
    }
    var availability: CapabilityAvailability { .available }
    var requests: [ChatRequest] { received.withLock { $0 } }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        received.withLock { $0.append(request) }
        let next = script.withLock { $0.isEmpty ? .failure(.exhausted) : $0.removeFirst() }
        if delay > .zero { try await Task.sleep(for: delay) }
        let text = try next.get()
        let pair = InferenceSession<ChatEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.text(text))
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}
private enum QuietTestFailure: Error { case failed, exhausted }

private final class ScriptedDecision: ModelDecisionProviding, Sendable {
    private let script: Mutex<[Result<Bool, QuietTestFailure>]>
    private let received = Mutex<[NoulRequest]>([])
    private let delay: Duration

    init(_ script: [Result<Bool, QuietTestFailure>], delay: Duration = .zero) {
        self.script = Mutex(script)
        self.delay = delay
    }

    var requests: [NoulRequest] { received.withLock { $0 } }
    var availability: CapabilityAvailability { .available }
    func load() {}
    func warmup() {}
    func warmup(reportLoading: @escaping @Sendable (Bool) async -> Void) {}
    func unload() {}
    func status() -> ModelState { .ready }
    func choice(_ request: DecisionRequest) throws -> InferenceSession<DecisionResult> {
        throw CapabilityError.invalidRequest("Expected a boolean Decision request")
    }
    func noul(_ request: NoulRequest) async throws -> InferenceSession<NoulResult> {
        received.withLock { $0.append(request) }
        let next = script.withLock { $0.isEmpty ? .failure(.exhausted) : $0.removeFirst() }
        if delay > .zero { try await Task.sleep(for: delay) }
        let pair = InferenceSession<NoulResult>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { _ in 16 })
        try pair.emitter.yield(NoulResult(value: next.get()))
        pair.emitter.finish()
        return pair.session
    }
}

private func localDecision(_ model: ScriptedDecision, cloud: ScriptedChat? = nil, timeout: Duration = .seconds(2))
    -> AssistantInputDecision
{
    AssistantInputDecision(
        local: model, configuration: { (true, cloud.map { chat in { @Sendable in chat } }) },
        timeout: timeout, localTimeout: timeout)
}

private func quietInput() throws -> AgentInput {
    AgentInput(
        id: UUID().uuidString, sessionID: "s",
        payload: .audio(try syntheticAudioInput(samples: Data(count: 8), sampleRate: 16000, sequence: 0, timestamp: 0)))
}

private func until(_ condition: @Sendable () async -> Bool) async throws {
    for _ in 0..<500 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timed out waiting for a condition")
}

@Test(.actionCatalog) func quietAndInterruptReadTheSameDecisionSelection() async throws {
    let first = ScriptedDecision([.success(false), .success(true)])
    let second = ScriptedDecision([.success(false), .success(false)])
    let selected = Mutex("first")
    let service = AssistantInputDecision(
        localModel: { $0 == "first" ? first : second },
        selectedConfiguration: { (selected.withLock { $0 }, nil) }, timeout: .seconds(8), localTimeout: .seconds(8))
    let judge = QuietExitJudge(decision: service)
    let input = try quietInput()

    for (id, expected) in [("first", QuietJudgement.Decision.exit), ("second", .stay)] {
        selected.withLock { $0 = id }
        let interrupt = await service.classify(
            InputDecisionSnapshot(input: input, text: "Hold on.", currentAssistantReply: "My answer is…"))
        #expect(interrupt.route == .local(modelID: id) && interrupt.modelResult == false)
        let awake = try await judge.judge("Go ahead.", context: .init(requestID: id + ".awake"))
        #expect(awake.decision == expected && awake.tier == "local" && awake.modelID == id)
    }
    for model in [first, second] {
        try #require(model.requests.count == 2)
        #expect(
            model.requests[0].text
                == "You are saying: “My answer is…”\nNew input received while you are speaking: “Hold on.”\n")
        #expect(
            model.requests[0].instructions.contains(
                "If the addressee, transcription, or intent is unclear, return false."))
        #expect(model.requests[1].text == "Go ahead.")
        #expect(model.requests[1].instructions.contains("inviting you to talk again"))
    }
    await service.stop()
}

@Test(.actionCatalog) func quietUsesTheSelectedCloudDecision() async throws {
    let cloud = ScriptedChat([.success("true")])
    let service = AssistantInputDecision(
        local: UnavailableDecision(), configuration: { (false, { cloud }) },
        timeout: .seconds(8), localTimeout: .seconds(8))
    let judge = QuietExitJudge(decision: service)
    let result = try await judge.judge("Go ahead.", context: .init(requestID: "cloud.awake"))
    #expect(result.tier == "cloud" && result.decision == .exit)
    let request = try #require(cloud.requests.first)
    #expect(request.context.requestID == "cloud.awake")
    #expect(request.messages.first?.content.contains("Return only the JSON boolean true or false.") == true)
    await service.stop()
}

@Test(.actionCatalog, arguments: [false, true])
func quietFailureOrTimeoutDoesNotTryAnotherModel(timesOut: Bool) async throws {
    let local = ScriptedDecision(
        [.failure(.failed)], delay: timesOut ? .seconds(30) : .zero)
    let cloud = ScriptedChat([.success("true")])
    let service = localDecision(local, cloud: cloud, timeout: .milliseconds(300))
    let judge = QuietExitJudge(decision: service)
    await #expect(throws: CapabilityError.self) {
        try await judge.judge("Go ahead.", context: .init(requestID: "failure.awake"))
    }
    #expect(local.requests.count == 1 && cloud.requests.isEmpty)
    await service.stop()
}

private final class ListeningWrites: Sendable {
    private let values = Mutex<[Bool]>([])
    var valuesWritten: [Bool] { values.withLock { $0 } }
    func record(_ mode: Bool) { values.withLock { $0.append(mode) } }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func quietEpisodeEnablesListeningOnExitAndRecordsEveryJudgment() async throws {
    let repositories = try SQLiteRepositories.temporary()
    let decision = ScriptedDecision([.success(false), .success(true)])
    let coordinator = ListeningCoordinator(
        judge: QuietExitJudge(decision: localDecision(decision)), dialogs: repositories.listeningDialogs, sessionID: "s"
    )
    let writes = ListeningWrites()
    let released = Mutex<[String]>([])
    let cancels = Mutex(0)
    coordinator.bind(
        cancelReply: { cancels.withLock { $0 += 1 } },
        enableListening: { [coordinator] in
            writes.record(true)
            try await coordinator.apply(true, source: .host)
        },
        release: { input in released.withLock { $0.append(input.id) } })
    try await coordinator.apply(true, source: .model)
    try await coordinator.apply(false, source: .host)
    #expect(!coordinator.isSpeaking && cancels.withLock { $0 } == 1)
    coordinator.receiveQuiet("我想一想", try quietInput())
    try await until { (try? await repositories.listeningDialogs.recentListeningDialogs(limit: 10).count) == 1 }
    #expect(!coordinator.isSpeaking && writes.valuesWritten.isEmpty)
    let inviting = try quietInput()
    coordinator.receiveQuiet("好了，你可以跟我说话了", inviting)
    try await until { coordinator.isSpeaking }
    #expect(writes.valuesWritten == [true])
    try await until { released.withLock { $0 } == [inviting.id] }
    let rows = try await repositories.listeningDialogs.recentListeningDialogs(limit: 10).reversed()
    #expect(rows.map(\.decision) == [.stay, .exit])
    #expect(Set(rows.map(\.episodeID)).count == 1)
    #expect(rows.allSatisfy { $0.modelTier == "local" && $0.modelID == "d3-edge" })
    #expect(rows.map(\.text) == ["我想一想", "好了，你可以跟我说话了"])
    // Speech after the episode no longer reaches the judge.
    coordinator.receiveQuiet("还在吗", try quietInput())
    try await Task.sleep(for: .milliseconds(100))
    #expect(try await repositories.listeningDialogs.recentListeningDialogs(limit: 10).count == 2)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func modelCanEnterQuietAndSettleBeforeTheNextSpeechInput(literal: Bool) async throws {
    let condition = literal ? "literal:秦始皇" : "Wait for 秦始皇"
    let repositories = try SQLiteRepositories.temporary()
    let judge = ScriptedDecision([.success(false), .success(false), .success(true)])
    let decision = localDecision(judge)
    let coordinator = ListeningCoordinator(
        judge: QuietExitJudge(decision: decision),
        dialogs: repositories.listeningDialogs, sessionID: "s")
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let model = ScriptedChat([
        .success(
            "Okay. <Speech.setSpeaking enabled=\"false\" wakeCondition=\"\(condition)\"/>"
        ),
        .success("I can speak again."),
    ])
    let speechApp = SpeechActionApp()
    let speechDeclarations = speechApp.definitions.compactMap(\.declaration)
    let speechNode = try ActionCapabilityNode(
        path: "Speech", summary: "Speech",
        children: ActionCapabilityNode.modules(for: "Speech", actions: speechDeclarations, states: speechApp.appStates))
    let otherStartupNodes = try ["Expression", "Device", "UI", "AgentTask"].map {
        try ActionCapabilityNode(path: $0, summary: $0)
    }
    let mounted = try AgentPromptRegistry(
        fixtureCapabilityTree(
            ActionCapabilityDirectory(
                root: .init(path: "", summary: "System", children: otherStartupNodes + [speechNode]))))
    let agent = try AssistantAgent(
        promptRegistry: mounted, inputDecision: decision, fullDuplex: true, speechSessionID: "s",
        chat: model, listening: coordinator, context: context)
    let speech = try await bindSpeechRequests(agent)
    let interruptions = Mutex(0)
    coordinator.bind(
        cancelReply: { interruptions.withLock { $0 += 1 } },
        enableListening: { [weak agent] in
            try await agent?.updateSpeakingFromHost(true)
        },
        release: { [weak agent] in try await agent?.receiveAwakeningInput($0) })
    try await agent.start()
    let pump = Task {
        let outputs = FixtureGenerationOutputs(
            agent: agent,
            observer: { envelope in
                guard case .actionCall(let call) = envelope.output, call.actionPath.description == "Speech.setSpeaking",
                    envelope.roundID != nil
                else { return }
                do {
                    try await fixtureSpeakingAction(
                        call.functionRequest,
                        in: mounted.capabilities.directory, envelope: envelope)
                } catch {
                    Issue.record("Speech Action failed: \(error)")
                }
            },
            actionCompletion: { call in
                call.actionPath.description == "Speech.setSpeaking"
                    ? (.value("Quiet mode entered"), nil) : (.completed, nil)
            })
        for try await _ in outputs {}
    }
    defer { pump.cancel() }

    try await agent.receive(.init(id: "enter", sessionID: "s", payload: .text("Listen quietly.")))
    try await until { (try? await context.snapshot().work["enter"]?.state) == .completed }
    try #require(!coordinator.isSpeaking)
    #expect(try await context.snapshot().work["enter"]?.state == .completed)
    #expect(try await context.snapshot().state.history.current.turns.last?.modelRequests?.last?.state == .completed)
    #expect(try await !context.snapshot().state.speakingPolicy.enabled)
    #expect(interruptions.withLock { $0 } == 0)
    #expect(await speech.cancelledInputs.contains("enter"))

    func receive(_ text: String, id: String) async throws {
        let payload = InputPayload.observation(.transcript(text, final: true))
        try await agent.receive(
            .init(
                id: id, sessionID: "s", payload: payload,
                metadata: .init(payload: payload, source: "speechPerception", origin: .agent, rootID: id)))
    }
    let beforeWake = try await context.snapshot().state.speakingPolicy
    #expect(!beforeWake.enabled && beforeWake.wakeCondition == condition)
    try await receive("你是谁？", id: "greeting")
    try await until { (try? await repositories.listeningDialogs.recentListeningDialogs(limit: 10).count) == 1 }
    #expect(!coordinator.isSpeaking)
    #expect(try await context.snapshot().work["greeting"] == nil)
    try await agent.receive(.init(id: "typed", sessionID: "s", payload: .text("还在吗？")))
    try await until { (try? await repositories.listeningDialogs.recentListeningDialogs(limit: 10).count) == 2 }
    #expect(try await context.snapshot().work["typed"] == nil)
    #expect(model.requests.count == 1)
    try await receive("秦始皇", id: "wake")
    try await until { (try? await context.snapshot().work["wake"]?.state) == .completed }
    #expect(try await context.snapshot().work["wake"]?.state == .completed)
    let rows = try await repositories.listeningDialogs.recentListeningDialogs(limit: 10)
    #expect(rows.map(\.decision) == [.exit, .stay, .stay])
    #expect(rows.map(\.modelTier) == ["local", "local", "local"])
    #expect(judge.requests.count == 3)
    #expect(model.requests.count == 2)
    for (request, text) in zip(judge.requests, ["你是谁？", "还在吗？", "秦始皇"]) {
        #expect(request.instructions.contains("satisfy the agreement"))
        let fields = try JSONDecoder().decode([String: String].self, from: Data(request.text.utf8))
        #expect(
            fields == [
                "wakeCondition": literal ? "The user must say this exact phrase: 秦始皇" : condition,
                "latestUtterance": text,
            ])
    }
    let afterWake = try await context.snapshot().state.speakingPolicy
    #expect(afterWake.enabled && afterWake.wakeCondition == nil)
    #expect(coordinator.isSpeaking)
    #expect(await speech.requests.values.contains("I can speak again."))
    await agent.stop()
    try await pump.value
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func aNewerUtteranceReplacesAnUnfinishedJudgment() async throws {
    let repositories = try SQLiteRepositories.temporary()
    let coordinator = ListeningCoordinator(
        judge: QuietExitJudge(
            decision: localDecision(ScriptedDecision([.success(false), .success(false)], delay: .milliseconds(300)))),
        dialogs: repositories.listeningDialogs, sessionID: "s")
    coordinator.bind(cancelReply: {}, enableListening: {})
    try await coordinator.apply(false, source: .model)
    coordinator.receiveQuiet("第一句", try quietInput())
    try await Task.sleep(for: .milliseconds(50))
    coordinator.receiveQuiet("第二句", try quietInput())
    try await until { (try? await repositories.listeningDialogs.recentListeningDialogs(limit: 10).count) == 1 }
    try await Task.sleep(for: .milliseconds(500))
    let rows = try await repositories.listeningDialogs.recentListeningDialogs(limit: 10)
    #expect(rows.map(\.text) == ["第二句"])
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func judgeFailuresStayInQuietAreRecordedAndSurfacedOnce() async throws {
    let repositories = try SQLiteRepositories.temporary()
    let reports = Mutex<[String]>([])
    let coordinator = ListeningCoordinator(
        judge: QuietExitJudge(decision: localDecision(ScriptedDecision([]))), dialogs: repositories.listeningDialogs,
        sessionID: "s", report: { message in reports.withLock { $0.append(message) } })
    coordinator.bind(cancelReply: {}, enableListening: {})
    try await coordinator.apply(false, source: .host)
    for index in 0..<ListeningCoordinator.maximumConsecutiveFailures + 1 {
        coordinator.receiveQuiet("句子\(index)", try quietInput())
        try await until {
            (try? await repositories.listeningDialogs.recentListeningDialogs(limit: 10).count) == index + 1
        }
    }
    #expect(!coordinator.isSpeaking)
    #expect(reports.withLock { $0.count } == 1)
    let rows = try await repositories.listeningDialogs.recentListeningDialogs(limit: 10)
    #expect(rows.allSatisfy { $0.decision == .error && $0.error != nil })
}

@Test(.actionCatalog, arguments: [false, true])
func sharedSpeechGateRestoresQuietOnlyOnFreshInstallation(alreadyConfigured: Bool) async throws {
    var saved = AssistantContextState()
    saved.speakingPolicy = .init(enabled: false, wakeCondition: "literal:wake")
    let context = try AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: saved)
    let registry = try publicPromptRegistry()
    let speech = try registry.capabilities.node(Speech.self)
    if alreadyConfigured { try await speech.call(Speech.setSpeaking(enabled: true)) }
    let model = ScriptedChat([])
    let agent = try AssistantAgent(promptRegistry: registry, chat: model, context: context)
    try await agent.start()
    #expect(try await agent.allowsChat() == alreadyConfigured)
    #expect(try await speech.read(Speech.States.speaking).enabled == alreadyConfigured)
    try await speech.call(Speech.setSpeaking(enabled: false))
    try await agent.receive(.init(id: "muted", sessionID: "s", payload: .text("Stay quiet.")))
    #expect(try await context.snapshot().work["muted"] == nil)
    #expect(model.requests.isEmpty)
    try await speech.call(Speech.setSpeaking(enabled: true))
    #expect(try await agent.allowsChat())
    await agent.stop()
}

@Test func assistantPersistsTypedSpeakingPolicy() throws {
    var saved = AssistantContextState()
    saved.speakingPolicy = .init(enabled: false, wakeCondition: "literal:继续")
    let restored = try JSONDecoder().decode(AssistantContextState.self, from: JSONEncoder().encode(saved))
    try restored.validateContextState()
    #expect(!restored.speakingPolicy.enabled)
    #expect(restored.speakingPolicy.wakeCondition == "literal:继续")
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func cancellingWakeJudgmentPreservesQuietState() async throws {
    let repositories = try SQLiteRepositories.temporary()
    let coordinator = ListeningCoordinator(
        judge: QuietExitJudge(decision: localDecision(ScriptedDecision([.success(false)], delay: .seconds(30)))),
        dialogs: repositories.listeningDialogs, sessionID: "s")
    let writes = ListeningWrites()
    coordinator.bind(
        cancelReply: {},
        enableListening: { [coordinator] in
            writes.record(true)
            try await coordinator.apply(true, source: .host)
        })
    try await coordinator.apply(false, source: .model)
    coordinator.receiveQuiet("还没说完", try quietInput())
    coordinator.cancelJudgment()
    #expect(!coordinator.isSpeaking && writes.valuesWritten.isEmpty)
    try await Task.sleep(for: .milliseconds(100))
    #expect(try await repositories.listeningDialogs.recentListeningDialogs(limit: 10).isEmpty)
}

@Test(.actionCatalog) func wakeNameRemainsInPromptWhenBothActionsAreDisabled() async throws {
    let model = ScriptedChat([.success("hello")])
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), speechSessionID: "s", chat: model,
        wakeNames: try await fixtureWakeNames(name: "小满", wake: false, interrupt: false), context: context)
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    let output = Task { for try await _ in FixtureGenerationOutputs(agent: agent) {} }
    defer { output.cancel() }
    try await agent.receive(.init(id: "identity", sessionID: "s", payload: .text("What is your name?")))
    try await until { !model.requests.isEmpty }
    #expect(model.requests.first?.messages.contains { $0.role == .system && $0.content.contains("小满") } == true)
    try await until { (try? await context.snapshot().work["identity"]?.state) == .completed }
    await agent.stop()
    try await output.value
}

@Test(.actionCatalog, arguments: [true, false]) func wakeNameMatchRequiresCurrentProfileAndCaptureToOpenListening(
    wake: Bool
) async throws {
    let revision = UUID()
    let coordinator = ListeningCoordinator(judge: nil, dialogs: nil, sessionID: "s")
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), fullDuplex: true, speechSessionID: "s",
        chat: ScriptedChat([]), listening: coordinator,
        wakeNames: try await fixtureWakeNames(name: "阿洛", revision: revision, wake: wake), context: context
    )
    try await agent.start()
    try await agent.updateSpeakingFromHost(false)
    let turn = AgentTurn(id: "utterance", ordinal: 1)
    let input = AgentInput(id: "name", sessionID: "s", payload: .event("speech.keyword"), turn: turn)
    try await agent.receiveSpeechActivity(input, .init(.captureStarted, generation: "live"))
    func match(_ generation: String, _ version: UUID) -> SpeechKeywordMatch {
        .init(
            generation: generation, utterance: turn.id, label: "wake-name", keyword: "阿洛",
            onset: .zero, matchedAt: .seconds(1), wakeProfileRevision: version)
    }
    try await agent.receiveSpeechKeyword(input, match("retired", revision))
    try await agent.receiveSpeechKeyword(input, match("live", UUID()))
    #expect(!coordinator.isSpeaking)
    try await agent.receiveSpeechKeyword(input, match("live", revision))
    #expect(coordinator.isSpeaking == wake)
    try await agent.updateSpeakingFromHost(false)
    try await agent.receiveSpeechKeyword(input, match("live", revision))
    #expect(!coordinator.isSpeaking)
    await agent.stop()
}

@Test(.actionCatalog, arguments: [true, false])
func wakeNameFinalAndKeywordDeliverOneResponse(command: Bool) async throws {
    let version = UUID()
    let fileID = UUID()
    let plays = Mutex([String]())
    let model = ScriptedChat([.success("收到")])
    let coordinator = ListeningCoordinator(judge: nil, dialogs: nil, sessionID: "s")
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let assistant = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), fullDuplex: true, speechSessionID: "s", chat: model,
        listening: coordinator, wakeNames: try await fixtureWakeNames(name: "阿洛", revision: version, reply: fileID),
        context: context, language: { "zh-Hans" }
    )
    let speech = try await bindSpeechRequests(assistant)
    try await assistant.start()
    let pump = Task {
        for try await envelope in FixtureGenerationOutputs(agent: assistant) {
            if case .nodeRequest(let call) = envelope.output, let id = call.arguments["fileID"] {
                plays.withLock { $0.append(id) }
            }
        }
    }
    defer { pump.cancel() }
    try await assistant.updateSpeakingFromHost(false)
    let turn = AgentTurn(id: "utterance", ordinal: 1)
    let match = SpeechKeywordMatch(
        generation: "g", utterance: turn.id, label: "wake-name", keyword: "阿洛",
        onset: .zero, matchedAt: .milliseconds(500), wakeProfileRevision: version)
    let payload = InputPayload.observation(
        SpeechRecognition(
            .final, text: command ? "阿洛，开灯" : "阿罗",
            generation: "g", wakeMatch: match, nameOnly: true
        ).message())
    func final(_ source: String) -> AgentInput {
        AgentInput(
            id: "call", sessionID: "s", payload: payload,
            metadata: .init(
                payload: payload, source: source, incarnation: "live", origin: .agent,
                rootID: "call", topic: "user.input.speech"), turn: turn)
    }
    let input = final("speechPerception")
    try await assistant.receiveSpeechActivity(input, .init(.captureStarted, generation: "g"))
    await #expect(throws: CommunicationError.unauthorized) { try await assistant.receive(final("writer")) }
    if !command { try await assistant.receiveSpeechKeyword(input, match) }
    try await assistant.receive(input)
    try await assistant.receiveSpeechKeyword(input, match)
    try await assistant.receive(input)
    try await until {
        command ? await speech.requests.values.contains("收到") : plays.withLock { $0 == [fileID.uuidString] }
    }
    #expect(coordinator.isSpeaking)
    #expect(model.requests.count == (command ? 1 : 0))
    if command {
        try await until { (try? await context.snapshot().work["call"]?.state) == .completed }
        #expect(
            model.requests.first?.messages.contains(where: { $0.role == .system && $0.content.contains("阿洛") }) == true)
    }
    #expect(await speech.requests.values.count == (command ? 1 : 0))
    await assistant.stop()
    try await pump.value
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true], [false, true])
func wakeNameOrEditedKeywordInterruptsTheReplyAlreadyInProgressOnce(personalName: Bool, interrupt: Bool) async throws {
    let words = InterruptionKeywordSettings(store: try MemoryDocumentStore<SpeechKeywordLexicon>(maximumBytes: 131072))
    _ = try await words.handle(.save(previous: "stop", phrase: "hold on"))
    let lexicon = try await words.lexicon()
    let label = try #require(lexicon.keywords().first { lexicon.phrase(for: $0.label) == "hold on" }?.label)
    let revision = UUID()
    let model = ScriptedChat([.success("unfinished")], delay: .seconds(20))
    let coordinator = ListeningCoordinator(judge: nil, dialogs: nil, sessionID: "s")
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), fullDuplex: true, speechSessionID: "s", chat: model,
        listening: coordinator,
        allowsInterruptionKeyword: { label, phrase in try await words.lexicon().phrase(for: label) == phrase },
        wakeNames: try await fixtureWakeNames(revision: revision, interrupt: interrupt), context: context)
    _ = try await bindSpeechRequests(agent)
    let interruptions = Mutex(0)
    let notices = Mutex<[String]>([])
    await agent.bindInterruptionFeedback { id in notices.withLock { $0.append(id) } }
    await agent.bindFixtureInputInterruption { session in
        try await agent.applySessionControl(.interruptSession, sessionID: session)
        interruptions.withLock { $0 += 1 }
    }
    try await agent.start()
    let pump = Task { for try await _ in FixtureGenerationOutputs(agent: agent) {} }
    defer { pump.cancel() }
    try await agent.receive(.init(id: "previous", sessionID: "s", payload: .text("Tell me a story.")))
    try await until { !model.requests.isEmpty }
    let time = SpeechSignalClock.offset(at: .now)
    let hit = SpeechKeywordMatch(
        generation: "g", utterance: "u", label: personalName ? "wake-name" : label,
        keyword: personalName ? "Alo" : "hold on",
        onset: time, matchedAt: time, wakeProfileRevision: personalName ? revision : nil)
    let payload = InputPayload.observation(hit.message())
    let input = AgentInput(
        id: "call", sessionID: "s", payload: payload,
        metadata: .init(
            payload: payload, source: "speechPerception", incarnation: "live",
            origin: .agent, rootID: "call", topic: "perception.speech.keyword"),
        turn: .init(id: "u", ordinal: 1))
    try await agent.receiveSpeechActivity(input, .init(.captureStarted, generation: "g"))
    let removed = SpeechKeywordMatch(
        generation: "g", utterance: "u", label: "en-stop", keyword: "stop", onset: time, matchedAt: time)
    try await agent.receiveSpeechKeyword(input, removed)
    #expect(interruptions.withLock { $0 } == 0)
    try await agent.receive(input)
    try await agent.receive(input)
    if personalName && !interrupt {
        #expect(interruptions.withLock { $0 } == 0)
    } else {
        try await until { notices.withLock { $0 == [input.id] } }
        #expect(interruptions.withLock { $0 } == 1)
    }
    #expect(notices.withLock { $0 } == (personalName && !interrupt ? [] : [input.id]))
    #expect(coordinator.isSpeaking)
    #expect(model.requests.count == 1)
    await agent.stop()
    try await pump.value
}

@Test(.actionCatalog) func silentCaptureClosesSpeakingOnlyAfterConfiguredAudioDuration() async throws {
    let coordinator = ListeningCoordinator(judge: nil, dialogs: nil, sessionID: "s")
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), speechSessionID: "s",
        listening: coordinator, wakeNames: try await fixtureWakeNames(timeout: 30), context: context)
    try await agent.start()
    let input = AgentInput(id: "capture", sessionID: "s", payload: .event("capture"))
    try await agent.receiveSpeechActivity(input, .init(.captureStarted, generation: "one"))
    try await agent.receiveSpeechActivity(input, .init(.vadProgress, generation: "one", sequence: 937))
    #expect(coordinator.isSpeaking)
    try await agent.receiveSpeechActivity(
        input, .init(.vadProgress, generation: "one", sequence: 938, lastRecognitionWindow: 900))
    #expect(coordinator.isSpeaking)
    try await agent.receiveSpeechActivity(input, .init(.vadProgress, generation: "one", sequence: 1838))
    #expect(!coordinator.isSpeaking)
    #expect(try await !context.snapshot().state.speakingPolicy.enabled)
    try await agent.updateSpeakingFromHost(true)
    try await agent.receiveSpeechActivity(input, .init(.vadProgress, generation: "one", sequence: 1842))
    #expect(coordinator.isSpeaking)
    try await agent.receiveSpeechActivity(input, .init(.captureStopped, generation: "one"))
    try await agent.receiveSpeechActivity(input, .init(.vadProgress, generation: "one", sequence: 3000))
    #expect(coordinator.isSpeaking)
    await agent.stop()
}

@Test(.actionCatalog, arguments: [false, true])
func writerReportWakesAnIdleConversationOnce(fullDuplex: Bool) async throws {
    let session = UUID().uuidString
    let coordinator = ListeningCoordinator(judge: nil, dialogs: nil, sessionID: session)
    let context = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let summary = "The game is ready."
    let model = ScriptedChat([.success(summary)])
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), fullDuplex: fullDuplex, speechSessionID: session,
        presentsReply: true, chat: model, listening: coordinator, wakeNames: try await fixtureWakeNames(timeout: 30),
        context: context)
    let speech = try await bindSpeechRequests(agent)
    try await agent.start()
    let captions = Mutex((policy: ConversationPresentation(), text: ""))
    let pump = Task {
        for try await envelope in FixtureGenerationOutputs(agent: agent) {
            let path: String
            let arguments: [String: String]
            switch envelope.output {
            case .actionCall(let call):
                #expect(fullDuplex && envelope.roundID != nil)
                path = call.actionPath.description
                arguments = call.parameters
            case .nodeRequest(let call):
                guard call.path.hasPrefix("Avatar.") else { continue }
                #expect(!fullDuplex && envelope.roundID == nil)
                path = call.path
                arguments = call.arguments
            default: continue
            }
            captions.withLock { state in
                switch path {
                case "Avatar.beginReplyTurn":
                    if state.policy.accept(envelope.executionContext, update: .beginReply) { state.text = "" }
                case "Avatar.print":
                    if state.policy.accept(envelope.executionContext, update: .reply) {
                        state.text += arguments["text"] ?? ""
                    }
                default: break
                }
            }
        }
    }
    defer { pump.cancel() }
    let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("Make a game"))
    let dialog = try await context.snapshot().state.history.current.id
    func report(origin: String) async throws -> AgentInput {
        let request = AgentTaskRequest(text: "Make a game")
        _ = try await agent.communicate(request.message, parent: parent, to: .writer, originDialog: origin)
        let scope = AgentTaskScope(
            id: request.id, requester: .assistant, executor: .writer, sessionID: session, execution: .background)
        let content = try AgentTaskContent(
            text: summary, event: .init(sequence: 1, kind: .message))
        let result = try AgentTaskResponse(content.signal(.progress, scope: scope))
        let payload = InputPayload.observation(result.message)
        return AgentInput(
            id: try #require(content.event?.eventID), sessionID: session, payload: payload,
            metadata: .init(payload: payload, source: "writer", incarnation: "live", origin: .agent, rootID: scope.id))
    }
    let old = try await report(origin: UUID().uuidString)
    let current = try await report(origin: dialog)
    try await agent.receiveSpeechActivity(parent, .init(.captureStarted, generation: "capture"))
    try await agent.receiveSpeechActivity(parent, .init(.vadProgress, generation: "capture", sequence: 938))
    try #require(!coordinator.isSpeaking)
    try await agent.receive(old)
    #expect(!coordinator.isSpeaking)
    try await agent.receive(current)
    try await until { captions.withLock { $0.text.contains(summary) } }
    let caption = captions.withLock { $0.text }
    #expect(await speech.requests.values.contains(caption))
    #expect(captions.withLock { $0.policy.replyTurn?.id } == current.id)
    #expect(coordinator.isSpeaking)
    #expect(try await context.snapshot().state.speakingPolicy.enabled)
    try await agent.receiveSpeechActivity(parent, .init(.vadProgress, generation: "capture", sequence: 939))
    #expect(coordinator.isSpeaking)
    try await agent.updateSpeakingFromHost(false)
    try await agent.receive(current)
    #expect(!coordinator.isSpeaking)
    #expect(await speech.requests.count == 1)
    #expect(model.requests.count == (fullDuplex ? 1 : 0))
    await agent.stop()
    try await pump.value
}
