import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import PlatformKit
import Synchronization
import Testing

@testable import Actions
@testable import Agents

private func pcm(_ sequence: UInt64 = 0) throws -> ModelKit.AudioFrame {
    try ModelKit.AudioFrame(
        data: Data(repeating: 0, count: 16),
        format: ModelKit.AudioFormat(sampleRate: 24000, channels: 1, encoding: .float32),
        sequence: sequence, timestamp: 0)
}
private func storedPCM() throws -> SpeechPCMFrame {
    let frame = try pcm()
    return try SpeechPCMFrame(
        data: frame.data,
        format: SpeechPCMFormat(
            sampleRate: frame.format.sampleRate, channels: frame.format.channels, encoding: .float32),
        sequence: frame.sequence, timestamp: frame.timestamp)
}
private actor PlaybackSynthesisFixture: SpeechSynthesisCapability {
    nonisolated let availability: CapabilityAvailability = .available
    private(set) var texts: [String] = []
    func synthesize(_ request: SpeechSynthesisRequest) throws -> InferenceSession<SynthesisEvent> {
        texts.append(request.text)
        let pair = InferenceSession<SynthesisEvent>.make(
            context: request.context, limits: try StreamLimits(capacity: 3), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.audio(pcm()))
        try pair.emitter.yield(.audio(pcm(1)))
        try pair.emitter.yield(.finished)
        pair.emitter.finish()
        return pair.session
    }
}
private func admit(
    _ text: String, agent: AssistantSpeechOutput, session: String = UUID().uuidString
)
    async throws -> (String, AudioCache.Owner, any FunctionInput)
{
    let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text(text))
    let audioID = try await agent.prepare(text: text, input: parent)
    let call = ActionCall(
        actionPath: ActionIdentifier(domain: "Speech", module: "Playback", function: "speak"),
        parameters: ["audioID": audioID])
    return (
        audioID, .init(source: "assistant", session: session, input: parent.id),
        FunctionInvocation(source: .assistant, input: parent, call: call, sequence: 1)
    )
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantSynthesisFIFOIsIndependentOfPlayback()
    async throws
{
    let store = AudioCache()
    let model = PlaybackSynthesisFixture()
    let agent = AssistantSpeechOutput()
    let session = SpeechReplySession(synthesis: model, store: store)
    let assembly = try BehaviorAssembly(capabilityModules: [SpeechActionApp(events: session.events)])
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))
    let node = try directory.node(at: "Speech.Synthesis")
    let completed = try node.listen(Speech.Synthesis.Events.completed)
    let progress = try node.listen(Speech.Synthesis.Events.progress)
    #expect(throws: NodeEventError.unknown("Speech.Recognition.partial")) {
        try node.listen(Speech.Recognition.Events.partial)
    }
    try await agent.configure(session)
    let one = try await admit("one", agent: agent)
    let two = try await admit("two", agent: agent)
    let three = try await admit("three", agent: agent)
    let playback = SpeechPlayback(store: store)
    for job in [three, one, two] {
        try await playback.play(job.2) { audio, _ in
            var frames: [UInt64] = []
            while let frame = try await audio.next() {
                frames.append(frame.sequence)
                #expect(
                    frame.format.sampleRate == 24000 && frame.format.channels == 1 && frame.format.encoding == .float32)
                #expect(frame.data == Data(repeating: 0, count: 16) && frame.timestamp == 0)
            }
            #expect(frames == [0, 1])
        }
    }
    #expect(await model.texts == ["one", "two", "three"])
    completed.cancel()
    progress.cancel()
    var completions = completed.makeAsyncIterator()
    for job in [one, two, three] {
        let identity = try #require(try await completions.next())
        #expect(identity.audioID == job.0)
        #expect(identity.sessionID == job.1.session)
        #expect(identity.inputID == job.1.input)
    }
    #expect(try await completions.next() == nil)
    var frames = progress.makeAsyncIterator()
    let latest = try #require(try await frames.next())
    #expect(latest.identity.audioID == three.0)
    #expect(latest.frameSequence == 1)
    await agent.stop()
    await store.shutdown()
}
@Test(.actionCatalog) func cacheOverflowFailsExplicitlyAndDoesNotBlockFollowingSynthesis() async throws {
    let store = AudioCache(audioBytes: 16)
    let model = PlaybackSynthesisFixture()
    let agent = AssistantSpeechOutput()
    let session = SpeechReplySession(synthesis: model, store: store)
    let node = try ActionCapabilityNode(
        path: "Speech.Synthesis", summary: "", events: session.events.synthesis.nodeEvents)
    let failures = try node.listen(Speech.Synthesis.Events.failed)
    try await agent.configure(session)
    let one = try await admit("one", agent: agent)
    let two = try await admit("two", agent: agent)
    for _ in 0..<100 where await agent.snapshot().processed < 2 { try await Task.sleep(for: .milliseconds(2)) }
    failures.cancel()
    var reader = failures.makeAsyncIterator()
    for job in [one, two] {
        #expect(try await reader.next()?.identity.audioID == job.0)
        await #expect(throws: AudioCacheError.capacityExceeded) { try await store.validate(job.0, owner: job.1) }
    }
    #expect(await model.texts == ["one", "two"])
    await agent.stop()
    await store.shutdown()
}
@Test(.actionCatalog) func cacheOwnershipCapacityAndExplicitRelease() async throws {
    let store = AudioCache(capacity: 1)
    let owner = AudioCache.Owner(
        source: "assistant", session: UUID().uuidString, input: UUID().uuidString)
    let id = UUID().uuidString
    try await store.register(id, owner: owner, cancel: {})
    await #expect(throws: AudioCacheError.capacityExceeded) {
        try await store.register(UUID().uuidString, owner: owner, cancel: {})
    }
    let audio = try await store.begin(id)
    try await audio.append(storedPCM())
    await store.complete(id)
    await #expect(throws: AudioCacheError.forbidden) {
        _ = try await store.checkout(
            id, owner: .init(source: "other", session: owner.session, input: owner.input))
    }
    _ = try await store.checkout(id, owner: owner)
    #expect(try await audio.next()?.sequence == 0)
    #expect(try await audio.next() == nil)
    try await store.release(id, owner: owner)
    await #expect(throws: AudioCacheError.missingAudio) { _ = try await store.checkout(id, owner: owner) }
    // Releasing one played segment immediately restores capacity for the next segment.
    let next = UUID().uuidString
    try await store.register(next, owner: owner, cancel: {})
    await store.cancel(owner: owner)
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(next, owner: owner) }
    await store.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(2))) func queuedAndCompletedSpeechSurviveOldSixtySecondExpiry() async throws {
    let store = AudioCache()
    let owner = AudioCache.Owner(
        source: "assistant", session: UUID().uuidString, input: UUID().uuidString)
    let queued = UUID().uuidString
    let ready = UUID().uuidString
    try await store.register(queued, owner: owner, cancel: {})
    try await store.register(ready, owner: owner, cancel: {})
    let audio = try await store.begin(ready)
    try await audio.append(storedPCM())
    await store.complete(ready)
    // Exercise production defaults beyond the removed TTL, without an injected shorter policy.
    try await Task.sleep(for: .seconds(61))
    try await store.validate(queued, owner: owner)
    try await store.validate(ready, owner: owner)
    let retained = try await store.checkout(ready, owner: owner)
    #expect(try await retained.next()?.sequence == 0)
    #expect(try await retained.next() == nil)
    try await store.release(ready, owner: owner)
    await store.cancel(owner: owner)
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(queued, owner: owner) }
    await store.shutdown()
}

