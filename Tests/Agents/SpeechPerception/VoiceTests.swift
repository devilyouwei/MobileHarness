import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import StorageFiles
import Synchronization
import Testing
import UI

@testable import Actions
@testable import Agents
@testable import PlatformKit

private struct RecognitionFixture: SpeechRecognitionCapability {
    let text: String
    let includeFinal: Bool
    var availability: CapabilityAvailability { .available }
    func transcribe(_ request: SpeechRecognitionRequest) async throws -> SpeechRecognitionSession {
        let pair = InferenceSession<TranscriptionEvent>.make(
            context: request.context,
            limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        let segment = UUID().uuidString
        return SpeechRecognitionSession(
            output: pair.session, format: request.format, sendAudio: { _ in },
            finishInput: {
                try pair.emitter.yield(
                    TranscriptionEvent(segmentID: segment, revision: 0, text: "partial", isFinal: false))
                if includeFinal {
                    try pair.emitter.yield(
                        TranscriptionEvent(segmentID: segment, revision: 1, text: text, isFinal: true))
                    try pair.emitter.yield(
                        TranscriptionEvent(segmentID: segment, revision: 2, text: "duplicate", isFinal: true))
                }
                pair.emitter.finish()
            })
    }
}

private actor VoiceProbe {
    var spokenText: [String] = []
    var displayedText: [String] = []
    var audio: [SpeechPCMFrame] = []
    func synthesized(_ text: String) { spokenText.append(text) }
    func displayed(_ text: String) { displayedText.append(text) }
    func played(_ frame: SpeechPCMFrame) { audio.append(frame) }
}

private struct SynthesisFixture: SpeechSynthesisCapability {
    let probe: VoiceProbe
    var producesAudio = true
    var availability: CapabilityAvailability { .available }
    func synthesize(_ request: SpeechSynthesisRequest) async throws -> InferenceSession<SynthesisEvent> {
        #expect(request.locale == "auto")
        await probe.synthesized(request.text)
        let pair = InferenceSession<SynthesisEvent>.make(
            context: request.context,
            limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if producesAudio { try pair.emitter.yield(.audio(try sampleFrame())) }
        try pair.emitter.yield(.finished)
        pair.emitter.finish()
        return pair.session
    }
}

private func sampleFrame() throws -> ModelKit.AudioFrame {
    try ModelKit.AudioFrame(
        data: Data(repeating: 0, count: 320),
        format: ModelKit.AudioFormat(sampleRate: 16_000, channels: 1, encoding: .float32), sequence: 0, timestamp: 0)
}

private func preparedSpeech(
    text: String, input: AgentInput, probe: VoiceProbe, producesAudio: Bool = true
) async throws -> (AssistantSpeechOutput, AudioCache, SpeechPlayback, any FunctionInput) {
    let store = AudioCache()
    let agent = AssistantSpeechOutput()
    try await agent.configure(
        .init(synthesis: SynthesisFixture(probe: probe, producesAudio: producesAudio), store: store))
    let audioID = try await agent.prepare(text: text, input: input)
    let call = ActionCall(
        actionPath: ActionIdentifier(domain: "Speech", module: "Playback", function: "speak"),
        parameters: ["audioID": audioID])
    return (
        agent, store, SpeechPlayback(store: store),
        FunctionInvocation(source: .assistant, input: input, call: call)
    )
}

@Test(.actionCatalog) func voiceGatewaysRoundTripThroughSayAndPrint() async throws {
    let manager = AgentManager()
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: FixedTextChat(text: "固定回复"),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await manager.register(agent)

    let probe = VoiceProbe()
    let store = AudioCache()
    let synth = AssistantSpeechOutput()
    try await synth.configure(.init(synthesis: SynthesisFixture(probe: probe), store: store))
    try await agent.bindSpeechOutput(synth)
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication,
        configurations: AgentConfigurations.all())
    let gateway = AgentPeerTransport(manager: manager, policy: policy)
    let resultDelivery = AgentExecutionFeedbackDelivery(
        manager: manager)
    let playback = SpeechPlayback(store: store)
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            ActionIdentifier(domain: "Speech", module: "Playback", function: "speak"): { invocation in
                try await playback.play(invocation) { audio, _ in
                    while let frame = try await audio.next() { await probe.played(frame) }
                }
            },
            ActionIdentifier(domain: "Avatar", module: "", function: "print"): { invocation in
                try await CaptionControl(
                    updates: ClosureAvatarUpdates(onText: { text, _ in await probe.displayed(text) })
                ).print(invocation: invocation)
            },
        ])
    ) { await resultDelivery.deliverActionResult($0) }
    let tools = DirectFixture()
    let response = await AgentOutputRouter(
        manager: manager, requests: gateway, tools: tools, actions: scheduler, policy: policy
    ) { _ in }
    try await bindFixtureCommunications(agent, port: await response.messaging(for: .assistant))
    try await agent.start()
    let recognition = RecognitionFixture(text: "你好", includeFinal: true)
    let sessionID = UUID().uuidString
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: sessionID) { _ in }
    try await turn.enqueue([.audio([sampleFrame()]), .end(.silence)])
    let text = try await turn.finish()
    await probe.displayed(text)
    let report = try await manager.receiveLocally(
        AgentInput(id: UUID().uuidString, sessionID: sessionID, payload: .text(text)), to: .assistant)
    #expect(report.delivered == [.assistant])
    #expect(await agent.status().processedInputs == 1)
    var tokens: [String] = []
    for await envelope in fixtureOutputs(agent) {
        #expect(envelope.sessionID == sessionID)
        if case .actionCall(let token) = envelope.output { tokens.append(token.actionPath.function) }
        if case .nodeRequest(let token) = envelope.output { tokens.append(token.path) }
        try await response.dispatch(envelope)
        if envelope.output == .control("agent.finished") { break }
    }
    await agent.stop()
    #expect(tokens == ["speak", "print"])
    #expect(await scheduler.executionSnapshot().records.map { $0.path.domain }.sorted() == ["Avatar", "Speech"])
    #expect(await probe.spokenText == ["固定回复"])
    #expect(await probe.displayedText == ["你好", "固定回复"])
    #expect(await probe.audio.count == 1)
    await response.shutdown()
    await synth.stop()
    await store.shutdown()
}

@Test(.actionCatalog) func partialRecognitionNeverSubmitsAgentInput() async throws {
    let manager = AgentManager()
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await manager.register(agent)
    try await agent.start()
    let recognition = RecognitionFixture(text: "", includeFinal: false)
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await turn.enqueue([.audio([sampleFrame()]), .end(.silence)])
    #expect(try await turn.finish().isEmpty)
    #expect(await agent.status().processedInputs == 0)
    await agent.stop()
}

@Test(.actionCatalog) func speechFailureDoesNotInventSuccess() async throws {
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("你好"))
    let (synth, store, playback, invocation) = try await preparedSpeech(
        text: "回复", input: input, probe: probe, producesAudio: false)
    await #expect(throws: SpeechSynthesisError.invalidOutput) {
        try await playback.play(invocation) { audio, _ in
            while let frame = try await audio.next() { await probe.played(frame) }
        }
    }
    #expect(await probe.audio.isEmpty)
    await synth.stop()
    await store.shutdown()
}

@Test(.actionCatalog) func cancellingDuringPlaybackDoesNotDeliverLaterAudio() async throws {
    let manager = AgentManager()
    let fixture = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState()))
    try await manager.register(ActionFeedbackReceiver(descriptor: fixture.descriptor))
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("你好"))
    let (synth, store, playback, invocation) = try await preparedSpeech(text: "回复", input: input, probe: probe)
    let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let actions = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            ActionIdentifier(domain: "Speech", module: "Playback", function: "speak"): { invocation in
                try await playback.play(invocation) { audio, _ in
                    while let frame = try await audio.next() {
                        entered.continuation.yield(())
                        try await Task.sleep(for: .seconds(30))
                        await probe.played(frame)
                    }
                }
            }
        ]), deliverResult: { _ in .accepted })
    let responses = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        tools: DirectFixture(), actions: actions
    ) { _ in }
    let original = invocation.testEnvelope
    let round = UUID().uuidString
    try await responses.dispatch(
        .init(source: .assistant, context: original.context, output: .roundStarted(round), roundID: round))
    let scheduled = OutputEnvelope(
        source: .assistant, context: original.context, output: original.output, roundID: round)
    try await responses.dispatch(scheduled)
    var iterator = entered.stream.makeAsyncIterator()
    _ = await iterator.next()
    await store.cancelAll()
    try await responses.cancel(sessionID: input.sessionID)
    #expect(await probe.audio.isEmpty)
    await responses.shutdown()
    await synth.stop()
    entered.continuation.finish()
}

@Test(.actionCatalog) func longVoiceTurnRecognizesChunksButSubmitsOnlyOnce() async throws {
    let manager = AgentManager()
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await manager.register(agent)
    try await agent.start()
    let gateway = AgentPeerTransport(manager: manager)
    let recognition = RecognitionFixture(text: "一段", includeFinal: true)
    let id = UUID().uuidString
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: id) { _ in }
    try await turn.enqueue([.audio([sampleFrame()]), .end(.maximumDuration)])
    try await turn.enqueue([.audio([sampleFrame()]), .end(.silence)])
    let text = try await turn.finish()
    #expect(text == "一段 一段")
    #expect(await agent.status().processedInputs == 0)
    _ = try await manager.receiveLocally(
        AgentInput(id: UUID().uuidString, sessionID: id, payload: .text(text)), to: .assistant)
    #expect(await agent.status().processedInputs == 1)
    await #expect(throws: CapabilityError.self) {
        try await turn.enqueue([.audio([sampleFrame()]), .end(.silence)])
    }
    await agent.stop()
}

private actor BlockedRecognition: SpeechRecognitionCapability {
    var availability: CapabilityAvailability { .available }
    let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private let finalBeforeStall: String?
    init(finalBeforeStall: String? = nil) { self.finalBeforeStall = finalBeforeStall }

    func transcribe(_ request: SpeechRecognitionRequest) async throws -> SpeechRecognitionSession {
        let pair = InferenceSession<TranscriptionEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        started.continuation.yield(())
        return SpeechRecognitionSession(
            output: pair.session, format: request.format, sendAudio: { _ in },
            finishInput: { [finalBeforeStall] in
                if let finalBeforeStall {
                    try pair.emitter.yield(
                        TranscriptionEvent(segmentID: "final", revision: 0, text: finalBeforeStall, isFinal: true))
                }
                try await Task.sleep(for: .seconds(60))
                pair.emitter.finish()
            })
    }
}

@Test(.actionCatalog) func voiceQueueOverflowIsExplicitAndCancellationReleasesGateway() async throws {
    let model = BlockedRecognition()
    let recognition = model
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await turn.enqueue([.audio([sampleFrame()]), .end(.maximumDuration)])
    var started = model.started.stream.makeAsyncIterator()
    _ = await started.next()
    // A single oversized admission fails regardless of worker scheduling.
    await #expect(throws: CapabilityError.self) {
        try await turn.enqueue(Array(repeating: .end(.maximumDuration), count: 2049))
    }
    await turn.cancel()
    await #expect(throws: CapabilityError.self) { try await turn.finish() }
    let next = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await next.enqueue([.audio([sampleFrame()]), .end(.silence)])
    _ = await started.next()
    await next.cancel()
    await #expect(throws: CapabilityError.self) { try await next.finish() }
}

@Test(.timeLimit(.minutes(1)), arguments: [nil, "停下"] as [String?])
func noTranscriptEndpointCancelsAStalledRecognizer(final: String?) async throws {
    let recognition = BlockedRecognition(finalBeforeStall: final)
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await turn.enqueue([.audio([sampleFrame()])])
    var started = recognition.started.stream.makeAsyncIterator()
    _ = await started.next()
    #expect(try await turn.finish(noTextGrace: .seconds(1)) == (final ?? ""))
    await #expect(throws: CapabilityError.sessionClosed) { try await turn.enqueue([.end(.silence)]) }
}

private struct LiveRecognitionFixture: SpeechRecognitionCapability {
    var availability: CapabilityAvailability { .available }
    func transcribe(_ request: SpeechRecognitionRequest) throws -> SpeechRecognitionSession {
        #expect(request.locale == "auto")
        let pair = InferenceSession<TranscriptionEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        let id = UUID().uuidString
        let emittedPreview = Mutex(false)
        return SpeechRecognitionSession(
            output: pair.session, format: request.format,
            sendAudio: { _ in
                guard
                    emittedPreview.withLock({ emitted in
                        guard !emitted else { return false }
                        emitted = true
                        return true
                    })
                else { return }
                try pair.emitter.yield(
                    TranscriptionEvent(segmentID: id, revision: 2, text: "你好", isFinal: false))
                try pair.emitter.yield(
                    TranscriptionEvent(segmentID: id, revision: 1, text: "旧结果", isFinal: false))
            },
            finishInput: {
                try pair.emitter.yield(
                    TranscriptionEvent(segmentID: id, revision: 3, text: "你好世界", isFinal: true))
                pair.emitter.finish()
            })
    }
}

@Test(.actionCatalog) func livePreviewArrivesBeforeEndpointAndDoesNotTriggerAgent() async throws {
    let manager = AgentManager()
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: FixedTextChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await manager.register(agent)
    try await agent.start()
    let recognition = LiveRecognitionFixture()
    let previews = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(8))
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) {
        previews.continuation.yield($0)
    }
    try await turn.enqueue([.audio([sampleFrame()])])
    var iterator = previews.stream.makeAsyncIterator()
    #expect(await iterator.next() == "你好")
    #expect(await agent.status().processedInputs == 0)
    try await turn.enqueue([.end(.silence)])
    let final = try await turn.finish()
    #expect(final == "你好世界")
    #expect(await iterator.next() == "你好世界")
    #expect(await agent.status().processedInputs == 0)
    await turn.cancel()
    previews.continuation.finish()
    await agent.stop()
}

@Test(.actionCatalog) func cancellingLivePreviewClosesAdmissionAndAllowsNextSession() async throws {
    let recognition = LiveRecognitionFixture()
    let previews = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(8))
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) {
        previews.continuation.yield($0)
    }
    try await turn.enqueue([.audio([sampleFrame()])])
    var iterator = previews.stream.makeAsyncIterator()
    _ = await iterator.next()
    await turn.cancel()
    await #expect(throws: CapabilityError.self) { try await turn.enqueue([.end(.silence)]) }
    let next = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await next.enqueue([.audio([sampleFrame()]), .end(.silence)])
    #expect(try await next.finish() == "你好世界")
    previews.continuation.finish()
}

@Test(.timeLimit(.minutes(1))) func noTranscriptEndpointStaysOffAfterTextArrives() async throws {
    let previews = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(2))
    let turn = SpeechRecognitionTurn(recognition: LiveRecognitionFixture(), sessionID: UUID().uuidString) {
        previews.continuation.yield($0)
    }
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    let frames = try (0..<64).map { sequence in
        try ModelKit.AudioFrame(
            floatSamples: Array(repeating: 0.1, count: 512), format: format,
            sequence: UInt64(sequence), timestamp: Double(sequence) * 0.032)
    }
    try await turn.enqueue([.audio(frames)])
    var preview = previews.stream.makeAsyncIterator()
    #expect(await preview.next() == "你好")
    #expect(await !turn.reachedNoTextEndpoint)
    #expect(try await turn.finish() == "你好世界")
    #expect(await !turn.reachedNoTextEndpoint)
    previews.continuation.finish()
}

private struct BufferedTextRecognition: SpeechRecognitionCapability {
    let sixtyFive = ColdVoiceGate()
    let availability: CapabilityAvailability = .available

    func transcribe(_ request: SpeechRecognitionRequest) throws -> SpeechRecognitionSession {
        let events = InferenceSession<TranscriptionEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        let frames = Mutex(0)
        return SpeechRecognitionSession(
            output: events.session, format: request.format,
            sendAudio: { _ in
                let index = frames.withLock { value in
                    value += 1
                    return value
                }
                switch index {
                case 1:
                    try events.emitter.yield(.init(segmentID: "voice", revision: 1, text: "", isFinal: false))
                case 64:
                    try events.emitter.yield(.init(segmentID: "voice", revision: 2, text: "captured", isFinal: false))
                case 65:
                    try await sixtyFive.wait()
                default:
                    break
                }
            },
            finishInput: {
                try events.emitter.yield(.init(segmentID: "voice", revision: 3, text: "captured", isFinal: true))
                events.emitter.finish()
            })
    }
}

@Test(.timeLimit(.minutes(1))) func noTranscriptEndpointWaitsForBufferedRecognitionText() async throws {
    let model = BufferedTextRecognition()
    let blankPreview = ColdVoiceGate()
    defer {
        blankPreview.open()
        model.sixtyFive.open()
    }
    let turn = SpeechRecognitionTurn(recognition: model, sessionID: "buffered") {
        if $0.isEmpty { try await blankPreview.wait() }
    }
    let format = try ModelKit.AudioFormat(sampleRate: 16_000, channels: 1, encoding: .float32)
    let frames = try (0..<65).map { sequence in
        try ModelKit.AudioFrame(
            floatSamples: Array(repeating: 0.1, count: 512), format: format,
            sequence: UInt64(sequence), timestamp: Double(sequence) * 0.032)
    }
    try await turn.enqueue([.audio(Array(frames.prefix(64))), .audio([frames[64]])])
    var preview = blankPreview.entered.stream.makeAsyncIterator()
    _ = await preview.next()
    var threshold = model.sixtyFive.entered.stream.makeAsyncIterator()
    _ = await threshold.next()
    #expect(await !turn.reachedNoTextEndpoint)
    blankPreview.open()
    model.sixtyFive.open()
    #expect(try await turn.finish() == "captured")
}

@Test(.actionCatalog, arguments: [nil, "", " \n\t", String(repeating: "界", count: 667)])
func textActionsRejectInvalidParametersBeforeSideEffects(_ text: String?) async throws {
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("request"))
    let call = ActionCall(
        actionPath: ActionIdentifier(domain: "Avatar", module: "", function: "print"),
        parameters: text.map { ["text": $0] } ?? [:])
    let invocation = FunctionInvocation(source: .assistant, input: input, call: call)
    await #expect(throws: UIActions.PresentationError.invalidText) {
        try await CaptionControl(
            updates: ClosureAvatarUpdates(onText: { value, _ in await probe.displayed(value)
            })
        ).print(invocation: uiActionInvocation(invocation))
    }
    let speech = AssistantSpeechOutput()
    try await speech.configure(.init(synthesis: SynthesisFixture(probe: probe), store: AudioCache()))
    await #expect(throws: SpeechValidationError.invalidRequest) {
        _ = try await speech.prepare(text: text ?? "", input: input)
    }
    await speech.stop()
    #expect(await probe.displayedText.isEmpty)
}

@Test(.actionCatalog) func textActionsPreserveAcceptedTextAtByteLimit() async throws {
    let text = " " + String(repeating: "界", count: 666) + " "
    #expect(text.utf8.count == 2000)
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("request"))
    let (synth, store, playback, invocation) = try await preparedSpeech(text: text, input: input, probe: probe)
    try await playback.play(invocation) { audio, _ in
        while let frame = try await audio.next() { await probe.played(frame) }
    }
    let call = expectedActionCall(name: "print", parameters: ["text": text])
    let display = FunctionInvocation(source: .assistant, input: input, call: call)
    try await CaptionControl(updates: ClosureAvatarUpdates(onText: { value, _ in await probe.displayed(value) })).print(
        invocation: uiActionInvocation(display))
    #expect(await probe.spokenText == [text])
    #expect(await probe.displayedText == [text])
    #expect(await probe.audio.count == 1)
    await synth.stop()
    await store.shutdown()
}

@Test(.actionCatalog, arguments: [nil, "", "Happy", "unknown", "clear"])
func expressionsRejectInvalidEmotionBeforePresentation(_ emotion: String?) async throws {
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("request"))
    let call = ActionCall(
        actionPath: ActionIdentifier(domain: "Expression", module: "", function: "express"),
        parameters: emotion.map { ["emotion": $0] } ?? [:])
    let invocation = FunctionInvocation(source: .assistant, input: input, call: call)
    await #expect(throws: UIActions.ExpressionError.invalidEmotion) {
        try await ExpressionActionApp(
            presentation: ClosureExpressionPort(onPresent: { value, _ in
                await probe.displayed(value.rawValue)
            })
        ).express(invocation: invocation)
    }
    #expect(await probe.displayedText.isEmpty)
}

@Test(.actionCatalog) func expressionPresentationPropagatesCancellation() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("request"))
    let call = ActionCall(
        actionPath: ActionIdentifier(domain: "Expression", module: "", function: "express"),
        parameters: ["emotion": "happy"])
    let invocation = FunctionInvocation(source: .assistant, input: input, call: call)
    await #expect(throws: CancellationError.self) {
        try await ExpressionActionApp(
            presentation: ClosureExpressionPort(onPresent: { _, _ in throw CancellationError() }, onRestore: { _ in })
        ).express(invocation: invocation)
    }
}

@Test(.actionCatalog, arguments: UIActions.Emotion.allCases)
func expressionPreservesSemanticIdentifier(_ emotion: UIActions.Emotion) async throws {
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("request"))
    let call = expectedActionCall(name: "express", parameters: ["emotion": emotion.rawValue])
    let invocation = FunctionInvocation(source: .assistant, input: input, call: call)
    try await ExpressionActionApp(
        presentation: ClosureExpressionPort(onSet: { value, _ in await probe.displayed(value.rawValue) })
    ).setExpression(invocation: invocation)
    #expect(await probe.displayedText == [emotion.rawValue])
    #expect(await probe.spokenText.isEmpty)
}

struct EndpointVAD: VoiceActivityCapability {
    var voicedWindows = 3
    var leadingQuietWindows = 0
    var repeatsAfterReset = true
    var availability: CapabilityAvailability { .available }
    func detectVoiceActivity(format: ModelKit.AudioFormat) -> any VoiceActivitySession {
        EndpointVADSession(
            voicedWindows: voicedWindows, leadingQuietWindows: leadingQuietWindows, repeatsAfterReset: repeatsAfterReset
        )
    }
}

private actor EndpointVADSession: VoiceActivitySession {
    private var position: Int64 = 0
    private var pending = 0
    private let voicedRange: Range<Int64>
    private let repeatsAfterReset: Bool
    private var hasReset = false

    init(voicedWindows: Int = 3, leadingQuietWindows: Int = 0, repeatsAfterReset: Bool = true) {
        voicedRange = Int64(leadingQuietWindows * 512)..<Int64((leadingQuietWindows + voicedWindows) * 512)
        self.repeatsAfterReset = repeatsAfterReset
    }
    func process(_ frame: ModelKit.AudioFrame) throws -> [VoiceActivityScore] {
        pending += frame.sampleCount
        var scores: [VoiceActivityScore] = []
        while pending >= 512 {
            scores.append(
                try VoiceActivityScore(
                    startSample: position, sampleCount: 512,
                    probability: voicedRange.contains(position) && (!hasReset || repeatsAfterReset) ? 1 : 0))
            position += 512
            pending -= 512
        }
        return scores
    }
    func finish() -> [VoiceActivityScore] { [] }
    func reset() {
        position = 0
        pending = 0
        hasReset = true
    }
    func cancel() {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func nativeSpeechPublishesCaptureAndOnsetSignals() async throws {
    let root = UUID().uuidString
    let captureSession = UUID().uuidString
    let microphone = NativeMicrophoneFixture()
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "hello", includeFinal: true), vad: EndpointVAD(), sessionID: root,
        interactionSessionID: root, residentListening: true, microphoneInput: microphone,
        speechDetection: { (16, 0.5) },
        context: try AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    try await speech.start()
    let probe = PerceptionListeningProbe()
    let pump = Task { for await envelope in speech.outputs { await probe.record(envelope) } }
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: captureSession)
    try await speech.startInput(sessionID: captureSession)
    let origin = ContinuousClock.now
    for sequence: UInt64 in 0..<21 {
        let timestamp = Double(sequence) * 0.064
        try microphone.capture.send(
            MicrophoneFrame(
                samples: [Float](repeating: sequence < 2 ? 0.1 : 0, count: 1024), sampleRate: 16000, sequence: sequence,
                timestamp: timestamp, capturedAt: origin.advanced(by: .seconds(timestamp))))
    }
    for _ in 0..<1000 {
        if await probe.activities.contains(where: { $0.kind == .onsetCleared }) { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    let activities = await probe.activities
    let kinds = activities.map(\.kind)
    let started = try #require(kinds.firstIndex(of: .captureStarted))
    let onset = try #require(kinds.firstIndex(of: .onsetStarted))
    // Three speech windows never reach the sixteen-window onset, so the candidate is published and then cleared.
    let cleared = try #require(kinds.firstIndex(of: .onsetCleared))
    #expect(started < onset && onset < cleared)
    #expect(!kinds.contains(.onsetConfirmed))
    #expect(UUID(uuidString: activities[started].generation) != nil)
    await speech.closeCapture()
    await speech.stop()
    await pump.value
    #expect(await probe.activities.last?.kind == .captureStopped)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func speechPerceptionRoutesOnlyFinalAndRejectsAfterStop() async throws {
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication,
        configurations: AgentConfigurations.all())
    let session = UUID().uuidString
    let manager = AgentManager()
    let assistant = ObservationRecorder(id: "assistant")
    let context = try AgentContextRepository(
        agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString, state: SpeechPerceptionContextState())
    let nodes = SpeechEventNodes()
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "你好", includeFinal: true), vad: EndpointVAD(), sessionID: session,
        speechDetection: { (3, 0.5) }, eventNodes: nodes, context: context)
    let assembly = try BehaviorAssembly(capabilityModules: [SpeechActionApp(events: nodes)])
    let root = try CapabilityModules.tree(for: assembly)
    let partials = try root.listen(Speech.Recognition.Events.partial)
    let results = try root.listen(Speech.Recognition.Events.finalResult)
    let stops = try root.listen(Speech.Recognition.Events.stopped)
    try await manager.register(assistant, sessionID: session)
    await assistant.start()
    try await manager.register(speech, sessionID: session)
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let observed = AsyncStream<AgentInput>.makeStream(bufferingPolicy: .bufferingOldest(8))
    let captions = VoiceProbe()
    let scheduler = ChannelScheduler(registry: try testActionRegistry(handlers: [:]))
    let tools = DirectFixture()
    try await tools.registerCompletion("Avatar.setVoiceState") { invocation in
        try await VoiceIndicator(updates: ClosureAvatarUpdates(onVoiceState: { _, _ in })).setVoiceState(
            invocation: invocation)
    }
    try await tools.registerCompletion("Avatar.finishTranscript") { invocation in
        try await CaptionControl(
            updates: ClosureAvatarUpdates(onFinish: { _ in
                await captions.displayed("sealed")
            })
        ).finishTranscript(invocation: invocation)
    }
    try await tools.registerCompletion("Avatar.setTranscript") { invocation in
        #expect(
            invocation.context.source == AgentID.speechPerception.rawValue && invocation.context.sessionID == session)
        try await CaptionControl(
            updates: ClosureAvatarUpdates(onTranscript: { text, _ in
                await captions.displayed(text)
            })
        ).setTranscript(invocation: invocation)
    }
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: tools, actions: scheduler, policy: policy,
        observedContracts: [PerceptionMessage.speechProtocol],
        observeEvent: { value in observed.continuation.yield(value) }, sink: { _ in })
    // Static consumers bind themselves at assembly; publishing never initializes them.
    _ = try await output.bindOutput(for: assistant)
    try await speech.bind(output.messaging(for: .speechPerception))
    try await speech.start()
    let outputTask = Task {
        for await envelope in fixtureOutputs(speech) { try await output.dispatch(envelope) }
    }
    let speechSamples = [Float](repeating: 0.1, count: 1536)
    let first = try syntheticAudioInput(
        samples: speechSamples.withUnsafeBytes { Data($0) }, sampleRate: 16000, sequence: 0, timestamp: 0)
    let second = try syntheticAudioInput(
        samples: Data(repeating: 0, count: 16 * 512 * 4), sampleRate: 16000,
        sequence: 1, timestamp: 0.096)
    _ = try await processMicrophoneFixture(
        AgentInput(
            id: UUID().uuidString,
            sessionID: session, payload: .audio(first),
            metadata: InputMetadata(
                payload: .audio(first), source: "phone.microphone", rootID: UUID().uuidString)), using: speech)
    _ = try await processMicrophoneFixture(
        AgentInput(
            id: UUID().uuidString,
            sessionID: session, payload: .audio(second),
            metadata: InputMetadata(
                payload: .audio(second), source: "phone.microphone", rootID: UUID().uuidString)), using: speech)
    #expect(try await context.snapshot().state.phase == "speaking")
    let remaining = try syntheticAudioInput(
        samples: Data(repeating: 0, count: 9 * 512 * 4), sampleRate: 16000, sequence: 2, timestamp: 0.608)
    try await processMicrophoneFixture(
        .init(id: UUID().uuidString, sessionID: session, payload: .audio(remaining)), using: speech)
    for _ in 0..<10000 {
        if await assistant.inputs.contains(where: {
            if case .transcript(_, final: true)? = $0.payload.perception { return true }
            return false
        }) {
            break
        }
        try await Task.sleep(for: .milliseconds(1))
    }
    let finals = await assistant.inputs.filter {
        if case .transcript(_, final: true)? = $0.payload.perception { return true }
        return false
    }
    #expect(finals.count == 1)
    #expect(await assistant.inputs.count == 1)
    await input.flushPublications()
    var previews = observed.stream.makeAsyncIterator()
    let preview = try #require(await previews.next())
    #expect(preview.metadata.contract == PerceptionMessage.speechProtocol)
    #expect(preview.metadata.topic == "user.input.speech")
    if let value = finals.first, case .observation(let event) = value.payload {
        #expect(event.perception == .transcript("你好", final: true))
        #expect(value.metadata.topic == "user.input.speech")
        #expect(value.turn?.ordinal == 1)
    } else {
        Issue.record("Missing final observation")
    }
    try await speech.resumeListening()
    await speech.stop()
    try await outputTask.value
    let displayed = await captions.displayedText
    partials.cancel()
    results.cancel()
    stops.cancel()
    var interim = partials.makeAsyncIterator()
    var finalReader = results.makeAsyncIterator()
    var stopReader = stops.makeAsyncIterator()
    let update = try #require(try await interim.next())
    let result = try #require(try await finalReader.next())
    #expect(update.identity == result.identity)
    #expect(update.revision < result.revision)
    #expect(result.text == "你好")
    #expect(result.identity.utteranceID == finals.first?.turn?.id)
    #expect(try await stopReader.next() == result.identity.recognitionID)
    #expect(try await stopReader.next() == nil)
    #expect(try await finalReader.next() == nil)
    #expect(displayed.contains("partial"))
    #expect(Array(displayed.suffix(2)) == ["你好", "sealed"])
    #expect(displayed.first == "")
    await scheduler.shutdown()
    await #expect(throws: HarnessError.notRunning) {
        try await processMicrophoneFixture(
            AgentInput(
                id: UUID().uuidString,
                sessionID: session, payload: .audio(first),
                metadata: InputMetadata(
                    payload: .audio(first), source: "phone.microphone", rootID: UUID().uuidString)), using: speech)
    }
    await manager.stopAll()
}

@Test(.actionCatalog) func speechRejectsGenericAudioIngressWithoutQueuing() async throws {
    let session = UUID().uuidString
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "hello", includeFinal: true), vad: EndpointVAD(), sessionID: session,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString,
            state: SpeechPerceptionContextState()))
    try await speech.start()
    let audio = try syntheticAudioInput(
        samples: Data(repeating: 0, count: 640), sampleRate: 16000,
        sequence: 0, timestamp: 0)
    await #expect(throws: HarnessError.unsupportedInput) {
        try await speech.receive(AgentInput(id: UUID().uuidString, sessionID: session, payload: .audio(audio)))
    }
    #expect(await speech.status().queuedInputs == 0)
    #expect(await speech.status().processedInputs == 0)
    await speech.stop()
}

@Test(.actionCatalog) func transcriptActionAllowsClearAndRejectsInvalidPayloads() async throws {
    let probe = VoiceProbe()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("fixture"))
    let call = ActionCall(
        actionPath: .init(domain: "Avatar", module: "", function: "setTranscript"),
        parameters: ["text": ""])
    let invocation = FunctionInvocation(source: .speechPerception, input: input, call: call)
    try await CaptionControl(
        updates: ClosureAvatarUpdates(onTranscript: { value, _ in
            await probe.displayed(value)
        })
    ).setTranscript(invocation: uiActionInvocation(invocation))
    #expect(await probe.displayedText == [""])
    await #expect(throws: CancellationError.self) {
        try await CaptionControl(
            updates: ClosureAvatarUpdates(onTranscript: { _, _ in
                throw CancellationError()
            })
        ).setTranscript(invocation: uiActionInvocation(invocation))
    }
    for parameters in [[:], ["text": String(repeating: "a", count: 4097)]] {
        let invalid = ActionCall(actionPath: call.actionPath, parameters: parameters)
        await #expect(throws: UIActions.PresentationError.invalidText) {
            try await CaptionControl(
                updates: ClosureAvatarUpdates(onTranscript: { _, _ in
                    Issue.record("Invalid caption reached presentation")
                })
            ).setTranscript(
                invocation: uiActionInvocation(
                    FunctionInvocation(source: .speechPerception, input: input, call: invalid))
            )
        }
    }
}