@Test(.actionCatalog) func replyCleanupPreservesOtherRepliesAndSessionInterruptionClearsRemainder() async throws {
    let store = AudioCache()
    let session = UUID().uuidString
    let owners = [
        AudioCache.Owner(source: "assistant", session: session, input: UUID().uuidString),
        AudioCache.Owner(source: "assistant", session: session, input: UUID().uuidString),
        AudioCache.Owner(
            source: "assistant", session: UUID().uuidString, input: UUID().uuidString),
    ]
    let ids = [UUID().uuidString, UUID().uuidString, UUID().uuidString]
    for (id, owner) in zip(ids, owners) {
        try await store.register(id, owner: owner, cancel: {})
        let audio = try await store.begin(id)
        try await audio.append(storedPCM())
        await store.complete(id)
    }
    await store.cancel(owner: owners[0])
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(ids[0], owner: owners[0]) }
    try await store.validate(ids[1], owner: owners[1])
    try await store.validate(ids[2], owner: owners[2])
    await store.cancel(sessionID: session)
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(ids[1], owner: owners[1]) }
    try await store.validate(ids[2], owner: owners[2])
    await store.shutdown()
    await #expect(throws: (any Error).self) { try await store.validate(ids[2], owner: owners[2]) }
}

private struct NeverCompletingSpeech: SpeechSynthesisCapability {
    let availability: CapabilityAvailability = .available
    func synthesize(_ request: SpeechSynthesisRequest) async throws -> InferenceSession<SynthesisEvent> {
        try await Task.sleep(for: .seconds(60))
        throw AudioCacheError.closed
    }
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) func audioReadWaitsUntilExplicitCancellation() async throws {
    let audio = AudioStream(id: UUID().uuidString)
    let read = Task { try await audio.next() }
    try await Task.sleep(for: .milliseconds(40))
    read.cancel()
    await #expect(throws: CancellationError.self) { _ = try await read.value }
}
@Test(.actionCatalog) func cancellationIsScopedToOriginatingAgent() async throws {
    let store = AudioCache()
    let session = UUID().uuidString
    let input = UUID().uuidString
    let one = AudioCache.Owner(source: "assistant", session: session, input: input)
    let two = AudioCache.Owner(source: "other", session: session, input: input)
    let a = UUID().uuidString
    let b = UUID().uuidString
    try await store.register(a, owner: one, cancel: {})
    try await store.register(b, owner: two, cancel: {})
    await store.cancel(owner: one)
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(a, owner: one) }
    try await store.validate(b, owner: two)
    await store.shutdown()
}