@Test(.actionCatalog) func conversationPresentationRejectsLateClosedAndRepeatedUpdates() throws {
    let session = UUID().uuidString
    let first = AgentTurn(id: UUID().uuidString, ordinal: 1)
    let second = AgentTurn(id: UUID().uuidString, ordinal: 2)
    func envelope(_ turn: AgentTurn, _ sequence: UInt64, _ source: AgentID) -> ActionExecutionContext {
        OutputEnvelope(
            source: source,
            context: (AgentInput(
                id: UUID().uuidString, sessionID: session, payload: .text("fixture"), turn: turn)).context,
            output: .control("fixture"), sequence: sequence
        ).executionContext
    }
    var state = ConversationPresentation()
    // A preview may beat Assistant's reset without being erased by that reset.
    let accepted1 = state.accept(envelope(first, 1, .speechPerception), update: .transcript)
    #expect(accepted1)
    let accepted2 = state.accept(envelope(first, 1, .assistant), update: .beginReply)
    #expect(accepted2)
    let accepted3 = state.accept(envelope(first, 2, .assistant), update: .beginReply)
    #expect(!accepted3)
    let accepted4 = state.accept(envelope(first, 3, .speechPerception), update: .finishTranscript)
    #expect(accepted4)
    let accepted5 = state.accept(envelope(first, 4, .speechPerception), update: .transcript)
    #expect(!accepted5)
    let accepted6 = state.accept(envelope(first, 3, .assistant), update: .reply)
    #expect(accepted6)
    let accepted7 = state.accept(envelope(first, 2, .assistant), update: .reply)
    #expect(!accepted7)
    let accepted8 = state.accept(envelope(first, 4, .assistant), update: .expression)
    #expect(accepted8)
    let accepted9 = state.accept(envelope(second, 5, .speechPerception), update: .transcript)
    #expect(accepted9)
    let accepted10 = state.accept(envelope(first, 99, .assistant), update: .expression)
    #expect(accepted10)  // Recognition may advance while the current reply remains active.
    let accepted11 = state.accept(envelope(first, 99, .speechPerception), update: .finishTranscript)
    #expect(!accepted11)
    let accepted12 = state.accept(
        envelope(AgentTurn(id: UUID().uuidString, ordinal: 2), 1, .assistant), update: .beginReply)
    #expect(!accepted12)
    let accepted13 = state.accept(envelope(second, 100, .assistant), update: .beginReply)
    #expect(accepted13)
    #expect(!state.transcriptClosed)
    let accepted14 = state.accept(envelope(second, 101, .assistant), update: .reply)
    #expect(accepted14)
    let accepted15 = state.accept(envelope(second, 8, .speechPerception), update: .expression)
    #expect(!accepted15)
}

// The UI must distinguish frequency content, not simply animate any nonzero RMS.
@Test(.actionCatalog) func spectrumSeparatesLowAndHighTonesAcrossSampleRates() {
    for rate in [16000, 24000, 48000] {
        func spectrum(_ frequency: Double, amplitude: Double = 0.1) -> [Float] {
            AudioSpectrum.measure(
                (0..<2048).map { index in
                    Float(amplitude * sin(2 * .pi * frequency * Double(index) / Double(rate)))
                }, sampleRate: rate)
        }
        let bass = spectrum(250)
        let treble = spectrum(4000)
        let bassPeak = bass.indices.max { bass[$0] < bass[$1] } ?? 0
        let treblePeak = treble.indices.max { treble[$0] < treble[$1] } ?? 0
        #expect((6...9).contains(bassPeak))
        #expect((26...28).contains(treblePeak))
        #expect(bass[bassPeak] > bass[treblePeak] + 0.5)
        #expect(treble[treblePeak] > treble[bassPeak] + 0.5)
        #expect(spectrum(250, amplitude: 0.01)[bassPeak] < bass[bassPeak] - 0.25)
    }
}

@Test(.actionCatalog) func spectrumSilenceDCAndInvalidPCMDoNotInventEnergy() {
    #expect(AudioSpectrum.measure([Float](), sampleRate: 48000) == AudioSpectrum.silence)
    #expect(AudioSpectrum.measure([Float](repeating: 0, count: 8192), sampleRate: 48000) == AudioSpectrum.silence)
    #expect(AudioSpectrum.measure([Float](repeating: 0.2, count: 2048), sampleRate: 48000) == AudioSpectrum.silence)
    #expect(AudioSpectrum.measure([Float.nan, .infinity], sampleRate: 48000) == AudioSpectrum.silence)
    #expect(AudioSpectrum.measure([1], sampleRate: 0) == AudioSpectrum.silence)
}

@Test(.actionCatalog) func spectrumUsesLatestBoundedWindowAndIsDeterministic() {
    let signal = (0..<2048).map { Float(0.1 * sin(2 * Double.pi * 1000 * Double($0) / 16000)) }
    let expected = AudioSpectrum.measure(signal, sampleRate: 16000)
    let prefixed = [Float](repeating: 1, count: 20000) + signal
    #expect(AudioSpectrum.measure(prefixed, sampleRate: 16000) == expected)
    #expect(AudioSpectrum.measure(signal, sampleRate: 16000) == expected)
    #expect(expected.count == 32)
    #expect(expected.allSatisfy { $0.isFinite && (0...1).contains($0) })
}

@Test(.actionCatalog) func spectrumReleaseSettlesWithoutOscillation() {
    let target = [Float](repeating: 0.8, count: 32)
    var levels = AudioSpectrum.smooth(target, previous: AudioSpectrum.silence)
    #expect(levels[0] > 0.6)
    for _ in 0..<24 {
        let next = AudioSpectrum.smooth(AudioSpectrum.silence, previous: levels)
        #expect(zip(next, levels).allSatisfy { $0 <= $1 })
        levels = next
    }
    #expect(levels == AudioSpectrum.silence)
}

@Test(.actionCatalog) func speechTranscriptAccumulatorRetainsOrderAndSealsFinalSegments() throws {
    var transcript = TranscriptAccumulator(prefix: "前段")
    let first = UUID().uuidString
    let second = UUID().uuidString
    #expect(
        try transcript.accept(TranscriptionEvent(segmentID: first, revision: 2, text: "新", isFinal: false))
            == "前段 新")
    #expect(
        try transcript.accept(TranscriptionEvent(segmentID: first, revision: 1, text: "旧", isFinal: false))
            == nil)
    #expect(
        try transcript.accept(TranscriptionEvent(segmentID: second, revision: 0, text: "后", isFinal: true))
            == "前段 新 后")
    #expect(transcript.finalText == "后")
    #expect(
        try transcript.accept(TranscriptionEvent(segmentID: first, revision: 3, text: "完成", isFinal: true))
            == "前段 完成 后"
    )
    #expect(
        try transcript.accept(TranscriptionEvent(segmentID: first, revision: 4, text: "迟到", isFinal: true))
            == nil)
    #expect(transcript.finalText == "完成 后")
}

@Test(.actionCatalog) func speechTranscriptAccumulatorRejectsOversizeWithoutRetainingRevision() throws {
    var transcript = TranscriptAccumulator(prefix: String(repeating: "x", count: 65530))
    let segment = UUID().uuidString
    #expect(throws: CapabilityError.self) {
        try transcript.accept(
            TranscriptionEvent(segmentID: segment, revision: 9, text: "overflow", isFinal: true))
    }
    #expect(
        try transcript.accept(TranscriptionEvent(segmentID: segment, revision: 1, text: "ok", isFinal: true))
            != nil)
    #expect(transcript.finalText == "ok")
}

@Test(.actionCatalog) func speechBoundaryPaddingUsesSampleBudgetForVariableWindows() throws {
    var policy = SpeechBoundaryPolicy()
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    var position = 0
    func frame(_ samples: Int) throws -> ModelKit.AudioFrame {
        defer { position += samples }
        return try ModelKit.AudioFrame(
            data: Data(repeating: 0, count: samples * 4), format: format,
            sequence: UInt64(position), timestamp: Double(position) / 16000)
    }
    _ = policy.consume(try frame(1536), level: -20, probability: 1, threshold: 0.5, onsetWindows: 3)
    for _ in 0..<25 {
        _ = policy.consume(try frame(1024), level: -120, probability: 0, threshold: 0.5, onsetWindows: 3)
    }
    let padding = policy.streamEvents.reduce(0) { total, event in
        if case .audio(let frames) = event { return total + frames.reduce(0) { $0 + $1.sampleCount } }
        return total
    }
    #expect(padding == 3072)
    #expect(!policy.isSpeaking)
    #expect(
        policy.streamEvents.contains {
            if case .end(.silence) = $0 { return true }
            return false
        })
}

@Test func speechVADReportsCandidateAndWindowOffsetAcrossPartialFrames() async throws {
    let segmenter = VoiceActivitySegmenter(session: EndpointVADSession())
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    func frame(_ sequence: UInt64, _ count: Int) throws -> ModelKit.AudioFrame {
        try .init(
            floatSamples: Array(repeating: 0.1, count: count), format: format,
            sequence: sequence, timestamp: Double(sequence) / 16000)
    }
    let partial = try await segmenter.process(frame(0, 256), threshold: 0.5, onsetWindows: 3)
    #expect(partial.windows.isEmpty)
    let first = try await segmenter.process(frame(256, 256), threshold: 0.5, onsetWindows: 3)
    #expect(first.windows.count == 1)
    #expect(first.windows.first?.offset == -256)
    #expect(first.windows.first?.sampleCount == 512)
    #expect(first.windows.first?.onsetCandidate == true)
    _ = try await segmenter.process(frame(512, 512), threshold: 0.5, onsetWindows: 3)
    let onset = try await segmenter.process(frame(1024, 512), threshold: 0.5, onsetWindows: 3)
    #expect(onset.isSpeaking)
    #expect(onset.windows.first?.onsetCandidate == false)
    await segmenter.cancel()
}

private actor SpeechEndpointProbe: SpeechEndpointCapability {
    let availability: CapabilityAvailability = .available
    private let outcomes: [Result<Float?, CapabilityError>]
    private(set) var inputs: [[Float]] = []

    init(_ outcomes: [Result<Float?, CapabilityError>]) { self.outcomes = outcomes }

    func completionProbability(for samples: [Float]) throws -> Float? {
        inputs.append(samples)
        return try outcomes[min(inputs.count - 1, outcomes.count - 1)].get()
    }
}

private actor EndpointPCMVoiceActivity: VoiceActivitySession, VoiceActivityCapability {
    let availability: CapabilityAvailability = .available
    func detectVoiceActivity(format: ModelKit.AudioFormat) -> any VoiceActivitySession { self }
    private var position: Int64 = 0

    func process(_ frame: ModelKit.AudioFrame) throws -> [VoiceActivityScore] {
        let start = position
        position += Int64(frame.sampleCount)
        return [
            try VoiceActivityScore(
                startSample: start, sampleCount: frame.sampleCount,
                probability: (frame.floatSamples.first ?? 0) > 0 ? 1 : 0)
        ]
    }
    func finish() -> [VoiceActivityScore] { [] }
    func reset() { position = 0 }
    func cancel() {}
}

private func submitEndpointWindow(
    _ segmenter: VoiceActivitySegmenter, _ index: Int, sample: Float, playing: Bool = false
) async throws -> VoiceSegmentation {
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    let frame = try ModelKit.AudioFrame(
        floatSamples: Array(repeating: sample, count: 512), format: format,
        sequence: UInt64(index), timestamp: Double(index) * 0.032)
    return try await segmenter.process(frame, onsetWindows: 1, playing: playing)
}

private func endedAtSilence(_ result: VoiceSegmentation) -> Bool {
    result.streamEvents.contains {
        if case .end(.silence) = $0 { return true }
        return false
    }
}

@Test func speechLevelGateLearnsIdleNoiseAndFreezesDuringPlayback() async throws {
    let segmenter = VoiceActivitySegmenter(session: EndpointPCMVoiceActivity())
    let background = -pow(Float(10), -40 / 20)
    let weakSpeechScore = pow(Float(10), -39 / 20)
    let loudSpeech = pow(Float(10), -24 / 20)
    let lowSignal = try await submitEndpointWindow(segmenter, 0, sample: 0.0001)
    #expect(!lowSignal.isSpeaking && lowSignal.streamEvents.isEmpty)

    for index in 1...100 {
        _ = try await submitEndpointWindow(segmenter, index, sample: background, playing: true)
    }
    let frozen = try await submitEndpointWindow(segmenter, 101, sample: background, playing: true)
    #expect(frozen.levelGates.noiseFloor == lowSignal.levelGates.noiseFloor)
    for index in 102...230 {
        _ = try await submitEndpointWindow(segmenter, index, sample: background)
    }
    let distant = try await submitEndpointWindow(segmenter, 231, sample: weakSpeechScore)
    #expect(!distant.isSpeaking && distant.streamEvents.isEmpty)
    #expect(distant.levelGates.noiseFloor > -42)
    let nearby = try await submitEndpointWindow(segmenter, 232, sample: loudSpeech)
    #expect(nearby.isSpeaking)
    let weakerTail = try await submitEndpointWindow(segmenter, 233, sample: weakSpeechScore)
    #expect(weakerTail.isSpeaking && !weakerTail.streamEvents.isEmpty)
    await segmenter.cancel()
}

@Test(arguments: [(true, false), (false, false), (true, true)])
func speechLevelGateLearnsOnlyFromAcceptedNonoverlappingTurns(accepted: Bool, playing: Bool) async throws {
    let segmenter = VoiceActivitySegmenter(session: EndpointPCMVoiceActivity())
    let nearby = pow(Float(10), -24 / 20)
    let quieter = pow(Float(10), -49 / 20)
    for index in 0..<12 {
        _ = try await submitEndpointWindow(segmenter, index, sample: nearby, playing: playing)
    }
    for index in 12..<36 { _ = try await submitEndpointWindow(segmenter, index, sample: 0) }
    let endpoint = try await submitEndpointWindow(segmenter, 36, sample: 0)
    #expect(endedAtSilence(endpoint))
    try await segmenter.reset(requireFreshOnset: false, acceptedTranscript: accepted)

    let learned = accepted && !playing
    let next = try await submitEndpointWindow(segmenter, 0, sample: quieter)
    #expect(next.isSpeaking == !learned)
    if learned {
        let resumed = try await submitEndpointWindow(segmenter, 1, sample: nearby)
        #expect(resumed.isSpeaking)
        let quietTail = try await submitEndpointWindow(segmenter, 2, sample: quieter)
        #expect(quietTail.isSpeaking && !quietTail.streamEvents.isEmpty)
        for index in 3..<27 {
            let belowGate = try await submitEndpointWindow(segmenter, index, sample: 0.0003)
            #expect(belowGate.isSpeaking)
        }
        let noiseEndpoint = try await submitEndpointWindow(segmenter, 27, sample: 0.0003)
        #expect(endedAtSilence(noiseEndpoint))
        try await segmenter.reset()
        await segmenter.resetLevelCalibration()
        let newRoute = try await submitEndpointWindow(segmenter, 0, sample: quieter)
        #expect(newRoute.isSpeaking)
    }
    await segmenter.cancel()
}

@Test func smartTurnPreservesOneTurnThroughAnUnfinishedPause() async throws {
    let endpoint = SpeechEndpointProbe([.success(0.5), .success(0.8)])
    let segmenter = VoiceActivitySegmenter(session: EndpointPCMVoiceActivity(), endpointConfirmation: endpoint)
    _ = try await submitEndpointWindow(segmenter, 0, sample: 0.1)
    for index in 1...30 {
        let pause = try await submitEndpointWindow(segmenter, index, sample: 0)
        #expect(pause.isSpeaking && !endedAtSilence(pause))
    }
    #expect(await endpoint.inputs.map(\.count) == [26 * 512])
    let resumed = try await submitEndpointWindow(segmenter, 31, sample: 0.2)
    guard case .audio(let frames)? = resumed.streamEvents.first else {
        Issue.record("Resuming speech did not release held audio")
        return
    }
    #expect(frames.map(\.sampleCount).reduce(0, +) == 31 * 512)
    for index in 32..<56 { _ = try await submitEndpointWindow(segmenter, index, sample: 0) }
    let completed = try await submitEndpointWindow(segmenter, 56, sample: 0)
    #expect(endedAtSilence(completed) && !completed.isSpeaking)
    let inputs = await endpoint.inputs
    #expect(inputs.count == 2)
    #expect(inputs.last?.first == 0.1)
    #expect(inputs.last?.contains(0.2) == true)
    await segmenter.cancel()
}