private struct UnusedPlaybackChat: ChatCapability {
    let availability: CapabilityAvailability = .available
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> { throw AudioCacheError.closed }
}

private actor ReplyCompletionGate {
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func open() {
        opened = true
        waiter?.resume()
        waiter = nil
    }
}

private actor PlaybackControlFixture: ActionPauseControl, SpeechPlaybackCapability {
    private(set) var requestedVolumes: [Double] = []
    func setVolume(_ volume: Double) { requestedVolumes.append(volume) }
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) { Issue.record("Unexpected play request") }

    private(set) var commands: [ActionControl.Command] = []
    private let delaysPause: Bool

    init(delaysPause: Bool) { self.delaysPause = delaysPause }

    func pause() async throws {
        commands.append(.pause)
        if delaysPause { try await Task.sleep(for: .seconds(10)) }
    }

    func resume() { commands.append(.resume) }
}

private struct PlaybackControlModule: CapabilityModule {
    let definitions: [ActionFunction]
}

@Test func nativeVolumeAcceptsNumbersAndStringsAndPreservesFailures() async throws {
    let playback = PlaybackControlFixture(delaysPause: false)
    let node = SpeechPlaybackNode(source: SpeechPlayer(playback: playback))
    let tools = try DirectFixture(modules: [node])
    let capabilities = try CapabilityRegistry(tools: [
        ToolRegistration(alias: "gain", declaration: SpeechPlaybackNode.setVolumeDeclaration)
    ])
    let executionContext = ActionExecutionContext(
        source: "assistant", sessionID: UUID().uuidString, inputID: UUID().uuidString)
    for json in [#"{"volume":0.5}"#, #"{"volume":"0.5"}"#] {
        let call = try ToolCallParser.parse(
            id: UUID().uuidString, alias: "gain", argumentsJSON: Data(json.utf8), capabilities: capabilities)
        #expect(capabilities.permits(call))
        let response = try await tools.execute(call, context: executionContext, returning: true)
        #expect(response?.isError == false)
    }
    for (arguments, message): ([String: ActionArgumentValue], String) in [
        ([:], "Missing required Action argument 'volume'."),
        (["volume": true], "Invalid value for Action argument 'volume'."),
        (["volume": 1.5], "Invalid value for Action argument 'volume'."),
        (["volume": "abc"], "Invalid value for Action argument 'volume'."),
    ] {
        let request = NodeInvocation(
            id: UUID().uuidString, fixturePath: "Speech.Playback.setVolume", scalarArguments: arguments)
        let result = try await tools.execute(request, context: executionContext, returning: true)
        #expect(result?.isError == true && result?.value == message)
    }
    #expect(await playback.requestedVolumes == [0.5, 0.5])
}