@Test func smartTurnBoundsAnUnfinishedSilenceWithoutRepeatedInference() async throws {
    let endpoint = SpeechEndpointProbe([.success(0.1)])
    let segmenter = VoiceActivitySegmenter(session: EndpointPCMVoiceActivity(), endpointConfirmation: endpoint)
    _ = try await submitEndpointWindow(segmenter, 0, sample: 0.1)
    for index in 1...62 {
        #expect(try await submitEndpointWindow(segmenter, index, sample: 0).isSpeaking)
    }
    let completed = try await submitEndpointWindow(segmenter, 63, sample: 0)
    #expect(endedAtSilence(completed) && !completed.isSpeaking)
    #expect(await endpoint.inputs.count == 1)
    await segmenter.cancel()
}

@Test(arguments: [false, true])
func smartTurnUsesVADEndpointIfPredictionIsUnavailableOrFails(failure: Bool) async throws {
    let outcome: Result<Float?, CapabilityError> = failure ? .failure(.sessionClosed) : .success(nil)
    let endpoint = SpeechEndpointProbe([outcome])
    let segmenter = VoiceActivitySegmenter(session: EndpointPCMVoiceActivity(), endpointConfirmation: endpoint)
    _ = try await submitEndpointWindow(segmenter, 0, sample: 0.1)
    for index in 1..<25 { _ = try await submitEndpointWindow(segmenter, index, sample: 0) }
    let completed = try await submitEndpointWindow(segmenter, 25, sample: 0)
    #expect(endedAtSilence(completed) && !completed.isSpeaking)
    #expect(await endpoint.inputs.count == 1)
    await segmenter.cancel()
}

@Test func smartTurnUsesOnlyTheLatestEightSeconds() async throws {
    let endpoint = SpeechEndpointProbe([.success(0.8)])
    let segmenter = VoiceActivitySegmenter(session: EndpointPCMVoiceActivity(), endpointConfirmation: endpoint)
    _ = try await submitEndpointWindow(segmenter, 0, sample: 0.1)
    for index in 1...249 { _ = try await submitEndpointWindow(segmenter, index, sample: 0.2) }
    for index in 250...274 { _ = try await submitEndpointWindow(segmenter, index, sample: 0) }
    let inputs = await endpoint.inputs
    #expect(inputs.count == 1)
    #expect(inputs.first?.count == 128_000)
    #expect(inputs.first?.first == 0.2)
    #expect(inputs.first?.last == 0)
    await segmenter.cancel()
}

@Test(arguments: [false, true])
func speechBoundaryUsesCurrentEndpointDuringSilence(initiallyShort: Bool) throws {
    var policy = SpeechBoundaryPolicy()
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    let frame = try ModelKit.AudioFrame(
        data: Data(repeating: 0, count: 512 * 4), format: format, sequence: 0, timestamp: 0)

    for _ in 0..<3 {
        _ = policy.consume(
            frame, level: -20, probability: 1, threshold: 0.5, onsetWindows: 3, useShortEndpoint: initiallyShort)
    }
    for _ in 0..<15 {
        #expect(
            policy.consume(
                frame, level: -120, probability: 0, threshold: 0.5, onsetWindows: 3, useShortEndpoint: initiallyShort)
                == nil)
    }
    let afterChange = policy.consume(
        frame, level: -120, probability: 0, threshold: 0.5, onsetWindows: 3, useShortEndpoint: !initiallyShort)
    if initiallyShort {
        #expect(afterChange == nil)
        for _ in 0..<8 {
            #expect(policy.consume(frame, level: -120, probability: 0, threshold: 0.5, onsetWindows: 3) == nil)
        }
        #expect(policy.consume(frame, level: -120, probability: 0, threshold: 0.5, onsetWindows: 3) == .silence)
    } else {
        #expect(afterChange == .silence)
    }
    #expect(!policy.isSpeaking)
}

private actor NativeRateVADProbe: VoiceActivityCapability, VoiceActivitySession {
    nonisolated let availability: CapabilityAvailability = .available
    private(set) var requestedRate: Int?
    private(set) var receivedRate: Int?
    private(set) var receivedSamples = 0
    func detectVoiceActivity(format: ModelKit.AudioFormat) -> any VoiceActivitySession {
        requestedRate = format.sampleRate
        return self
    }
    func process(_ frame: ModelKit.AudioFrame) -> [VoiceActivityScore] {
        receivedRate = frame.format.sampleRate
        receivedSamples += frame.sampleCount
        return []
    }
    func finish() -> [VoiceActivityScore] { [] }
    func reset() {}
    func cancel() {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func speechPerceptionPreparesNativeRateTransportForItsModel()
    async throws
{
    let probe = NativeRateVADProbe()
    let session = UUID().uuidString
    let agent = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "", includeFinal: false), vad: probe, sessionID: session,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
            state: SpeechPerceptionContextState())
    )
    try await agent.bind(AgentMessaging { _, _, _ in DeliveryReport() })
    try await agent.start()
    let samples = [Float](repeating: 0.1, count: 8192)
    let audio = try syntheticAudioInput(
        samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 48000, sequence: 0, timestamp: 0)
    try await processMicrophoneFixture(
        AgentInput(id: UUID().uuidString, sessionID: session, payload: .audio(audio)), using: agent)
    for _ in 0..<1000 {
        if await probe.receivedSamples > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    #expect(await probe.requestedRate == 16000)
    #expect(await probe.receivedRate == 16000)
    let receivedSamples = await probe.receivedSamples
    #expect(receivedSamples > 0 && receivedSamples < 8192)
    #expect(await agent.status().lifecycle == .running)
    await agent.stop()
}

private actor FailOnceRecognition: SpeechRecognitionCapability {
    var availability: CapabilityAvailability { .available }
    private var attempts = 0
    let failsAtFinish: Bool
    init(failsAtFinish: Bool) { self.failsAtFinish = failsAtFinish }
    func transcribe(_ request: SpeechRecognitionRequest) async throws -> SpeechRecognitionSession {
        attempts += 1
        if attempts == 1 {
            if !failsAtFinish { throw CapabilityError.unavailable("synthetic ASR failure") }
            let pair = InferenceSession<TranscriptionEvent>.make(
                context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
            return SpeechRecognitionSession(
                output: pair.session, format: request.format, sendAudio: { _ in },
                finishInput: {
                    pair.emitter.fail(
                        NSError(
                            domain: "SFSpeechErrorDomain", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "RecogRejected"]))
                })
        }
        return try await RecognitionFixture(text: "recovered", includeFinal: true).transcribe(request)
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func speechRecognitionFailureReportsAndNextUtteranceStillPublishes(failsAtFinish: Bool) async throws {
    // A capability failure is an error; a rejected utterance (failsAtFinish) is a "say it again" notice.
    let session = UUID().uuidString
    let context = try AgentContextRepository(
        agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
        state: SpeechPerceptionContextState())
    let agent = try SpeechPerceptionAgent(
        recognition: FailOnceRecognition(failsAtFinish: failsAtFinish), vad: EndpointVAD(), sessionID: session,
        speechDetection: { (3, 0.5) },
        context: context)
    let observed = Mutex((displays: [String](), sealed: 0, notices: [String](), expressions: [String](), finals: 0))
    let events = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(16))
    try await agent.bind(
        AgentMessaging { message, _, _ in
            if case .transcript(let text, true)? = message.perception { events.continuation.yield(text) }
            if let recognition = message.content(as: SpeechRecognition.self), recognition.kind == .final,
                recognition.text.isEmpty
            {
                observed.withLock { $0.finals += 1 }
                if recognition.failure != nil { events.continuation.yield("failedFinal") }
            }
            return DeliveryReport()
        })
    try await agent.start()
    let pump = Task {
        var failed = false
        for await envelope in fixtureOutputs(agent) {
            if case .control(let message) = envelope.output, message.hasPrefix("agent.error:") {
                failed = true
                events.continuation.yield("error")
            }
            if case .nodeRequest(let call) = envelope.output {
                if call.path == "Avatar.finishTranscript" { observed.withLock { $0.sealed += 1 } }
                if call.path == "UI.Toast.show", let text = call.arguments["text"] {
                    observed.withLock { $0.notices.append(text) }
                    failed = true
                    events.continuation.yield("notice")
                }
                if call.path == "Expression.express", let emotion = call.arguments["emotion"] {
                    observed.withLock { $0.expressions.append(emotion) }
                }
                if call.path == "Avatar.setVoiceState", let state = call.arguments["state"] {
                    observed.withLock { $0.displays.append(state) }
                    if failed && state == "listening" {
                        failed = false
                        events.continuation.yield("listening")
                    }
                }
            }
        }
    }
    var values = events.stream.makeAsyncIterator()
    var sequence: UInt64 = 0
    func frame(_ speaking: Bool) throws -> AgentInput {
        defer { sequence += 1 }
        let samples = [Float](repeating: speaking ? 0.1 : 0, count: speaking ? 1536 : 12800)
        return AgentInput(
            id: UUID().uuidString,
            sessionID: session,
            payload: .audio(
                try syntheticAudioInput(
                    samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 16000,
                    sequence: sequence, timestamp: Double(sequence))))
    }
    try await processMicrophoneFixture(frame(true), using: agent)
    try await processMicrophoneFixture(frame(false), using: agent)
    if failsAtFinish {
        #expect(await values.next() == "notice")
        #expect(observed.withLock { $0.notices } == [try AgentPrompts.text("SpeechPerception/Notices", "unclear")])
        #expect(observed.withLock { $0.expressions } == ["confused"])
    } else {
        #expect(await values.next() == "failedFinal")
        #expect(await values.next() == "error")
        #expect(observed.withLock { $0.notices.isEmpty && $0.expressions.isEmpty })
    }
    #expect(await values.next() == "listening")
    #expect(observed.withLock { $0.finals } == 1)
    #expect(try await context.snapshot().state.phase == "listening")
    #expect(observed.withLock { $0.sealed } == 1)
    #expect(observed.withLock { $0.displays.last } == "listening")
    if failsAtFinish { #expect(observed.withLock { $0.displays.contains("processing") }) }
    #expect(await agent.status().lifecycle == .running)
    try await processMicrophoneFixture(frame(true), using: agent)
    try await processMicrophoneFixture(frame(false), using: agent)
    #expect(await values.next() == "recovered")
    try await processMicrophoneFixture(frame(true), using: agent)
    #expect(await agent.status().lifecycle == .running)
    await agent.stop()
    await pump.value
}

@Test(.actionCatalog) func speechListeningResumesAfterPauseBeforeAnyCaptureFrame() async throws {
    let session = UUID().uuidString
    let agent = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "", includeFinal: false),
        vad: NativeRateVADProbe(), sessionID: session,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
            state: SpeechPerceptionContextState())
    )
    try await agent.start()
    try await agent.pauseAudioAdmission()
    try await agent.resumeListening()
    let samples = [Float](repeating: 0, count: 1024)
    try await processMicrophoneFixture(
        AgentInput(
            id: UUID().uuidString,
            sessionID: session,
            payload: .audio(
                try syntheticAudioInput(
                    samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 16000,
                    sequence: 0, timestamp: 0))), using: agent)
    #expect(await agent.status().lifecycle == .running)
    await agent.stop()
}

private actor PerceptionListeningProbe {
    struct Value: Sendable {
        let context: ProcessingContext
        let intent: String
        let ticket: UUID
    }
    var values: [Value] = []
    var finalRoots: [String] = []
    var activities: [SpeechActivity] = []
    func record(_ envelope: OutputEnvelope) {
        if case .communication(let action) = envelope.output,
            let activity = action.message.content(as: SpeechActivity.self)
        {
            activities.append(activity)
        }
        if case .communication(let action) = envelope.output,
            case .transcript(_, true)? = action.message.perception
        {
            finalRoots.append(envelope.inputMetadata.rootID)
        }
        guard case .nodeRequest(let call) = envelope.output,
            call.path == "Speech.update",
            let intent = call.arguments["intent"], let ticket = call.arguments["ticket"].flatMap(UUID.init(uuidString:))
        else { return }
        values.append(Value(context: envelope.context, intent: intent, ticket: ticket))
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func speechOwnsConsentAcrossCaptureEpochs() async throws {
    let session = UUID().uuidString
    let agent = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "", includeFinal: false), vad: NativeRateVADProbe(),
        sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
            state: SpeechPerceptionContextState())
    )
    try await agent.start()
    let probe = PerceptionListeningProbe()
    let pump = Task { for await output in agent.outputs { await probe.record(output) } }
    let ticket = try #require(await agent.actions.listeningTicket)
    let first = try await agent.commitTestListening(nil, ticket: ticket)
    try await agent.openCapture(sessionID: UUID().uuidString)
    let second = try await agent.commitTestListening(nil, ticket: ticket)
    await agent.closeCapture()
    #expect(await agent.status().lifecycle == .running)
    let third = try await agent.commitTestListening(nil, ticket: ticket)
    try await agent.openCapture(sessionID: UUID().uuidString)
    await agent.stop()
    await pump.value
    #expect([first, second, third].map(\.enabled) == [true, false, true])
    #expect([first, second, third].map(\.revision) == [1, 2, 3])
    #expect(await probe.values.isEmpty)
}

@Test(.actionCatalog) func speechPerceptionRejectsForgedListeningAndCrossSessionControl() async throws {
    let session = UUID().uuidString
    let agent = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "", includeFinal: false), vad: NativeRateVADProbe(),
        sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
            state: SpeechPerceptionContextState())
    )
    try await agent.start()
    await #expect(throws: CommunicationError.scopeClosed) {
        try await agent.receive(ListeningIntent().input(sessionID: UUID().uuidString))
    }
    let payload = try ListeningIntent().input(sessionID: session).payload
    let forged = AgentInput(
        id: "forged", sessionID: session, payload: payload,
        metadata: .init(payload: payload, source: "assistant", origin: .agent, rootID: "forged"))
    await #expect(throws: CommunicationError.unauthorized) { try await agent.receive(forged) }
    await #expect(throws: HarnessError.notRunning) {
        try await agent.openCapture(sessionID: UUID().uuidString)
    }
    await agent.stop()
}

@Test(.actionCatalog) func nativeCaptureTerminationCannotDisableNewerListeningConsent() async throws {
    let session = UUID().uuidString
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "", includeFinal: false), vad: NativeRateVADProbe(),
        sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
            state: SpeechPerceptionContextState())
    )
    try await speech.start()
    let probe = PerceptionListeningProbe()
    let pump = Task { for await envelope in speech.outputs { await probe.record(envelope) } }
    let gesture = ProcessingContext(
        requestID: "gesture", sessionID: session, generation: "ui-generation", rootID: "ui-root")
    try await speech.receive(gesture.input(ListeningIntent().input(sessionID: session).payload))
    await #expect(throws: HarnessError.notRunning) {
        try await speech.openCapture(sessionID: UUID().uuidString)
    }
    let ticket = try #require(await speech.actions.listeningTicket)
    try await speech.commitTestListening(nil, ticket: ticket)
    await speech.revokeTestListening()
    let current = try await speech.commitTestListening(true)
    #expect(current.revision == 3)
    await #expect(throws: ActionHostError.scopeClosed) {
        try await speech.commitTestListening(false, ticket: ticket)
    }
    try await speech.openCapture(sessionID: UUID().uuidString)
    await speech.stop()
    await pump.value
    let values = await probe.values
    try #require(values.count == 1)
    #expect(values[0].intent == "toggle" && values[0].ticket == ticket)
    let update = values[0].context
    #expect(update.requestID != gesture.requestID)
    #expect(update.sessionID == session)
    #expect(update.source == AgentID.speechPerception.rawValue)
    #expect(update.parentID == gesture.requestID)
    #expect(update.rootID == gesture.rootID)
    #expect(update.generation == gesture.generation)
    #expect(update.provenance == nil)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func completedASRContinuesWithoutAcknowledgmentAndPlaybackUsesRouteCapability(fullDuplex: Bool) async throws {
    let session = UUID().uuidString
    let epoch = UUID().uuidString
    let origin = ContinuousClock.now
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "你好", includeFinal: true), vad: EndpointVAD(),
        sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    try await speech.start()
    let probe = PerceptionListeningProbe()
    let pump = Task { for await envelope in speech.outputs { await probe.record(envelope) } }
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: epoch)
    await speech.setCaptureDuplex(fullDuplex)

    func frame(_ speaking: Bool, sequence: UInt64) throws -> AgentInput {
        let samples = [Float](repeating: speaking ? 0.1 : 0, count: speaking ? 1536 : 12800)
        let timestamp = Double(sequence / 2) * 1.2 + (speaking ? 0 : 0.096)
        return AgentInput(
            id: UUID().uuidString, sessionID: epoch,
            payload: .audio(
                try syntheticAudioInput(
                    samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 16000,
                    sequence: sequence, timestamp: timestamp, capturedAt: origin + .seconds(timestamp))))
    }
    try await processMicrophoneFixture(frame(true, sequence: 0), using: speech)
    #expect(await speech.acquirePlaybackAdmission() == fullDuplex)
    try await processMicrophoneFixture(frame(false, sequence: 1), using: speech)
    #expect(try await speech.admitsMicrophone(sessionID: epoch))
    #expect(await speech.acquirePlaybackAdmission())
    #expect(try await speech.admitsMicrophone(sessionID: epoch) == fullDuplex)
    if !fullDuplex {
        let capturedDuringPlayback = ContinuousClock.now
        await #expect(throws: CapabilityError.inputBusy) {
            try await processMicrophoneFixture(frame(true, sequence: 2), using: speech)
        }
        try await speech.resumeListening()
        #expect(try await !speech.admitsMicrophone(sessionID: epoch, capturedAt: capturedDuringPlayback))
        #expect(try await speech.admitsMicrophone(sessionID: epoch, capturedAt: .now))
    }
    // PCM timestamps stay contiguous within each utterance, including delayed prepared slices.
    try await processMicrophoneFixture(frame(true, sequence: 2), using: speech)
    try await processMicrophoneFixture(frame(false, sequence: 3), using: speech)
    try await speech.commitTestListening(false)
    try await speech.resumeListening()
    #expect(try await !speech.admitsMicrophone(sessionID: epoch))
    await speech.stop()
    await pump.value
    #expect(await probe.finalRoots.count == 2)
    #expect(await probe.values.isEmpty)
}

/// Controlled cold resources: no model weights, native microphone or timing assumptions.
private struct ColdVoiceGate: Sendable {
    let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    func wait() async throws {
        entered.continuation.yield(())
        for await _ in release.stream { break }
        try Task.checkCancellation()
    }
    func open() { release.continuation.yield(()) }
}

private actor ColdVoiceRecognition: SpeechRecognitionCapability {
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let gate = ColdVoiceGate()
    private(set) var received = Data()
    private let emitsPreview: Bool
    init(emitsPreview: Bool = false) { self.emitsPreview = emitsPreview }

    func transcribe(_ request: SpeechRecognitionRequest) async throws -> SpeechRecognitionSession {
        try await gate.wait()
        let pair = InferenceSession<TranscriptionEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        return SpeechRecognitionSession(
            output: pair.session, format: request.format,
            sendAudio: { [self, emitsPreview] frame in
                if await append(frame.data), emitsPreview {
                    try pair.emitter.yield(
                        TranscriptionEvent(segmentID: "cold", revision: 0, text: "cold", isFinal: false))
                }
            },
            finishInput: {
                try pair.emitter.yield(
                    TranscriptionEvent(segmentID: "cold", revision: 1, text: "cold-start", isFinal: true))
                pair.emitter.finish()
            })
    }
    private func append(_ data: Data) -> Bool {
        let isFirst = received.isEmpty
        received.append(data)
        return isFirst
    }
}

private actor ColdVoiceActivity: VoiceActivityCapability, VoiceActivitySession {
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let gate = ColdVoiceGate()
    nonisolated let caughtUp = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private var position: Int64 = 0
    private var pending = Data()
    func detectVoiceActivity(format: ModelKit.AudioFormat) async throws -> any VoiceActivitySession {
        try await gate.wait()
        return self
    }
    func process(_ frame: ModelKit.AudioFrame) throws -> [VoiceActivityScore] {
        let windowBytes = 512 * MemoryLayout<Float>.size
        pending.append(frame.data)
        var scores: [VoiceActivityScore] = []
        var offset = 0
        while pending.count - offset >= windowBytes {
            let probability: Float = pending.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: offset, as: Float.self) > 0 ? 1 : 0
            }
            scores.append(try VoiceActivityScore(startSample: position, sampleCount: 512, probability: probability))
            offset += windowBytes
            position += 512
        }
        pending.removeFirst(offset)
        if position == 128_000 { caughtUp.continuation.yield(()) }
        return scores
    }
    func finish() -> [VoiceActivityScore] { [] }
    func reset() {
        position = 0
        pending.removeAll()
    }
    func cancel() {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func revokingListeningWhileASRIsBlockedDiscardsItsFinalAfterReopening() async throws {
    let session = UUID().uuidString
    let epoch = UUID().uuidString
    let recognition = ColdVoiceRecognition()
    let speech = try SpeechPerceptionAgent(
        recognition: recognition, vad: EndpointVAD(), sessionID: session, interactionSessionID: session,
        residentListening: true, speechDetection: { (3, 0.5) },
        context: AgentContextRepository(agent: .speechPerception, scope: session, state: SpeechPerceptionContextState())
    )
    try await speech.start()
    let probe = PerceptionListeningProbe()
    let pump = Task { for await envelope in speech.outputs { await probe.record(envelope) } }
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: epoch)
    func packet(_ value: Float, count: Int, sequence: UInt64, timestamp: Double) throws -> AgentInput {
        let samples = Array(repeating: value, count: count)
        return AgentInput(
            id: UUID().uuidString, sessionID: epoch,
            payload: .audio(
                try syntheticAudioInput(
                    samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 16000, sequence: sequence,
                    timestamp: timestamp)))
    }
    try await processMicrophoneFixture(packet(0.1, count: 1536, sequence: 0, timestamp: 0), using: speech)
    var entered = recognition.gate.entered.stream.makeAsyncIterator()
    await entered.next()
    let silence = try packet(0, count: 12800, sequence: 1, timestamp: 0.096)
    let finish = Task { try await processMicrophoneFixture(silence, using: speech) }
    for _ in 0..<1000 where await speech.phase != .processing { try await Task.sleep(for: .milliseconds(2)) }
    let processing = await speech.phase
    await speech.revokeTestListening()
    try await speech.commitTestListening(true)
    recognition.gate.open()
    try await finish.value
    await speech.stop()
    await pump.value
    #expect(processing == .processing)
    #expect(await probe.finalRoots.isEmpty)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func noTranscriptEndpointEndsTheUtteranceAndRearmsAfterQuiet(includeFinal: Bool) async throws {
    let vad = ColdVoiceActivity()
    vad.gate.open()
    let session = UUID().uuidString
    let context = try AgentContextRepository(
        agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState())
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "停下", includeFinal: includeFinal), vad: vad,
        sessionID: session, interactionSessionID: session, speechDetection: { (3, 0.5) }, context: context)
    let finalTexts = Mutex([String]())
    let ended = Mutex(0)
    try await speech.start()
    let pump = Task {
        for await envelope in speech.outputs {
            guard case .communication(let action) = envelope.output else { continue }
            if let recognition = action.message.content(as: SpeechRecognition.self), recognition.kind == .final {
                if recognition.text.isEmpty {
                    ended.withLock { $0 += 1 }
                } else {
                    finalTexts.withLock { $0.append(recognition.text) }
                }
            }
        }
    }
    defer { pump.cancel() }
    var sequence: UInt64 = 0
    func send(_ value: Float) async throws {
        let samples = [Float](repeating: value, count: 512)
        let audio = try syntheticAudioInput(
            samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 16000,
            sequence: sequence, timestamp: Double(sequence) * 0.032)
        sequence += 1
        try await processMicrophoneFixture(
            .init(id: UUID().uuidString, sessionID: session, payload: .audio(audio)), using: speech)
    }
    for _ in 0..<63 { try await send(0.1) }
    #expect(try await context.snapshot().state.phase == "speaking")
    for _ in 0..<20 {
        try await send(0.1)
        if try await context.snapshot().state.phase == "listening" { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    #expect(try await context.snapshot().state.phase == "listening")
    for _ in 0..<100 {
        if finalTexts.withLock({ !$0.isEmpty }) || ended.withLock({ $0 > 0 }) { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    #expect(finalTexts.withLock { $0 } == (includeFinal ? ["停下"] : []))
    #expect(ended.withLock { $0 } == (includeFinal ? 0 : 1))
    for _ in 0..<16 { try await send(0.1) }
    #expect(try await context.snapshot().state.utteranceCount == 1)
    for _ in 0..<5 { try await send(0) }
    for _ in 0..<5 { try await send(0.1) }
    #expect(try await context.snapshot().state.utteranceCount == 2)
    await speech.stop()
    await pump.value
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func coldVADAndASRPreserveRecordedPrefixAndJoinLiveAudioInOrder() async throws {
    let recognition = ColdVoiceRecognition(emitsPreview: true)
    let vad = ColdVoiceActivity()
    let root = UUID().uuidString
    let epoch = UUID().uuidString
    let microphone = NativeMicrophoneFixture()
    let speech = try SpeechPerceptionAgent(
        recognition: recognition, vad: vad, sessionID: root, interactionSessionID: root, residentListening: true,
        microphoneInput: microphone,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "speechPerception"), scope: UUID().uuidString,
            state: SpeechPerceptionContextState())
    )
    let final = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(1))
    try await speech.start()
    let output = Task {
        for await envelope in speech.outputs {
            if case .communication(let action) = envelope.output,
                case .transcript(let text, final: true)? = action.message.perception
            {
                final.continuation.yield(text)
            }
        }
    }
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: epoch)
    try await speech.startInput(sessionID: epoch)
    var expected = Data()
    func packet(_ sequence: UInt64, silent: Bool = false) throws -> MicrophoneFrame {
        let samples = [Float](repeating: silent ? 0 : Float(sequence + 1) / 100, count: 4000)
        return MicrophoneFrame(
            samples: samples, sampleRate: 16000,
            sequence: sequence, timestamp: Double(sequence) / 4)
    }
    // Eight seconds, uniquely marked by packet, exceeds both previous PCM queue bounds.
    for sequence: UInt64 in 0..<32 {
        let input = try packet(sequence)
        expected.append(input.samples.withUnsafeBytes { Data($0) })
        try microphone.capture.send(input)
        if sequence == 0 {
            var entered = vad.gate.entered.stream.makeAsyncIterator()
            await entered.next()
        }
    }
    #expect(await speech.status().queuedInputs == 0)
    vad.gate.open()
    var recognizing = recognition.gate.entered.stream.makeAsyncIterator()
    await recognizing.next()
    var caughtUp = vad.caughtUp.stream.makeAsyncIterator()
    await caughtUp.next()
    #expect(await recognition.received.isEmpty)
    recognition.gate.open()
    // Live input follows the buffered prefix through exactly the same model session.
    let live = try packet(32)
    expected.append(live.samples.withUnsafeBytes { Data($0) })
    try microphone.capture.send(live)
    for sequence: UInt64 in 33..<37 { try microphone.capture.send(packet(sequence, silent: true)) }
    var result = final.stream.makeAsyncIterator()
    #expect(await result.next() == "cold-start")
    let received = await recognition.received
    #expect(received.prefix(expected.count) == expected)
    #expect(received.dropFirst(expected.count).allSatisfy { $0 == 0 })
    await speech.stop()
    await output.value
    #expect(await speech.status().queuedInputs == 0)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func cancellingColdRecognitionClearsBufferedPrefixBeforeNextTurn() async throws {
    let recognition = ColdVoiceRecognition()
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await turn.enqueue([.audio([sampleFrame()])])
    var entered = recognition.gate.entered.stream.makeAsyncIterator()
    await entered.next()
    let window = try ModelKit.AudioFrame(
        floatSamples: Array(repeating: 0, count: 512), format: sampleFrame().format, sequence: 1, timestamp: 0.032)
    try await turn.enqueue([.audio(Array(repeating: window, count: 64))])
    #expect(await !turn.reachedNoTextEndpoint)
    await turn.cancel()
    recognition.gate.open()
    #expect(await recognition.received.isEmpty)
    await #expect(throws: CapabilityError.sessionClosed) { try await turn.finish() }
    let next = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    let samples: [Float] = [0.25, 0.5]
    let frame = try ModelKit.AudioFrame(
        data: samples.withUnsafeBytes { Data($0) },
        format: ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32), sequence: 0, timestamp: 0)
    recognition.gate.open()
    try await next.enqueue([.audio([frame]), .end(.silence)])
    #expect(try await next.finish() == "cold-start")
    #expect(await recognition.received == frame.data)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func coldRecognitionRejectsOverflowWithoutDroppingPreviouslyQueuedPCM() async throws {
    let recognition = ColdVoiceRecognition()
    let turn = SpeechRecognitionTurn(recognition: recognition, sessionID: UUID().uuidString) { _ in }
    try await turn.enqueue([.audio([sampleFrame()])])
    var entered = recognition.gate.entered.stream.makeAsyncIterator()
    await entered.next()
    let samples = [Float](repeating: 0.25, count: 16000)
    let data = samples.withUnsafeBytes { Data($0) }
    let frames = try (0..<30).map { sequence in
        try ModelKit.AudioFrame(
            data: data, format: ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32),
            sequence: UInt64(sequence + 1), timestamp: Double(sequence + 1))
    }
    try await turn.enqueue([.audio(frames)])
    await #expect(throws: CapabilityError.bufferOverflow) { try await turn.enqueue([.audio([sampleFrame()])]) }
    recognition.gate.open()
    #expect(try await turn.finish() == "cold-start")
    let received = await recognition.received
    #expect(received.count == 480_000 * 4 + 320)
    #expect(received.prefix(320) == Data(repeating: 0, count: 320))
    #expect(received.dropFirst(320) == frames.reduce(into: Data()) { $0.append($1.data) })
}