enum PlaybackControlScenario: CaseIterable, Sendable {
    case resumeAfterPause, cancelWhilePaused, resumeDuringPause
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: PlaybackControlScenario.allCases) @MainActor
func playbackControlUsesExecutionIdentityAndKeepsSpeakRunning(scenario: PlaybackControlScenario) async throws {
    let actions = ActionsContainer()
    let playback = PlaybackControlFixture(delaysPause: scenario == .resumeDuringPause)
    let release = ReplyCompletionGate()
    let feedback = Mutex([ActionControlFeedback.Event]())
    let starts = Mutex([ExecutionStart]())
    let results = Mutex([ExecutionResult]())
    let definition = SpeechPlaybackNode.speakDefinition(handler: { _ in
        guard let register = ActionControlRegistration.register else { throw ActionHostError.unavailable }
        try await register(playback)
        await withTaskCancellationHandler {
            await release.wait()
        } onCancel: {
            Task { await release.open() }
        }
    }).supportingControls([.pause, .resume, .cancel])
    let volumeDefinition = try #require(
        SpeechPlaybackNode(source: SpeechPlayer(playback: playback)).nodeFunctions.first {
            $0.path == SpeechPlaybackNode.setVolumeDeclaration.path
        })
    try actions.configure(
        BehaviorAssembly(capabilityModules: [
            PlaybackControlModule(definitions: [definition, volumeDefinition])
        ]))
    let engine = try actions.configureExecution(resources: [SpeechPlayer.resourceDefinition])
    try actions.start()
    let execution = engine
    try actions.bindFeedback(
        .init(
            deliver: { result in
                results.withLock { $0.append(result) }
                return .accepted
            },
            deliverStart: { start in
                starts.withLock { $0.append(start) }
                return .accepted
            },
            deliverControl: { event in
                feedback.withLock { $0.append(event.event) }
                return .accepted
            }))
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "incarnation", sessionID: "session")
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "reply")
    let invocation = try ScheduledAction(
        envelope: .init(
            schedulingScope: .input("reply"),
            context: context),
        call: .init(
            actionPath: .init(domain: "Speech", module: "Playback", function: "speak"),
            parameters: ["audioID": UUID().uuidString]), owner: owner, feedback: .terminal)
    do {
        let executionID = try await execution.enqueueFixture(invocation: invocation)
        try await waitForPlaybackControl { starts.withLock { $0.first?.executionID == executionID } }
        let pause = ActionControl(executionID: executionID, controlSequence: 2, command: .pause)
        let wrongSession = ExecutionOwner(
            endpoint: owner.endpoint, incarnation: owner.incarnation, sessionID: "other-session")
        #expect(try await execution.control(pause, owner: wrongSession)?.status == .unavailable)
        #expect(try await execution.control(pause, owner: owner) == nil)
        let resume = ActionControl(executionID: executionID, controlSequence: 3, command: .resume)
        if scenario == .resumeDuringPause {
            try await waitForPlaybackControl { await playback.commands == [.pause] }
            #expect(try await execution.control(resume, owner: owner) == nil)
        }
        try await waitForPlaybackControl {
            feedback.withLock {
                $0.contains { event in
                    if case .receipt(let receipt) = event { return receipt.controlID == pause.controlID }
                    return false
                }
            }
        }
        let expectedPauseReceipt: ActionControlReceipt.Status = scenario == .resumeDuringPause ? .superseded : .applied
        #expect(try await execution.control(pause, owner: owner)?.status == expectedPauseReceipt)
        let stale = ActionControl(executionID: executionID, controlSequence: 1, command: .resume)
        #expect(try await execution.control(stale, owner: owner)?.status == .superseded)
        #expect(results.withLock { $0.isEmpty })
        if scenario != .resumeDuringPause {
            let volumeContext = ActionExecutionContext(
                source: owner.endpoint, sessionID: owner.sessionID, inputID: "volume")
            let wake = FunctionInvocation(
                tool: .init(
                    id: UUID().uuidString, fixturePath: "Speech.Playback.speak",
                    arguments: ["fileID": UUID().uuidString]), context: volumeContext)
            await #expect(throws: ResourceError.busy) { try await execution.execute(wake, owner: owner) }
            let volumeInvocation = FunctionInvocation(
                tool: .init(
                    id: UUID().uuidString, fixturePath: "Speech.Playback.setVolume",
                    arguments: ["volume": "0.42"]), context: volumeContext)
            #expect(try await execution.execute(volumeInvocation, owner: owner) == .completed)
            #expect(await playback.requestedVolumes == [0.42])
            #expect(await playback.commands == [.pause])
        }
        if scenario == .cancelWhilePaused {
            let cancel = ActionControl(executionID: executionID, controlSequence: 4, command: .cancel)
            #expect(try await execution.control(cancel, owner: owner)?.status == .accepted)
            try await execution.finish(scope: .input("reply"), source: .endpoint(owner))
            #expect(await playback.commands == [.pause])
        } else {
            if scenario == .resumeAfterPause {
                #expect(try await execution.control(resume, owner: owner) == nil)
            }
            try await waitForPlaybackControl {
                feedback.withLock {
                    $0.contains { event in
                        if case .receipt(let receipt) = event { return receipt.controlID == resume.controlID }
                        return false
                    }
                }
            }
            #expect(await playback.commands == [.pause, .resume])
            #expect(results.withLock { $0.isEmpty })
            await release.open()
            try await execution.finish(scope: .input("reply"), source: .endpoint(owner))
        }
        let phases = feedback.withLock { events in
            events.compactMap { event in
                if case .stateChanged(let change) = event { return change.state }
                return nil
            }
        }
        let expectedPhases: [ActionExecutionStateChange.State] =
            switch scenario {
            case .cancelWhilePaused: [.pausing, .paused]
            case .resumeAfterPause: [.pausing, .paused, .resuming, .running]
            case .resumeDuringPause: [.pausing, .resuming, .running]
            }
        #expect(phases == expectedPhases)
        try await waitForPlaybackControl { results.withLock { $0.first?.executionID == executionID } }
        let expectedStatus: ExecutionResult.Status = scenario == .cancelWhilePaused ? .cancelled : .succeeded
        #expect(results.withLock { $0.count == 1 && $0.first?.status == expectedStatus })
        #expect(try await execution.control(resume, owner: owner)?.status == .alreadyFinished)
    } catch {
        await release.open()
        try await actions.stop()
        throw error
    }
    try await actions.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func scheduledSpeechSurvivesWakeToolContention(cancelReply: Bool) async throws {
    let definition = SpeechPlayer.resourceDefinition
    let coordinator = try ResourceCoordinator(definitions: [definition])
    let release = ReplyCompletionGate()
    let started = ReplyCompletionGate()
    let wake = Task {
        try await coordinator.run(resources: [definition.id], owner: nil, lease: nil) {
            await started.open()
            await release.wait()
        }
    }
    await started.wait()
    let reply = Task {
        try await coordinator.run(resources: [definition.id], owner: nil, lease: nil, scheduled: true) { true }
    }
    try await waitForPlaybackControl {
        (try? await coordinator.stateSnapshot().runtime["scheduledWaiters"]) == .count(1)
    }
    if cancelReply {
        reply.cancel()
        await #expect(throws: CancellationError.self) { try await reply.value }
    }
    await release.open()
    try await wake.value
    if !cancelReply { #expect(try await reply.value) }
    #expect(await coordinator.snapshot()[definition.id] == .unlocked)
}

private func waitForPlaybackControl(_ condition: @Sendable () async -> Bool) async throws {
    for _ in 0..<200 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(await condition())
}

@Test(.actionCatalog) func assistantSpeechKeepsInputOwnershipAndRejectsOverflow() async throws {
    let store = AudioCache(capacity: 1)
    let speech = AssistantSpeechOutput()
    try await speech.configure(.init(synthesis: PlaybackSynthesisFixture(), store: store))
    let first = AgentInput(id: UUID().uuidString, sessionID: "conversation", payload: .text("first"))
    let other = AgentInput(id: UUID().uuidString, sessionID: "conversation", payload: .text("other"))
    let id = try await speech.prepare(text: "first", input: first)
    await #expect(throws: AudioCacheError.forbidden) { try await speech.cancel(audioID: id, input: other) }
    await #expect(throws: AudioCacheError.capacityExceeded) {
        _ = try await speech.prepare(text: "second", input: other)
    }
    try await store.validate(id, owner: .init(source: "assistant", session: first.sessionID, input: first.id))
    await speech.cancel(input: other)
    try await store.validate(id, owner: .init(source: "assistant", session: first.sessionID, input: first.id))
    await speech.cancel(input: first)
    let next = try await speech.prepare(text: "next", input: other)
    let audio = try await store.checkout(
        next, owner: .init(source: "assistant", session: other.sessionID, input: other.id))
    var count = 0
    while try await audio.next() != nil { count += 1 }
    #expect(count == 2)
    await speech.stop()
    await #expect(throws: HarnessError.notRunning) { _ = try await speech.prepare(text: "late", input: other) }
}