@Test(.actionCatalog) func nativeMicrophoneQueueRejectsPacket65AndTerminates() async throws {
    let source = NativeMicrophoneFixture()
    let input = try await source.listenCapture()
    let frame = MicrophoneFrame(samples: [0], sampleRate: 16000, sequence: 0)
    for _ in 0..<64 { #expect(try source.capture.send(frame)) }
    #expect(throws: AudioIOError.overflow) { try source.capture.send(frame) }
    var iterator = input.frames.makeAsyncIterator()
    for _ in 0..<64 { #expect(try await iterator.next() != nil) }
    await #expect(throws: AudioIOError.overflow) { try await iterator.next() }
    #expect(!source.capture.isActive)
}

@Test @MainActor func spectrumOffMainMatchesSynchronousAndRejectsCancelledWork() async throws {
    let samples = (0..<AudioSpectrum.sampleCount).map { index in
        Float(sin(Double(index) * 2 * .pi * 440 / 16000))
    }
    let expected = AudioSpectrum.measure(samples, sampleRate: 16000)
    let actual = try await AudioSpectrum.measureOffMain(samples, sampleRate: 16000)
    #expect(actual == expected)
    let cancelled = Task { @MainActor in
        try await AudioSpectrum.measureOffMain(samples, sampleRate: 16000)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func speechRolesOwnIndependentIslandsAndJoinShutdown(initiallyUnavailable: Bool) async throws {
    let state = IslandState()
    state.setAvailable(!initiallyUnavailable)
    let service = IslandPresentationService(state: state)
    let manager = AgentManager()
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let assembly = try BehaviorAssembly(capabilityModules: [UIIsland(activities: IslandActivities(island: service))])
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, policy: policy, sink: { _ in })
    let session = UUID().uuidString
    let perception = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "", includeFinal: false), vad: NativeRateVADProbe(),
        sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    let synthesis = AssistantSpeechOutput()
    try await synthesis.configure(.init(synthesis: SynthesisFixture(probe: VoiceProbe()), store: AudioCache()))
    try await manager.register(perception)
    let assistant = try AssistantAgent(
        promptRegistry: publicPromptRegistry(), speechOutput: synthesis, chat: FixedTextChat(),
        context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    try await manager.register(assistant)
    try await manager.start(perception.descriptor.id)
    try await manager.start(.assistant)
    await perception.bindPresentation(try await output.bindOutput(for: perception).execution)
    await synthesis.bindPresentation(try await output.bindOutput(for: assistant).execution)
    func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        try #require(condition())
    }
    try await perception.commitTestListening(true)
    try await perception.openCapture(sessionID: session)
    if initiallyUnavailable {
        let failureDeadline = ContinuousClock.now + .seconds(4)
        while await perception.presentationFailure == nil, ContinuousClock.now < failureDeadline { await Task.yield() }
        #expect(await perception.presentationFailure != nil)
        #expect(await perception.status().lifecycle == .running)
        state.setAvailable(true)
    }
    try await wait { state.activities.contains { $0.owner.hasPrefix("speechPerception:") } }
    let listening = try #require(state.activities.first { $0.owner.hasPrefix("speechPerception:") })
    #expect(listening.content.title == "Listening")
    try await perception.pause()
    try await wait { state.activities.isEmpty }
    try await perception.resume()
    try await wait { state.activities.contains { $0.owner.hasPrefix("speechPerception:") } }
    let resumed = try #require(state.activities.first { $0.owner.hasPrefix("speechPerception:") })
    let firstInput = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("speak"))
    let first = try await synthesis.prepare(
        text: "第一段播报", input: firstInput)
    try await synthesis.actions.queue.preparePlayback(
        execution: first, cachedID: first, input: firstInput.id)
    await synthesis.actions.queue.playbackChanged(audioID: first, active: true)
    try await wait { state.headerActivity?.owner.hasPrefix("assistant:") == true }
    #expect(state.headerActivity?.content.secondary == .spectrum)
    let secondInput = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("speak"))
    let second = try await synthesis.prepare(
        text: "生产完成不能撤下仍在播放的活动",
        input: secondInput)
    let productionDeadline = ContinuousClock.now + .seconds(4)
    while await synthesis.snapshot().processed < 2, ContinuousClock.now < productionDeadline { await Task.yield() }
    #expect(await synthesis.snapshot().processed == 2)
    #expect(state.headerActivity?.owner.hasPrefix("assistant:") == true)
    #expect(state.activities.contains { $0.id == resumed.id && $0.content.secondary == resumed.content.secondary })
    try await synthesis.actions.queue.preparePlayback(
        execution: second, cachedID: second, input: secondInput.id)
    await synthesis.actions.queue.playbackChanged(audioID: second, active: true)
    await synthesis.actions.queue.playbackChanged(audioID: first, active: false)
    #expect(state.headerActivity?.owner.hasPrefix("assistant:") == true)
    await synthesis.actions.queue.playbackChanged(audioID: second, active: false)
    try await wait { state.headerActivity?.owner.hasPrefix("speechPerception:") == true }
    #expect(await perception.acquirePlaybackAdmission())
    try await wait { state.activities.isEmpty }
    try await perception.resumeListening()
    try await wait { state.headerActivity?.owner.hasPrefix("speechPerception:") == true }
    let thirdInput = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("speak"))
    let third = try await synthesis.prepare(
        text: "第三段播报", input: thirdInput)
    try await synthesis.actions.queue.preparePlayback(
        execution: third, cachedID: third, input: thirdInput.id)
    await synthesis.actions.queue.playbackChanged(audioID: third, active: true)
    try await wait { state.headerActivity?.owner.hasPrefix("assistant:") == true }
    await perception.stop()
    #expect(!state.activities.contains { $0.owner.hasPrefix("speechPerception:") })
    #expect(state.activities.contains { $0.owner.hasPrefix("assistant:") })
    await synthesis.stop()
    #expect(state.activities.isEmpty)
    await synthesis.actions.queue.playbackChanged(audioID: "late", active: true)
    #expect(state.activities.isEmpty)
    #expect(await perception.presentationFailure == nil)
    #expect(await synthesis.snapshot().presentationFailure == nil)
    await output.shutdown()
    await state.stop()
}

@Test(.actionCatalog) func nativeVoiceProcessingKeepsRecognitionActiveDuringReplies() async throws {
    let echo = try AudioEchoCancellationSelection.select(voiceProcessing: { true })
    let fullDuplex = AudioCaptureDuplexSelection.supportsFullDuplex(echoCancellation: echo)
    #expect(fullDuplex)
    try await completedASRContinuesWithoutAcknowledgmentAndPlaybackUsesRouteCapability(fullDuplex: fullDuplex)
}

@Test(arguments: [1, 8, 16])
func configurableSpeechOnsetRetainsCandidate(windows: Int) throws {
    var policy = SpeechBoundaryPolicy()
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    let frame = try ModelKit.AudioFrame(
        data: Data(repeating: 0, count: 512 * 4), format: format, sequence: 0, timestamp: 0)
    for _ in 0..<20 {
        _ = policy.consume(frame, level: -20, probability: 0.64, threshold: 0.65, onsetWindows: windows)
        #expect(!policy.isSpeaking)
    }
    for _ in 0..<(windows - 1) {
        _ = policy.consume(frame, level: -20, probability: 0.65, threshold: 0.65, onsetWindows: windows)
        #expect(!policy.isSpeaking)
    }
    _ = policy.consume(frame, level: -20, probability: 0.65, threshold: 0.65, onsetWindows: windows)
    #expect(policy.isSpeaking)
    let retained = policy.streamEvents.reduce(0) { total, event in
        if case .audio(let frames) = event { return total + frames.reduce(0) { $0 + $1.sampleCount } }
        return total
    }
    #expect(retained >= windows * 512)
}

@Test func nativePlaybackSnapshotSeparatesPlaybackFromItsEchoTail() {
    let time = ContinuousClock.now
    let end = time + .milliseconds(10)
    let snapshot = AudioPlaybackSnapshot(periods: [.init(start: time, end: end)])
    #expect(!snapshot.isPlaying(at: time - .milliseconds(1), tail: .milliseconds(200)))
    #expect(snapshot.isPlaying(at: time))
    #expect(!snapshot.isPlaying(at: end))
    #expect(snapshot.isPlaying(at: end + .milliseconds(199), tail: .milliseconds(200)))
    #expect(!snapshot.isPlaying(at: end + .milliseconds(200), tail: .milliseconds(200)))
    let bounded = AudioPlaybackSnapshot(
        periods: (0..<40).map {
            .init(start: time + .seconds($0), end: time + .seconds($0) + .milliseconds(1))
        })
    #expect(!bounded.isPlaying(at: time))
    #expect(bounded.isPlaying(at: time + .seconds(39)))
}

@Test func speechPlaybackOnsetIsStricterWithoutCuttingConfirmedSpeech() throws {
    var policy = SpeechBoundaryPolicy()
    let frame = try ModelKit.AudioFrame(
        data: Data(repeating: 0, count: 512 * 4),
        format: ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32), sequence: 0, timestamp: 0)
    for _ in 0..<20 {
        _ = policy.consume(frame, level: -20, probability: 0.7, threshold: 0.65, onsetWindows: 10, onsetThreshold: 0.8)
    }
    #expect(!policy.isSpeaking)
    for _ in 0..<10 {
        _ = policy.consume(frame, level: -20, probability: 0.9, threshold: 0.65, onsetWindows: 10, onsetThreshold: 0.8)
    }
    #expect(policy.isSpeaking)
    for _ in 0..<30 {
        #expect(
            policy.consume(frame, level: -20, probability: 0.7, threshold: 0.65, onsetWindows: 10, onsetThreshold: 0.8)
                == nil)
    }
    #expect(policy.isSpeaking)
}

@Test func speechOnsetPolicyRaisesOnlyTheOnsetGateDuringPlayback() {
    let idle = SpeechOnsetPolicy(windows: 8, threshold: 0.65, playing: false)
    #expect(idle.threshold == 0.65 && idle.onsetThreshold == 0.65 && idle.onsetWindows == 8)
    let playing = SpeechOnsetPolicy(windows: 8, threshold: 0.65, playing: true)
    #expect(playing.threshold == 0.65)
    #expect(abs(playing.onsetThreshold - 0.8) < 0.0001)
    #expect(playing.onsetWindows == 10)
    let capped = SpeechOnsetPolicy(windows: 16, threshold: 0.9, playing: true)
    #expect(capped.onsetThreshold == 0.95 && capped.onsetWindows == 16)
    // Invalid window counts reach the segmenter unchanged, where they are rejected explicitly.
    #expect(SpeechOnsetPolicy(windows: 0, threshold: 0.65, playing: true).onsetWindows == 0)
}

@Test func audioFrameFloatSamplesRoundTripWithLevel() throws {
    let format = try ModelKit.AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
    let frame = try ModelKit.AudioFrame(
        floatSamples: [0.5, -0.5, 0.5, -0.5], format: format, sequence: 3, timestamp: 1)
    #expect(frame.floatSamples == [0.5, -0.5, 0.5, -0.5])
    #expect(abs(frame.rmsDecibels + 6.0206) < 0.001)
    let silence = try ModelKit.AudioFrame(floatSamples: [0, 0], format: format, sequence: 4, timestamp: 1)
    #expect(silence.rmsDecibels == -120)
}

@Test func speechSuppressionDuckingWaitsForSixHundredMillisecondsOfQuiet() {
    var policy = SpeechEnergyBands()
    func window(_ level: Float, samples: Int = 512) -> [Float] {
        Array(repeating: pow(10, level / 20), count: samples)
    }

    #expect(policy.isQuiet)
    #expect(policy.observe(window(-32)) == nil)
    #expect(!policy.isQuiet)
    #expect(policy.observe(window(-37)) == nil)
    #expect(policy.isQuiet)
    #expect(policy.observe(window(-32)) == nil)
    #expect(policy.observe(window(-32)) == .medium)
    for _ in 0..<18 { #expect(policy.observe(window(-50)) == nil) }
    // The current band still holds at -37 dBFS, so this resets the release.
    #expect(policy.observe(window(-37)) == nil)
    for _ in 0..<18 { #expect(policy.observe(window(-50)) == nil) }
    #expect(policy.energy == .medium)
    #expect(policy.observe(window(-50, samples: 383)) == nil)
    #expect(policy.observe(window(-50, samples: 1)) == .low)
}

@Test(arguments: [SpeechActivity.Energy.medium, .low])
func speechSuppressionPauseWaitsASecondBelowItsExitLevel(resume: SpeechActivity.Energy) {
    var policy = SpeechEnergyBands()
    func window(_ level: Float, samples: Int = 512) -> [Float] {
        Array(repeating: pow(10, level / 20), count: samples)
    }

    #expect(policy.observe(window(-16)) == nil)
    #expect(policy.observe(window(-16)) == .medium)
    for _ in 0..<3 { #expect(policy.observe(window(-16)) == nil) }
    #expect(policy.observe(window(-16)) == .high)
    for _ in 0..<31 { #expect(policy.observe(window(-50)) == nil) }
    // The high band uses its exit threshold after pausing.
    #expect(policy.observe(window(-23)) == nil)
    for index in 0..<31 { #expect(policy.observe(window(index.isMultiple(of: 2) ? -28 : -50)) == nil) }
    let level: Float = resume == .medium ? -28 : -50
    #expect(policy.energy == .high)
    #expect(policy.observe(window(level, samples: 127)) == nil)
    #expect(policy.observe(window(level, samples: 1)) == resume)
}

@Test func speechOutputTracksNativePlaybackForTheOwningReply() async throws {
    let session = UUID().uuidString
    let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("reply"))
    let (speech, store, _, invocation) = try await preparedSpeech(text: "reply", input: input, probe: VoiceProbe())
    let id = try #require(invocation.call.parameters["audioID"])
    try await speech.actions.queue.preparePlayback(
        execution: id, cachedID: id, input: input.id)
    await speech.actions.queue.playbackChanged(audioID: id, active: true)
    #expect(await speech.isPlaying(sessionID: session) == true)
    #expect(await speech.isPlaying(sessionID: "other") == false)
    await speech.cancel(input: input)
    await speech.actions.queue.playbackChanged(audioID: id, active: false)
    #expect(await speech.isPlaying(sessionID: session) != true)
    await speech.endSession()
    await speech.actions.queue.playbackChanged(audioID: id, active: true)
    #expect(await speech.isPlaying(sessionID: session) != true)
    await speech.stop()
    await store.shutdown()
}

@Test func playbackSuppressionGainUsesLinearInterpolation() {
    let steps = AudioPlaybackRamp.steps
    #expect(AudioPlaybackRamp.volume(from: 0.35, to: 0, step: 0) == 0.35)
    #expect(AudioPlaybackRamp.volume(from: 0.35, to: 0, step: steps / 2) == 0.175)
    #expect(AudioPlaybackRamp.volume(from: 0.35, to: 0, step: steps) == 0)
    #expect(AudioPlaybackRamp.volume(from: 0, to: 1, step: steps / 2) == 0.5)
    #expect(AudioPlaybackRamp.volume(from: 0, to: 1, step: steps) == 1)
}

@Test func cancellingPreparedSpeechRevokesPlaybackBeforeFirstPCM() async throws {
    let input = AgentInput(id: "old-reply", sessionID: "speech", payload: .text("reply"))
    let (speech, store, _, invocation) = try await preparedSpeech(text: "reply", input: input, probe: VoiceProbe())
    let id = try #require(invocation.call.parameters["audioID"])
    try await speech.actions.queue.preparePlayback(
        execution: id, cachedID: id, input: input.id)
    await speech.cancel(input: input)
    let owner = AudioCache.Owner(source: "assistant", input: input.id)
    #expect((try? await store.validate(id, owner: owner)) == nil)
    await #expect(throws: CancellationError.self) {
        try await speech.actions.queue.preparePlayback(
            execution: UUID().uuidString, cachedID: id, input: input.id)
    }
    await speech.actions.queue.playbackChanged(audioID: id, active: false)
    #expect(await speech.isPlaying(sessionID: input.sessionID) != true)
    await speech.stop()
}

/// Feeds one spoken utterance (speech, then silence) so the endpoint finishes it.
private func speakOneUtterance(_ speech: SpeechPerceptionAgent, epoch: String, from base: UInt64 = 0) async throws {
    let origin = ContinuousClock.now
    func frame(_ speaking: Bool, sequence: UInt64) throws -> AgentInput {
        let samples = [Float](repeating: speaking ? 0.1 : 0, count: speaking ? 1536 : 12800)
        let timestamp = Double(sequence / 2) * 1.2 + (speaking ? 0 : 0.096)
        return AgentInput(
            id: UUID().uuidString, sessionID: epoch,
            payload: .audio(
                try syntheticAudioInput(
                    samples: samples.withUnsafeBytes { Data($0) }, sampleRate: 16000,
                    sequence: sequence, timestamp: timestamp, capturedAt: origin + .seconds(timestamp))))
    }
    try await processMicrophoneFixture(frame(true, sequence: base), using: speech)
    try await processMicrophoneFixture(frame(false, sequence: base + 1), using: speech)
}

private func listeningFixture() async throws -> (
    SpeechPerceptionAgent, String, PerceptionListeningProbe, Task<Void, Never>
) {
    let session = UUID().uuidString
    let epoch = UUID().uuidString
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "你好", includeFinal: true), vad: EndpointVAD(),
        sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    try await speech.start()
    let probe = PerceptionListeningProbe()
    let pump = Task { for await envelope in speech.outputs { await probe.record(envelope) } }
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: epoch)
    return (speech, epoch, probe, pump)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func speechPerceptionPublishesActivityAndFinalText() async throws {
    let (speech, epoch, probe, pump) = try await listeningFixture()
    try await speakOneUtterance(speech, epoch: epoch)
    await speech.stop()
    await pump.value
    #expect(await probe.finalRoots.count == 1)
    let kinds = await probe.activities.map(\.kind)
    let started = try #require(kinds.firstIndex(of: .onsetStarted))
    #expect(started < (try #require(kinds.firstIndex(of: .onsetConfirmed))))
    #expect(await probe.activities.filter { $0.kind == .onsetConfirmed }.allSatisfy { $0.utterance?.isEmpty == false })
}

@Test(.actionCatalog) func speechContractsValidateTheirPayloads() throws {
    let contracts = try AgentContracts.communication
    for kind in SpeechActivity.Kind.allCases {
        let activity = SpeechActivity(
            kind, generation: "g", utterance: [.onsetConfirmed, .energyChanged].contains(kind) ? "u" : nil,
            sequence: kind == .vadProgress ? 4 : nil,

            energy: kind == .energyChanged ? .high : nil)
        #expect(try contracts.validatedSize(activity.message()) > 0)
    }
    for failure in [nil, "recognition failed"] {
        let terminal = SpeechRecognition(.final, text: "", generation: "g", failure: failure)
        #expect(try contracts.validatedSize(terminal.message()) > 0)
    }
    let keyword = SpeechKeywordMatch(
        generation: "g", utterance: "u", label: "en-stop", keyword: "stop", onset: .zero, matchedAt: .milliseconds(64))
    #expect(try contracts.validatedSize(keyword.message()) > 0)
    let invalidKeyword = SpeechKeywordMatch(
        generation: "g", utterance: "u", label: "en-stop", keyword: "stop", onset: .zero, matchedAt: .milliseconds(64),
        detection: .init(
            modelID: "fixture", modelName: nil, inferenceDuration: .milliseconds(-1), completedAt: .milliseconds(70)))
    #expect(throws: CommunicationError.invalidPayload) { try contracts.validatedSize(invalidKeyword.message()) }
    #expect(throws: CommunicationError.invalidPayload) {
        try contracts.validatedSize(SpeechActivity(.onsetConfirmed, generation: "g").message())
    }
    #expect(throws: CommunicationError.invalidPayload) {
        try contracts.validatedSize(SpeechActivity(.captureStarted, generation: "").message())
    }
}

@Test(
    .actionCatalog, .timeLimit(.minutes(1)),
    arguments: [
        (false, false, false), (true, false, false), (true, true, false), (true, false, true), (true, true, true),
    ])
func speechEnergyFollowsPCMOnceOnsetIsConfirmed(fullDuplex: Bool, playing: Bool, crossesEndpoint: Bool) async throws {
    let session = UUID().uuidString
    let microphone = NativeMicrophoneFixture()
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "继续", includeFinal: true),
        vad: EndpointVAD(voicedWindows: 5, leadingQuietWindows: 6, repeatsAfterReset: false),
        sessionID: session, interactionSessionID: session, residentListening: true, microphoneInput: microphone,
        speechDetection: { (1, 0.5) },
        context: AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    let events = Mutex([AgentMessage]())
    let pump = Task {
        for await envelope in speech.outputs {
            if case .communication(let action) = envelope.output {
                events.withLock { $0.append(action.message) }
            }
        }
    }
    try await speech.start()
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: session)
    await speech.setCaptureDuplex(fullDuplex)
    await speech.bindMicrophoneGeneration("capture")
    let origin = ContinuousClock.now - .seconds(4)
    if playing { await microphone.setPlayback(.init(periods: [.init(start: origin - .milliseconds(100))])) }
    let levelDrops = crossesEndpoint ? 46 : 17
    let quietStarts = levelDrops + 32
    for index in 0..<(quietStarts + 20) {
        if index == 17, playing {
            // A pause ends audible output, but the same confirmed utterance still drives recovery.
            await microphone.setPlayback(
                .init(periods: [.init(start: origin - .milliseconds(100), end: origin + .milliseconds(544))]))
        }
        let amplitude: Float
        switch index {
        case 0..<6, 11..<levelDrops: amplitude = 0.25
        case 6..<11, levelDrops..<quietStarts: amplitude = 0.05
        default: amplitude = 0
        }
        try await speech.processMicrophone(
            MicrophoneFrame(
                samples: Array(repeating: amplitude, count: 512), sampleRate: 16000,
                sequence: UInt64(index), timestamp: Double(index) * 0.032,
                capturedAt: origin + .milliseconds(index * 32)),
            sessionID: session, captureGeneration: "capture")
    }
    await speech.stop()
    await pump.value
    let messages = events.withLock { $0 }
    let activities = messages.compactMap { $0.content(as: SpeechActivity.self) }
    let energyUpdates = activities.filter { $0.kind == .energyChanged }
    #expect(energyUpdates.compactMap(\.energy) == [.medium, .high, .medium, .low])
    #expect(Set(energyUpdates.compactMap(\.utterance)).count == 1)
    let final = try #require(messages.firstIndex { $0.content(as: SpeechRecognition.self)?.kind == .final })
    let started = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.kind == .captureStarted })
    let candidate = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.kind == .onsetStarted })
    let onset = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.kind == .onsetConfirmed })
    let first = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.energy == .medium })
    let recovered = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.energy == .low })
    let stopped = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.kind == .captureStopped })
    #expect(started < candidate && candidate < onset && onset < first && first < recovered)
    let paused = try #require(messages.firstIndex { $0.content(as: SpeechActivity.self)?.energy == .high })
    let resumed = try #require(
        messages.indices.first { $0 > paused && messages[$0].content(as: SpeechActivity.self)?.energy == .medium })
    #expect(paused < final && final < resumed && resumed < recovered && recovered < stopped)
}

@Test(.actionCatalog, arguments: [true, false])
func perceptionPublishesKeywordFromIdleCaptureWhenEnabled(enabled: Bool) async throws {
    let session = UUID().uuidString
    let keyword = MatchingKeywordModel(minimumSamples: 4096)
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "停下", includeFinal: true), vad: EndpointVAD(),
        keywordSpotting: keyword, sessionID: session, interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString,
            state: SpeechPerceptionContextState()))
    let observations = Mutex([Agents.SpeechKeywordMatch]())
    let pump = Task {
        for await envelope in speech.outputs {
            if case .communication(let action) = envelope.output,
                let match = action.message.content(as: SpeechKeywordMatch.self)
            {
                #expect(envelope.sessionID == session && envelope.turn?.id == match.utterance)
                observations.withLock { $0.append(match) }
            }
        }
    }
    try await speech.start()
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: session)
    await speech.setCaptureDuplex(true)
    await speech.bindMicrophoneGeneration("capture", keywordDetection: (enabled, 0.25))
    let origin = ContinuousClock.now - .milliseconds(256)
    for index in 0..<8 {
        try await speech.processMicrophone(
            MicrophoneFrame(
                samples: Array(repeating: index < 3 ? 0.1 : 0, count: 512), sampleRate: 16000,
                sequence: UInt64(index), timestamp: Double(index) * 0.032,
                capturedAt: origin + .milliseconds(index * 32)),
            sessionID: session, captureGeneration: "capture")
    }
    if enabled {
        for _ in 0..<200 where observations.withLock({ $0.isEmpty }) {
            try await Task.sleep(for: .milliseconds(2))
        }
        let match = try #require(observations.withLock { $0.first })
        #expect(match.keyword == "停下" && match.label == "zh-stop")
        #expect(match.onset == SpeechSignalClock.offset(at: origin))
        #expect(match.matchedAt == SpeechSignalClock.offset(at: origin + .milliseconds(256)))
        let detection = try #require(match.detection)
        #expect(detection.modelID == MatchingKeywordModel.metadata.model.modelID)
        #expect(detection.modelName == MatchingKeywordModel.metadata.model.displayName)
        #expect(detection.inferenceDuration == MatchingKeywordModel.metadata.inferenceDuration)
        #expect(detection.completedAt >= match.matchedAt)
        #expect(try JSONDecoder().decode(SpeechKeywordMatch.self, from: JSONEncoder().encode(match)) == match)
    } else {
        #expect(await keyword.received == 0)
        #expect(observations.withLock { $0.isEmpty })
    }
    await speech.stop()
    await pump.value
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func speechFactsTravelOneWayThroughGatewayEvents() async throws {
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let session = UUID().uuidString
    let manager = AgentManager()
    let assistant = ObservationRecorder(id: "assistant")
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "你好", includeFinal: true), vad: EndpointVAD(), sessionID: session,
        interactionSessionID: session, residentListening: true,
        speechDetection: { (3, 0.5) },
        context: try AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    try await manager.register(assistant, sessionID: session)
    await assistant.start()
    try await manager.register(speech, sessionID: session)
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let scheduler = ChannelScheduler(registry: try testActionRegistry(handlers: [:]))
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: DirectFixture(), actions: scheduler, policy: policy, sink: { _ in })
    _ = try await output.bindOutput(for: assistant)
    try await speech.bind(output.messaging(for: .speechPerception))
    try await speech.start()
    let outputTask = Task {
        for await envelope in fixtureOutputs(speech) { try await output.dispatch(envelope) }
    }
    let configuration = try AgentConfigurations.load(named: "SpeechPerception")
    #expect(configuration.communication.subscriptions.isEmpty)
    let generation = "capture"
    let turn = AgentTurn(id: "u1", ordinal: 1)
    let activity = SpeechActivity(.onsetConfirmed, generation: generation, utterance: turn.id)
    let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("speech"), turn: turn)
    let match = SpeechKeywordMatch(
        generation: generation, utterance: turn.id, label: "en-stop", keyword: "stop",
        onset: .zero, matchedAt: .milliseconds(32))
    try await speech.communicate(activity.message(), parent: parent)
    try await speech.communicate(match.message(), parent: parent)
    try await speech.communicate(
        SpeechRecognition(.partial, text: "sto", generation: generation).message(), parent: parent)
    try await speech.communicate(
        SpeechRecognition(.final, text: "stop", generation: generation).message(), parent: parent)
    for _ in 0..<2000 where await assistant.inputs.count < 3 { try await Task.sleep(for: .milliseconds(2)) }
    let delivered = await assistant.inputs
    #expect(
        Set(delivered.compactMap(\.metadata.topic)) == [
            "perception.speech.activity", "perception.speech.keyword", "user.input.speech",
        ])
    #expect(delivered.allSatisfy { $0.sessionID == session && $0.metadata.source == "speechPerception" })
    #expect(delivered.compactMap(\.payload.speechRecognition).map(\.kind) == [.final])
    await speech.stop()
    try await outputTask.value
    await scheduler.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func duplexCapturePolicyUsesNativeEchoCancellation() async throws {
    let (speech, _, _, pump) = try await listeningFixture()
    await speech.setCaptureDuplex(false)
    await speech.setCaptureDuplex(true)
    #expect(await speech.acquirePlaybackAdmission())
    await speech.stop()
    await pump.value
}

private actor WakeEncoderFixture: KeywordSpottingCapability, SpeechAcousticStream {
    var availability: CapabilityAvailability { .available }
    func openKeywords(_ keywords: [SpeechKeyword]) -> (any KeywordSpottingSession)? { nil }
    func openAcousticStream(keywords: [SpeechKeyword]) -> (any SpeechAcousticStream)? { self }
    func encode(_ samples: [Float]) -> SpeechAcousticPacket {
        var frame = Array(repeating: Float.zero, count: 320)
        frame[samples.contains(where: { $0 > 0.4 }) ? 1 : 0] = 1
        return .init(frames: Array(repeating: frame, count: 4), keyword: nil)
    }
    func cancel() {}
}

private actor WakeTranscriptionFixture: SpeechRecognitionCapability {
    var availability: CapabilityAvailability { .available }
    private var texts = ["Alow", "Alow", "Aloe"]
    func transcribe(_ request: SpeechRecognitionRequest) async throws -> SpeechRecognitionSession {
        try await RecognitionFixture(text: texts.removeFirst(), includeFinal: true).transcribe(request)
    }
}

func fixtureWakeNames(
    name: String = "Alo", revision: UUID = UUID(), wake: Bool = true, interrupt: Bool = true,
    reply: UUID? = nil, timeout: Int = 60
) async throws -> NodeClient<Speech.WakeName> {
    try await fixtureWakeNode(
        name: name, revision: revision, wake: wake, interrupt: interrupt, reply: reply, timeout: timeout
    ).client()
}

func fixtureWakeNode(
    name: String, revision: UUID, wake: Bool = true, interrupt: Bool = true,
    reply: UUID?, timeout: Int = 60
) async throws -> SpeechWakeNameNode {
    let store = try MemoryDocumentStore<WakeNameProfile?>(maximumBytes: 2 * 1024 * 1024)
    let frame = [Float(1)] + Array(repeating: Float.zero, count: 319)
    var profile = WakeNameProfile(
        name: name, wakeWhenCalled: wake, interruptWhenCalled: interrupt,
        templates: Array(repeating: Array(repeating: frame, count: 8), count: 3))
    profile.revision = revision
    if let reply { profile.reply = .init(text: "I'm here.", fileID: reply) }
    _ = try await store.replace(profile)
    let settings = try MemoryDocumentStore<Int>(maximumBytes: 256)
    _ = try await settings.replace(timeout)
    let node = await SpeechWakeNameNode(
        WakeNameEnrollment(store: store, recognition: WakeTranscriptionFixture(), provider: nil, timeoutStore: settings)
    )
    try await node.recoverReplyFiles()
    return node
}

@Test(.timeLimit(.minutes(1))) func wakeNameThreeTakesCorrectSpellingCancelAndRestore() async throws {
    let store = try MemoryDocumentStore<WakeNameProfile?>(maximumBytes: 2 * 1024 * 1024)
    let recognition = WakeTranscriptionFixture()
    let files = try MemoryFileStore()
    let owner = WakeNameEnrollment(
        store: store, recognition: recognition, provider: WakeEncoderFixture(),
        synthesis: SynthesisFixture(probe: VoiceProbe()), files: files)
    let names = await SpeechWakeNameNode(owner)
    let settings = try await names.editorClient()
    let reader = try await names.client()
    let profileChanges = try await reader.observe(Speech.WakeName.States.profile)
    var profiles = profileChanges.makeAsyncIterator()
    #expect(try await profiles.next()?.name == nil)
    let id = UUID()
    _ = try await SpeechWakeNameNode.submit(.open(id), using: settings)
    await #expect(throws: WakeNameFailure.self) {
        try await SpeechWakeNameNode.submit(.save(id, "Alo", wake: true, interrupt: true), using: settings)
    }
    let token = UUID()
    let updates = try #require(try await SpeechWakeNameNode.submit(.begin(id, run: token), using: settings).updates)
    let observed = Mutex([WakeNameProgress]())
    let observer = Task {
        for try await update in updates { observed.withLock { $0.append(update) } }
    }
    let capture = try await WakeNameCapture(
        owner: owner, run: token, vad: EndpointPCMVoiceActivity(), windows: 3, threshold: 0.65)
    func feed(_ count: Int, _ value: Float) async throws {
        for _ in 0..<count { try await capture.accept(Array(repeating: value, count: 512)) }
    }
    func waitFor(_ condition: @Sendable (WakeNameProgress) -> Bool) async throws {
        for _ in 0..<300 {
            if observed.withLock({ $0.contains(where: condition) }) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw CapabilityError.invalidRequest("No enrollment progress")
    }
    try await feed(10, 0)
    try await feed(12, 0.15)
    try await feed(17, 0)
    try await waitFor { $0.accepted == 1 }
    try await feed(12, 1)  // clipping invalidates only this provisional arc
    try await feed(17, 0)
    try await waitFor { $0.error != nil && $0.accepted == 1 && $0.pending == 0 }
    try await feed(12, 0.6)  // encoder fixture assigns this pronunciation an orthogonal feature
    try await feed(17, 0)
    try await waitFor { $0.error == WakeNameFailure.inconsistent.localizedDescription && $0.accepted == 1 }
    try await feed(12, 0.15)
    // The fixture VAD marks these high ambient-energy frames as non-speech.
    let noise = [Float.zero] + Array(repeating: Float(0.10), count: 511)
    for _ in 0..<17 { try await capture.accept(noise) }
    try await waitFor { $0.error == WakeNameFailure.noisy.localizedDescription && $0.accepted == 1 }
    try await feed(10, 0)
    try await feed(12, 0.15)
    try await feed(17, 0)
    try await feed(12, 0.15)
    try await feed(17, 0)
    try await waitFor { $0.accepted == 3 }
    try await observer.value
    await capture.stop()
    #expect(observed.withLock { $0.contains { $0.speaking } })
    #expect(observed.withLock { $0.contains { $0.pending > 0 && $0.accepted == 1 } })
    #expect(observed.withLock { $0.last?.suggestion == "Aloe" })
    #expect(try await owner.profile() == nil)
    _ = try await SpeechWakeNameNode.submit(.save(id, "Alo", wake: true, interrupt: true), using: settings)
    let original = try #require(try await owner.profile())
    let originalReply = try #require(original.reply)
    let published = try #require(try await profiles.next())
    #expect(published.name == "Alo" && published.revision == original.revision.uuidString)
    #expect(published.replyFileID == originalReply.fileID.uuidString)
    await profileChanges.cancel()
    #expect(try await PersistentAudioFile.read(originalReply.fileID, from: files).sampleRate == 16000)
    #expect(original.templates.count == 3 && original.templates.allSatisfy { (9...11).contains($0.count) })
    for previous in [false, true] {
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        legacy["enabled"] = previous
        legacy.removeValue(forKey: "interruptWhenCalled")
        let migrated = try JSONDecoder().decode(
            WakeNameProfile.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(migrated.wakeWhenCalled == previous && migrated.interruptWhenCalled == previous)
    }
    let restored = WakeNameEnrollment(
        store: store, recognition: recognition, provider: nil, synthesis: SynthesisFixture(probe: VoiceProbe()),
        files: files)
    let restoredSettings = try await SpeechWakeNameNode(restored).editorClient()
    let opening = try await SpeechWakeNameNode.submit(.open(id), using: restoredSettings)
    #expect(opening.name == "Alo" && opening.wakeWhenCalled && opening.interruptWhenCalled)
    let replacement = UUID()
    _ = try await SpeechWakeNameNode.submit(.begin(id, run: replacement), using: restoredSettings)
    _ = try await SpeechWakeNameNode.submit(.cancel(id, run: replacement), using: restoredSettings)
    await #expect(throws: WakeNameFailure.self) { try await restored.activeRun() }
    await #expect(throws: WakeNameFailure.self) {
        try await SpeechWakeNameNode.submit(.save(id, "Partial", wake: true, interrupt: false), using: restoredSettings)
    }
    _ = try await SpeechWakeNameNode.submit(.close(id), using: restoredSettings)
    #expect(try await restored.profile()?.revision == original.revision)
    _ = try await SpeechWakeNameNode.submit(.open(id), using: restoredSettings)
    for (wake, interrupt) in [(false, true), (true, false), (false, false)] {
        _ = try await SpeechWakeNameNode.submit(
            .save(id, "Alo", wake: wake, interrupt: interrupt), using: restoredSettings)
        let profile = try #require(try await restored.profile())
        #expect(profile.reply?.fileID == originalReply.fileID)
        #expect(profile.name == "Alo" && profile.templates == original.templates)
        #expect(profile.wakeWhenCalled == wake && profile.interruptWhenCalled == interrupt)
        #expect(profile.matchesName == (wake || interrupt))
        _ = try await SpeechWakeNameNode.submit(.open(id), using: restoredSettings)
    }
    #expect(try await restored.profile()?.matchesName == false)
    _ = try await SpeechWakeNameNode.submit(
        .save(id, "Alo", wake: true, interrupt: true, replyText: "Ready"), using: restoredSettings)
    let replacementReply = try #require(try await restored.profile()?.reply)
    #expect(replacementReply.fileID != originalReply.fileID && replacementReply.text == "Ready")
    #expect(try await files.info(originalReply.fileID.uuidString + ".wav") == nil)
    _ = try await SpeechWakeNameNode.submit(.open(id), using: restoredSettings)
    _ = try await SpeechWakeNameNode.submit(.delete(id), using: restoredSettings)
    #expect(try await files.info(replacementReply.fileID.uuidString + ".wav") == nil)
    #expect(try await restored.profile() == nil)
}