private struct JoinedSpeechFixture: SpeechSynthesisCapability {
    let availability: CapabilityAvailability = .available
    let entered: ReplyCompletionGate
    let cleanupEntered: ReplyCompletionGate
    let cleanupRelease: ReplyCompletionGate
    func synthesize(_ request: SpeechSynthesisRequest) async throws -> InferenceSession<SynthesisEvent> {
        let pair = InferenceSession<SynthesisEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes },
            waitForCompletion: {
                await cleanupEntered.open()
                await cleanupRelease.wait()
            })
        try pair.emitter.yield(.audio(pcm()))
        await entered.open()
        return pair.session
    }
}

@Test(.actionCatalog) func assistantSpeechCancellationIncludesSessionIdentity() async throws {
    let store = AudioCache()
    let speech = AssistantSpeechOutput()
    try await speech.configure(.init(synthesis: PlaybackSynthesisFixture(), store: store))
    let first = AgentInput(id: "same-input", sessionID: "one", payload: .text("first"))
    let second = AgentInput(id: "same-input", sessionID: "two", payload: .text("second"))
    _ = try await speech.prepare(text: "first", input: first)
    let id = try await speech.prepare(text: "second", input: second)
    await speech.cancel(input: first)
    let audio = try await store.checkout(id, owner: .init(source: "assistant", session: "two", input: "same-input"))
    var frames = 0
    while try await audio.next() != nil { frames += 1 }
    #expect(frames == 2)
    await speech.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantSpeechBoundsProductionEvenWithLargerCache() async throws {
    let speech = AssistantSpeechOutput()
    try await speech.configure(.init(synthesis: NeverCompletingSpeech(), store: AudioCache(capacity: 512)))
    let input = AgentInput(id: "input", sessionID: "session", payload: .text("speech"))
    for _ in 0..<SpeechBufferLimits.jobs { _ = try await speech.prepare(text: "queued", input: input) }
    await #expect(throws: HarnessError.queueFull) { _ = try await speech.prepare(text: "overflow", input: input) }
    await speech.stop()
    #expect(await speech.snapshot().queued == 0)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantSpeechStopJoinsProviderAndRetiresQueuedAudio() async throws
{
    let entered = ReplyCompletionGate()
    let cleanupEntered = ReplyCompletionGate()
    let cleanupRelease = ReplyCompletionGate()
    let store = AudioCache()
    let speech = AssistantSpeechOutput()
    try await speech.configure(
        .init(
            synthesis: JoinedSpeechFixture(
                entered: entered, cleanupEntered: cleanupEntered, cleanupRelease: cleanupRelease),
            store: store))
    let input = AgentInput(id: UUID().uuidString, sessionID: "session", payload: .text("speak"))
    let first = try await speech.prepare(text: "active", input: input)
    await entered.wait()
    let second = try await speech.prepare(text: "queued", input: input)
    let finished = Mutex(false)
    let stopping = Task {
        await speech.stop()
        finished.withLock { $0 = true }
    }
    await cleanupEntered.wait()
    #expect(!finished.withLock { $0 })
    await #expect(throws: HarnessError.notRunning) { _ = try await speech.prepare(text: "late", input: input) }
    await cleanupRelease.open()
    await stopping.value
    #expect(finished.withLock { $0 })
    #expect(await speech.snapshot().queued == 0)
    for id in [first, second] {
        await #expect(throws: AudioCacheError.closed) {
            _ = try await store.checkout(
                id, owner: .init(source: "assistant", session: input.sessionID, input: input.id))
        }
    }
}

private enum ReplyInterruptionFailure: Error, Equatable { case unavailable }

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: ["completed", "failed", "cancelled"])
@MainActor func voiceReplyCancellationJoinsPlaybackBeforeRetiringSessionAudio(outcome: String) async throws {
    let failures = Mutex<[any Error]>([])
    let store = AudioCache(
        report: { component, operation, error in
            failures.withLock { $0.append(error) }
        })
    let session = UUID().uuidString
    let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("speak"))
    let owner = AudioCache.Owner(source: "assistant", session: session, input: input.id)
    let id = UUID().uuidString
    let queued = UUID().uuidString
    try await store.register(id, owner: owner, cancel: {})
    try await store.register(queued, owner: owner, cancel: {})
    let audio = try await store.begin(id)
    try await audio.append(storedPCM())
    await store.complete(id)
    let invocation = FunctionInvocation(
        source: .assistant, input: input,
        call: ActionCall(
            actionPath: .init(domain: "Speech", module: "Playback", function: "speak"),
            parameters: ["audioID": id]), sequence: 1)
    let playbackEntered = ReplyCompletionGate()
    let playbackCancelled = ReplyCompletionGate()
    let releasePlayback = ReplyCompletionGate()
    let nativeStopEntered = ReplyCompletionGate()
    let releaseNativeStop = ReplyCompletionGate()
    let player = SpeechPlayback(store: store)
    let playback = Task {
        try await player.play(audioID: id, invocation: invocation) { stream, _ in
            #expect(try await stream.next() != nil)
            await playbackEntered.open()
            do { try await Task.sleep(for: .seconds(60)) } catch {
                // Model a player that still owns its PCM while joining cancellation cleanup.
                await playbackCancelled.open()
                await releasePlayback.wait()
                throw error
            }
        }
    }
    await playbackEntered.wait()
    let interruption = Task {
        try await VoiceReplyCancellation.run(
            cancelReply: {
                playback.cancel()
                await #expect(throws: CancellationError.self) { try await playback.value }
                if outcome == "failed" { throw ReplyInterruptionFailure.unavailable }
                if outcome == "cancelled" { throw CancellationError() }
            },
            waitForPlaybackStop: {
                await nativeStopEntered.open()
                await releaseNativeStop.wait()
            },
            cleanupAudio: { await store.cancel(sessionID: session) })
    }
    await playbackCancelled.wait()
    // Session cleanup cannot retire unplayed audio while a playback task is still exiting.
    try await store.validate(queued, owner: owner)
    await releasePlayback.open()
    await nativeStopEntered.wait()
    // Joining the Swift action alone is insufficient: the native graph must also have stopped.
    try await store.validate(queued, owner: owner)
    await releaseNativeStop.open()
    if outcome == "failed" {
        await #expect(throws: ReplyInterruptionFailure.unavailable) { try await interruption.value }
    } else if outcome == "cancelled" {
        await #expect(throws: CancellationError.self) { try await interruption.value }
    } else {
        try await interruption.value
    }
    #expect(
        failures.withLock {
            $0.allSatisfy { $0 is CancellationError }
        })
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(queued, owner: owner) }
    await store.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func replyFinishJoinsActionsBeforeCleaningRemainingAudio() async throws {
    let store = AudioCache()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("perform then speak"))
    let owner = AudioCache.Owner(source: "assistant", session: input.sessionID, input: input.id)
    let id = UUID().uuidString
    try await store.register(id, owner: owner, cancel: {})
    let audio = try await store.begin(id)
    try await audio.append(storedPCM())
    await store.complete(id)
    let started = ReplyCompletionGate()
    let release = ReplyCompletionGate()
    let path = ActionIdentifier(domain: "Expression", module: "", function: "express")
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            path: { _ in
                await started.open()
                await release.wait()
                try await store.validate(id, owner: owner)
            }
        ]), deliverResult: { _ in .accepted })
    let manager = AgentManager()
    let fixture = try FixtureNativeAgent(
        chat: UnusedPlaybackChat(),
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState()))
    try await manager.register(ActionFeedbackReceiver(descriptor: fixture.descriptor))
    try await manager.start(.assistant)
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        actions: scheduler, sink: { _ in })
    let round = UUID().uuidString
    try await gateway.dispatch(
        .init(source: .assistant, context: input.context, output: .roundStarted(round), roundID: round))
    try await gateway.dispatch(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .actionCall(ActionCall(actionPath: path, parameters: ["emotion": "smile"])),
            roundID: round, taskScope: input.taskScope))
    await started.wait()
    let finishing = Task {
        try await gateway.dispatch(
            .init(source: .assistant, context: input.context, output: .roundFinished(round), roundID: round))
        try await gateway.dispatch(
            OutputEnvelope(
                source: .assistant, context: input.context, output: .control("agent.finished"),
                taskScope: input.taskScope))
        await store.cancel(owner: owner)
    }
    try await store.validate(id, owner: owner)
    await release.open()
    try await finishing.value
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(id, owner: owner) }
    await gateway.shutdown()
    await manager.stopAll()
    await store.shutdown()
}
@Test(.actionCatalog) func rejectedPlaybackAdmissionLetsCallerReleaseSynthesizedHandle() async throws {
    let store = AudioCache()
    let synth = AssistantSpeechOutput()
    try await synth.configure(.init(synthesis: PlaybackSynthesisFixture(), store: store))
    let job = try await admit("rejected", agent: synth)
    let manager = AgentManager()
    let fixture = try FixtureNativeAgent(
        chat: UnusedPlaybackChat(),
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState()))
    try await manager.register(ActionFeedbackReceiver(descriptor: fixture.descriptor))
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager), tools: DirectFixture(),
        sink: { _ in })
    let original = job.2.testEnvelope
    let round = UUID().uuidString
    try await gateway.dispatch(
        .init(source: .assistant, context: original.context, output: .roundStarted(round), roundID: round))
    let scheduled = OutputEnvelope(
        source: .assistant, context: original.context, output: original.output, roundID: round)
    await #expect(throws: ActionExecutionError.missingHandler(job.2.call.actionPath)) {
        try await gateway.dispatch(scheduled)
    }
    // Gateway reports admission failure; the owning output consumer releases its input resources.
    try await store.validate(job.0, owner: job.1)
    await store.cancel(owner: job.1)
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(job.0, owner: job.1) }
    await synth.stop()
    await gateway.shutdown()
    await manager.stopAll()
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) func synthesisWaitsUntilOwnerStops() async throws {
    let store = AudioCache()
    let agent = AssistantSpeechOutput()
    try await agent.configure(.init(synthesis: NeverCompletingSpeech(), store: store))
    let job = try await admit("wait", agent: agent)
    let audio = try await store.checkout(job.0, owner: job.1)
    let read = Task { try await audio.next() }
    try await Task.sleep(for: .milliseconds(40))
    await agent.stop()
    await #expect(throws: CancellationError.self) { _ = try await read.value }
    await store.shutdown()
}