@Test func wakeNameCancelRestartAndResetCompletedDraft() async throws {
    let store = try MemoryDocumentStore<WakeNameProfile?>(maximumBytes: 2 * 1024 * 1024)
    let owner = WakeNameEnrollment(
        store: store, recognition: RecognitionFixture(text: "Alo", includeFinal: true), provider: WakeEncoderFixture(),
        synthesis: SynthesisFixture(probe: VoiceProbe()), files: try MemoryFileStore())
    let settings = try await SpeechWakeNameNode(owner).editorClient()
    let editor = UUID()
    _ = try await SpeechWakeNameNode.submit(.open(editor), using: settings)
    let first = UUID()
    let abandoned = try #require(
        try await SpeechWakeNameNode.submit(.begin(editor, run: first), using: settings).updates)
    let old = try await WakeNameCapture(
        owner: owner, run: first, vad: EndpointPCMVoiceActivity(), windows: 3, threshold: 0.65)
    func speak(_ capture: WakeNameCapture) async throws {
        for index in 0..<32 {
            try await capture.accept(Array(repeating: index < 12 ? 0.15 : 0, count: 512))
        }
    }
    try await speak(old)
    _ = try await SpeechWakeNameNode.submit(.cancel(editor, run: first), using: settings)
    for try await _ in abandoned {}
    let next = UUID()
    let updates = try #require(try await SpeechWakeNameNode.submit(.begin(editor, run: next), using: settings).updates)
    try await speak(old)
    await old.stop()
    _ = try await SpeechWakeNameNode.submit(.cancel(editor, run: first), using: settings)
    let current = try await WakeNameCapture(
        owner: owner, run: next, vad: EndpointPCMVoiceActivity(), windows: 3, threshold: 0.65)
    try await speak(current)
    try await speak(current)
    try await speak(current)
    var counts: [Int] = []
    for try await update in updates where update.accepted > (counts.last ?? 0) { counts.append(update.accepted) }
    #expect(counts == [1, 2, 3])
    await current.stop()
    _ = try await SpeechWakeNameNode.submit(.cancel(editor, run: next), using: settings)
    await #expect(throws: WakeNameFailure.self) {
        try await SpeechWakeNameNode.submit(.save(editor, "Alo", wake: true, interrupt: true), using: settings)
    }
    #expect(try await owner.profile() == nil)
    let restart = UUID()
    _ = try await SpeechWakeNameNode.submit(.begin(editor, run: restart), using: settings)
    #expect(try await owner.activeRun() == restart)
    _ = try await SpeechWakeNameNode.submit(.close(editor), using: settings)
}

@Test(.actionCatalog)
func wakeNameMicrophoneMatchesBeforeEndpointAndCarriesIdentityInFinal() async throws {
    let session = UUID().uuidString
    let speech = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "Alo turn on the light", includeFinal: true),
        vad: EndpointVAD(voicedWindows: 25),
        keywordSpotting: WakeEncoderFixture(), sessionID: session, interactionSessionID: session,
        residentListening: true,
        speechDetection: { (3, 0.5) },
        context: AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString,
            state: SpeechPerceptionContextState()))
    let frame = [Float(1)] + Array(repeating: Float.zero, count: 319)
    let profile = WakeNameProfile(
        name: "Alo", wakeWhenCalled: true, interruptWhenCalled: true,
        templates: Array(repeating: Array(repeating: frame, count: 8), count: 3))
    let store = try MemoryDocumentStore<WakeNameProfile?>(maximumBytes: 2 * 1024 * 1024)
    _ = try await store.replace(profile)
    let names = await SpeechWakeNameNode(
        WakeNameEnrollment(store: store, recognition: WakeTranscriptionFixture(), provider: nil))
    await speech.bindWakeNames(names)
    let events = Mutex([AgentMessage]())
    let pump = Task {
        for await envelope in speech.outputs {
            if case .communication(let action) = envelope.output { events.withLock { $0.append(action.message) } }
        }
    }
    try await speech.start()
    try await speech.commitTestListening(true)
    try await speech.openCapture(sessionID: session)
    await speech.bindMicrophoneGeneration("capture", keywordDetection: (false, 0.25))
    let origin = ContinuousClock.now - .seconds(4)
    for index in 0..<100 {
        try await speech.processMicrophone(
            MicrophoneFrame(
                samples: Array(repeating: index < 25 ? 0.2 : 0, count: 512), sampleRate: 16000,
                sequence: UInt64(index), timestamp: Double(index) * 0.032,
                capturedAt: origin + .milliseconds(index * 32)),
            sessionID: session, captureGeneration: "capture")
        if index == 24 {
            for _ in 0..<100 where !events.withLock({ $0.contains { $0.content(as: SpeechKeywordMatch.self) != nil } })
            {
                try await Task.sleep(for: .milliseconds(2))
            }
            #expect(
                events.withLock {
                    $0.contains { $0.content(as: SpeechKeywordMatch.self)?.wakeProfileRevision == profile.revision }
                })
            #expect(!events.withLock { $0.contains { $0.content(as: SpeechRecognition.self)?.kind == .final } })
        }
    }
    await speech.stop()
    await pump.value
    let messages = events.withLock { $0 }
    let matches = messages.compactMap { $0.content(as: SpeechKeywordMatch.self) }
    let finals = messages.compactMap { $0.content(as: SpeechRecognition.self) }.filter { $0.kind == .final }
    #expect(matches.count == 1 && finals.count == 1)
    #expect(finals.first?.wakeMatch == matches.first && finals.first?.nameOnly == false)
}

@Test(.actionCatalog) func wakeNameEditorRemainsOutsideTheModelDirectory() throws {
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
    _ = try directory.reference(at: Speech.path)
    #expect(throws: ActionCapabilityError.self) { try directory.reference(at: Speech.WakeName.path) }
    #expect(!CapabilityModules.declarations.contains { $0.path.nodePath == Speech.WakeName.path })
}

@Test(.timeLimit(.minutes(1))) func quietTimeoutPersistsWithoutWakeEnrollment() async throws {
    let profile = try MemoryDocumentStore<WakeNameProfile?>(maximumBytes: 2000)
    let settings = try MemoryDocumentStore<Int>(maximumBytes: 256)
    func owner() -> WakeNameEnrollment {
        WakeNameEnrollment(
            store: profile, recognition: WakeTranscriptionFixture(), provider: nil, timeoutStore: settings)
    }
    let first = await SpeechWakeNameNode(owner())
    let editor = try await first.editorClient()
    let reader = try await first.client()
    let timeout = try await reader.observe(Speech.WakeName.States.quietTimeoutSeconds)
    var values = timeout.makeAsyncIterator()
    #expect(try await values.next() == 60)
    let id = UUID()
    #expect(try await SpeechWakeNameNode.submit(.open(id), using: editor).quietTimeoutSeconds == 60)
    #expect(
        try await SpeechWakeNameNode.submit(.setQuietTimeout(id, seconds: 120), using: editor).quietTimeoutSeconds
            == 120)
    #expect(try await values.next() == 120)
    await timeout.cancel()
    await #expect(throws: ActionHostError.self) {
        try await reader.call(Speech.WakeName.setQuietTimeout(editor: id.uuidString, seconds: 30))
    }
    #expect(try await reader.read(Speech.WakeName.States.quietTimeoutSeconds) == 120)
    await #expect(throws: WakeNameFailure.self) {
        try await editor.call(Speech.WakeName.setQuietTimeout(editor: UUID().uuidString, seconds: 30))
    }
    let restored = await SpeechWakeNameNode(owner())
    let restoredSettings = try await restored.client()
    try await restored.recoverReplyFiles()
    #expect(try await SpeechWakeNameNode.submit(.read, using: restoredSettings).quietTimeoutSeconds == 120)
    #expect(try await restoredSettings.read(Speech.WakeName.States.profile).name == nil)
}

@Test func speechRecognitionNoticesClassifyRejectedUtterancesAndKeepFaultsAsErrors() {
    func notice(_ domain: String, _ code: Int) -> SpeechRecognitionNotice? {
        SpeechRecognitionNotice(NSError(domain: domain, code: code))
    }
    #expect(notice("SFSpeechErrorDomain", 1) == .unclear)
    #expect(notice("SFSpeechErrorDomain", 2) == .unclearAudio)
    #expect(notice("SFSpeechErrorDomain", 12) == .timeout)
    #expect(notice("kAFAssistantErrorDomain", 1110) == .unclear && notice("kAFAssistantErrorDomain", 203) == .unclear)
    for (domain, code) in [("SFSpeechErrorDomain", 7), ("SFSpeechErrorDomain", 13), ("kLSRErrorDomain", 301)] {
        #expect(notice(domain, code) == nil)
    }
    #expect(SpeechRecognitionNotice(CapabilityError.unavailable("locale")) == nil)
    let wrapped = NSError(
        domain: "Wrapper", code: 9, userInfo: [NSUnderlyingErrorKey: NSError(domain: "SFSpeechErrorDomain", code: 1)])
    #expect(SpeechRecognitionNotice(wrapped) == .unclear)
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func nativeSpeechOperationsRequireBoundGrantsConsentAndCaptureGeneration() async throws {
    let session = UUID().uuidString
    let nodes = SpeechEventNodes()
    let app = SpeechActionApp(events: nodes)
    let assembly = try BehaviorAssembly(capabilityModules: [app])
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))
    let root = directory.root
    #expect(!app.appStates.contains { $0.declaration.path.description == "Speech.Recognition.transcript" })
    #expect(!SpeechActionApp.actions.contains { $0.path.description == "Speech.Synthesis.synthesize" })
    let role = try SpeechPerceptionAgent(
        recognition: RecognitionFixture(text: "hello", includeFinal: true), vad: EndpointVAD(), sessionID: session,
        interactionSessionID: session, residentListening: true, microphoneInput: NativeMicrophoneFixture(),
        eventNodes: nodes,
        context: try AgentContextRepository(
            agent: .speechPerception, scope: UUID().uuidString, state: SpeechPerceptionContextState()))
    try await role.start()
    let pump = Task { for await _ in role.outputs {} }
    let parent = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("test"))
    let call = ActionCall(
        actionPath: ActionIdentifier(domain: "Speech", module: "Detection", function: "start"), parameters: [:])
    let capture = UUID().uuidString
    let owner = FunctionInvocation(
        call: Speech.Detection.start().call, context: .init(source: "speechPerception", inputID: capture),
        executionID: UUID().uuidString, attachment: await role.actions)
    let unbound = FunctionInvocation(source: .speechPerception, input: parent, call: call, sequence: 1)
    let other = FunctionInvocation(source: .assistant, input: parent, call: call, sequence: 2)
    let detection = nodes.detection
    await #expect(throws: ActionHostError.unauthorized) {
        _ = try await detection.start(
            owner, voiceActivity: nil, keyword: nil, soundDirection: nil, spectrum: nil, enhancement: nil)
    }
    try await role.commitTestListening(true)
    try await role.openCapture(sessionID: capture)
    await #expect(throws: ActionHostError.unauthorized) {
        _ = try await detection.start(
            unbound, voiceActivity: nil, keyword: nil, soundDirection: nil, spectrum: nil, enhancement: nil)
    }
    let id = try await detection.start(
        owner, voiceActivity: true, keyword: false, soundDirection: true, spectrum: false, enhancement: false)
    #expect(app.status.capturing)
    await #expect(throws: ActionHostError.unauthorized) { try await detection.stop(other, detectionID: id) }
    await #expect(throws: ActionHostError.scopeClosed) { try await detection.stop(owner, detectionID: "stale") }
    let first = try await nodes.recognition.start(owner, detectionID: id, locale: nil)
    try await nodes.recognition.stop(owner, recognitionID: first, mode: "cancel")
    #expect(!app.status.recognizing)
    let next = try await nodes.recognition.start(owner, detectionID: id, locale: "en-US")
    #expect(first != next)
    await #expect(throws: ActionHostError.scopeClosed) {
        try await nodes.recognition.stop(owner, recognitionID: first, mode: "finish")
    }
    try await nodes.recognition.stop(owner, recognitionID: next, mode: "finish")
    try await detection.stop(owner, detectionID: id)
    #expect(!app.status.capturing)
    try await role.openCapture(sessionID: UUID().uuidString)
    await #expect(throws: ActionHostError.scopeClosed) {
        _ = try await detection.start(
            owner, voiceActivity: nil, keyword: nil, soundDirection: nil, spectrum: nil, enhancement: nil)
    }
    let replies = SpeechReplySession(
        synthesis: SynthesisFixture(probe: VoiceProbe()), store: AudioCache(), events: nodes)
    let output = AssistantSpeechOutput()
    try await output.configure(replies)
    let synthesis = nodes.synthesis
    await #expect(throws: ActionHostError.unauthorized) {
        _ = try await synthesis.synthesize(other, text: "hello", locale: nil, voice: nil, rate: nil)
    }
    let client = try await output.actions.synthesis(for: .init(input: parent.id))
    await #expect(throws: SpeechValidationError.unsupportedOptions) {
        _ = try await client.call(Speech.Synthesis.synthesize(text: "hello", voice: "unsupported"))
    }
    let stream = try root.listen([
        EventSelection(Speech.Synthesis.Events.queued) { _ in "queued" },
        EventSelection(Speech.Synthesis.Events.started) { _ in "started" },
        EventSelection(Speech.Synthesis.Events.audioReady) { _ in "ready" },
        EventSelection(Speech.Synthesis.Events.completed) { _ in "completed" },
    ])
    let audio = try await client.call(Speech.Synthesis.synthesize(text: "hello"))
    var iterator = stream.makeAsyncIterator()
    for name in ["queued", "started", "ready", "completed"] { #expect(try await iterator.next() == name) }
    stream.cancel()
    #expect(try await client.call(Speech.Synthesis.getJob(audioID: audio)) == "completed")
    await #expect(throws: ActionHostError.unauthorized) { try await synthesis.cancelJob(owner, audioID: audio) }
    await output.stop()
    await role.stop()
    await pump.value
}