private struct SlowPlaybackSynthesis: SpeechSynthesisCapability {
    let availability: CapabilityAvailability = .available
    let delayBeforeFirstFrame: Bool

    func synthesize(_ request: SpeechSynthesisRequest) async throws -> InferenceSession<SynthesisEvent> {
        let pair = InferenceSession<SynthesisEvent>.make(
            context: request.context, limits: try StreamLimits(capacity: 3), estimatedBytes: { $0.estimatedBytes })
        Task {
            do {
                if delayBeforeFirstFrame { try await Task.sleep(for: .milliseconds(3200)) }
                try pair.emitter.yield(.audio(pcm(0)))
                if !delayBeforeFirstFrame { try await Task.sleep(for: .milliseconds(3200)) }
                try pair.emitter.yield(.audio(pcm(1)))
                try pair.emitter.yield(.finished)
                pair.emitter.finish()
            } catch { pair.emitter.fail(error) }
        }
        return pair.session
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [true, false])
func slowSynthesisDoesNotTruncatePlayback(delayBeforeFirstFrame: Bool) async throws {
    let store = AudioCache()
    let agent = AssistantSpeechOutput()
    try await agent.configure(
        .init(
            synthesis: SlowPlaybackSynthesis(delayBeforeFirstFrame: delayBeforeFirstFrame), store: store))
    let job = try await admit("complete speech", agent: agent)
    let playback = SpeechPlayback(store: store)
    try await playback.play(job.2) { audio, _ in
        var frames: [UInt64] = []
        while let frame = try await audio.next() { frames.append(frame.sequence) }
        #expect(frames == [0, 1])
    }
    await #expect(throws: AudioCacheError.missingAudio) { try await store.validate(job.0, owner: job.1) }
    await agent.stop()
    await store.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func playbackWithoutReadDeadlineStillCancels() async throws {
    let audio = AudioStream(id: UUID().uuidString)
    let reading = Task { try await audio.next() }
    reading.cancel()
    await #expect(throws: CancellationError.self) { _ = try await reading.value }
    await audio.cancel()
}

@Test(.actionCatalog) func speechRetirementFencesSessionsAndPreservesLateFailure() async throws {
    let store = AudioCache(capacity: 2)
    let first = AudioCache.Owner(source: "assistant", session: "first", input: "same")
    let second = AudioCache.Owner(source: "assistant", session: "second", input: "same")
    try await store.register("old", owner: first, cancel: {})
    try await store.register("current", owner: second, cancel: {})
    await store.cancel(owner: first)
    try await store.validate("current", owner: second)
    await store.fail("current", error: SpeechSynthesisError.invalidOutput)
    await #expect(throws: AudioCacheError.forbidden) { _ = try await store.checkout("current", owner: first) }
    await #expect(throws: SpeechSynthesisError.invalidOutput) { _ = try await store.checkout("current", owner: second) }
    await store.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func speechLookaheadResumesOnReleaseAndHonorsDistantCheckout()
    async throws
{
    let store = AudioCache()
    let model = PlaybackSynthesisFixture()
    let speech = AssistantSpeechOutput()
    try await speech.configure(.init(synthesis: model, store: store))
    let input = AgentInput(id: "burst", sessionID: "voice", payload: .text("reply"))
    let owner = AudioCache.Owner(source: "assistant", session: input.sessionID, input: input.id)
    var ids: [String] = []
    for index in 0..<80 { ids.append(try await speech.prepare(text: String(index), input: input)) }
    try await waitForPlaybackControl { await speech.snapshot().processed >= 4 }
    #expect(await model.texts == ["0", "1", "2", "3"])
    #expect(await speech.snapshot().queued == 76)
    let distant = try await store.checkout(ids[79], owner: owner)
    var frames = 0
    while try await distant.next() != nil { frames += 1 }
    #expect(frames == 2)
    try await store.release(ids[79], owner: owner)
    try await store.release(ids[0], owner: owner)
    try await waitForPlaybackControl { await speech.snapshot().processed >= 6 }
    #expect(await model.texts == ["0", "1", "2", "3", "79", "4"])
    await speech.cancel(input: input)
    #expect(await speech.snapshot().queued == 0)
    #expect(await store.bufferedBytes() == 0)
    await speech.stop()
}

@Test(.actionCatalog) func speechCacheLimitsMaterializedStreamsIndependentlyOfTextHandles() async throws {
    let store = AudioCache()
    let owner = AudioCache.Owner(source: "assistant", session: "s", input: "i")
    for index in 0...64 { try await store.register(String(index), owner: owner, cancel: {}) }
    for index in 0..<64 { _ = try await store.begin(String(index)) }
    await #expect(throws: AudioCacheError.capacityExceeded) { try await store.checkout("64", owner: owner) }
    try await store.cancel("0", owner: owner)
    let last = try await store.checkout("64", owner: owner)
    #expect(try await store.begin("64") === last)
    await store.shutdown()
}

@Test(.actionCatalog) func speechCacheSharesAndReclaimsPCMBytesAcrossStreams() async throws {
    let frame = try storedPCM()
    let store = AudioCache(totalBytes: frame.data.count)
    let owner = AudioCache.Owner(source: "assistant", session: "s", input: "i")
    for id in ["a", "b"] { try await store.register(id, owner: owner, cancel: {}) }
    let first = try await store.begin("a")
    let second = try await store.begin("b")
    try await first.append(frame)
    await #expect(throws: AudioCacheError.capacityExceeded) { try await second.append(frame) }
    #expect(try await first.next() == frame)
    try await second.append(frame)
    #expect(await store.bufferedBytes() == frame.data.count)
    try await store.cancel("b", owner: owner)
    #expect(await store.bufferedBytes() == 0)
    await store.shutdown()
}

@Test(.actionCatalog) func speechStreamReclaimsReadBytesAndRejectsOverflow() async throws {
    let frame = try storedPCM()
    let stream = AudioStream(id: "bounded", maximumBytes: frame.data.count)
    try await stream.append(frame)
    await #expect(throws: AudioCacheError.capacityExceeded) { try await stream.append(frame) }
    #expect(try await stream.next() == frame)
    try await stream.append(frame)
    await stream.finish()
    #expect(try await stream.next() == frame)
    #expect(try await stream.next() == nil)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func speechSessionRestartRejectsPreviousHandles() async throws {
    let queue = SpeechSynthesisQueue(source: "fixture") { _ in }
    let scope = SpeechSynthesisQueue.InputScope(session: "conversation", input: "input")
    let owner = AudioCache.Owner(source: "fixture", session: "conversation", input: "input")
    let old = SpeechReplySession(synthesis: PlaybackSynthesisFixture(), report: { _, _, _ in })
    try await queue.configure(old)
    let stale = try await queue.prepare(text: "first", input: scope)
    await queue.endSession()
    await #expect(throws: AudioCacheError.closed) { try await old.store.validate(stale, owner: owner) }

    let current = SpeechReplySession(synthesis: PlaybackSynthesisFixture(), report: { _, _, _ in })
    try await queue.configure(current)
    await #expect(throws: CancellationError.self) {
        try await queue.preparePlayback(execution: "stale", cachedID: stale, session: scope.session, input: scope.input)
    }
    let id = try await queue.prepare(text: "next", input: scope)
    await #expect(throws: CancellationError.self) {
        try await queue.preparePlayback(execution: "play", cachedID: id, session: "foreign", input: scope.input)
    }
    await #expect(throws: CancellationError.self) {
        try await queue.preparePlayback(execution: "play", cachedID: id, session: scope.session, input: "foreign")
    }
    try await queue.preparePlayback(execution: "play", cachedID: id, session: scope.session, input: scope.input)
    let audio = try await current.store.checkout(id, owner: owner)
    #expect(try await audio.next()?.sequence == 0)
    #expect(try await audio.next()?.sequence == 1)
    #expect(try await audio.next() == nil)
    try await current.store.release(id, owner: owner)
    await queue.stop()
    await #expect(throws: SpeechQueueError.notRunning) { try await queue.configure(current) }
}
