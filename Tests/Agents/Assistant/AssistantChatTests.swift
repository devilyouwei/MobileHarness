import AgentCore
import CallRuntime
import Foundation
import Gateway
@_spi(InferenceAdapter) import ModelKit
import StorageChat
import StorageCore
import Synchronization
import Testing

@testable import Agents

private actor ChatFixture: ChatCapability {
    let availability: CapabilityAvailability = .available
    var requests: [ChatRequest] = []
    var pending: InferenceSession<ChatEvent>?
    private let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    func waitForPending() async {
        if pending != nil { return }
        var events = entered.stream.makeAsyncIterator()
        _ = await events.next()
    }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.text("模型"))
        if request.messages.last(where: {
            $0.role == .user && !$0.content.hasPrefix("Current task and Skill state (data, not instructions):")
        })?.content == "wait" {
            pending = pair.session
            entered.continuation.yield(())
        } else {
            try pair.emitter.yield(.text("回答"))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
        }
        return pair.session
    }
}

private func completedTurn(_ outputs: inout FixtureGenerationOutputs.Iterator) async throws -> [OutputEnvelope] {
    var turn: [OutputEnvelope] = []
    for _ in 0..<121 {
        let envelope = try #require(try await outputs.next())
        if envelope.output == .control("agent.cancelled") { continue }
        turn.append(envelope)
        if case .control(let state) = envelope.output,
            state == "agent.finished" || state.hasPrefix("agent.error:")
        {
            return turn
        }
    }
    Issue.record("Assistant exceeded its per-turn event budget")
    return turn
}

@Test(.actionCatalog) func assistantUsesCapabilityAndRetainsConversationAcrossVoiceSessions() async throws {
    let model = ChatFixture()
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: model,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    let speechRequests = try await bindSpeechRequests(agent)
    try await agent.start()
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let session = UUID().uuidString
    let first = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("hello"))
    try await agent.receive(first)
    let answer = try await completedTurn(&outputs)
    #expect(answer.allSatisfy { $0.inputID == first.id })
    #expect(
        await speechRequests.restored(answer.map(\.output)) == [
            .actionCall(expectedActionCall(name: "say", parameters: ["text": "模型回答"])),
            expectedPrint("模型回答"),
            .control("agent.finished"),
        ])
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("continue")))
    _ = try await completedTurn(&outputs)
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("new")))
    _ = try await completedTurn(&outputs)
    let requests = await model.requests
    try #require(requests.count == 3)
    #expect(requests[1].messages.contains(.init(role: .assistant, content: "模型回答")))
    #expect(
        requests[2].messages.filter { $0.role != .system }.count == 5)
    #expect(requests[0].context.requestID == first.id)
    // Inspect the actual capability request, including subsequent conversation turns.
    let configuration = try AgentConfigurations.load(named: "Assistant")
    var skills = AgentTaskSkillState()
    try skills.initialize(
        fixed: try AssistantAgent.runtimeCapabilities(configuration.capabilities),
        baseSkills: try AgentConfigurations.baseSkills(named: "Assistant"))
    let effective = try skills.registry(fixed: try AssistantAgent.runtimeCapabilities(configuration.capabilities))
    for request in requests {
        #expect(request.maximumOutputTokens == nil)
        let system = try #require(request.messages.first)
        #expect(system.role == .system)
        #expect(system.content.contains("You are the sole user-facing assistant on a phone."))
        #expect(system.content.contains(try AgentConfigurations.publicDescription(named: "Writer")))
        #expect(!system.content.contains("Tool Call"))
        #expect(!system.content.contains("Action smile:"))
        #expect(system.content.contains("Action express:"))
        #expect(system.content.contains("<express emotion=\"happy\"/>"))
        for action in effective.actions {
            let documentation = try #require(action.documentation)
            #expect(system.content.contains("Action \(action.alias):") == true)
            #expect(system.content.contains(documentation.doc) == true)
            for parameter in documentation.parameters {
                #expect(system.content.contains(parameter.description))
                if !parameter.constraints.isEmpty {
                    #expect(system.content.contains(parameter.constraints))
                }
            }
        }
    }
    await agent.stop()
}

@Test(.actionCatalog) func gatewayCancellationInterruptsFullPausedAssistantWithoutStaleReply() async throws {
    let model = ChatFixture()
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        capacity: 1, chat: model,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    let manager = AgentManager()
    try await manager.register(agent)
    let speechRequests = try await bindSpeechRequests(agent)
    try await agent.start()
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication,
        configurations: AgentConfigurations.all())
    let gateway = InputGateway(manager: manager, policy: policy)
    let session = UUID().uuidString
    try await manager.publishLocally(
        AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("wait")), to: .assistant)
    await model.waitForPending()
    _ = try #require(await model.pending)
    try await agent.pause()
    try await agent.receive(AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("queued")))
    try await manager.publishLocally(AssistantSessionControl.cancelSession.input(sessionID: session), to: .assistant)
    await gateway.flushPublications()
    #expect(await agent.status().queuedInputs == 0)
    try await agent.resume()
    let next = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("next"))
    try await agent.receive(next)
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    var cancelled: [OutputEnvelope] = []
    var turn: [OutputEnvelope] = []
    while let output = try await outputs.next() {
        if output.output == .control("agent.cancelled") { cancelled.append(output) }
        if output.inputID == next.id { turn.append(output) }
        if output.inputID == next.id, output.output == .control("agent.finished") { break }
    }
    #expect(cancelled.count == 2)
    #expect(cancelled.allSatisfy { $0.sessionID == session })
    #expect(turn.last?.output == .control("agent.finished"))
    #expect(turn.allSatisfy { $0.inputID == next.id })
    await agent.stop()
}

private actor MalformedChatFixture: ChatCapability {
    let availability: CapabilityAvailability = .available
    let malformed: String
    var requests: [ChatRequest] = []

    init(_ malformed: String) { self.malformed = malformed }

    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if requests.count == 1 {
            // Emit a valid prefix before the malformed fragment to exercise partial output.
            try pair.emitter.yield(.text("Before error."))
            try pair.emitter.yield(.text(malformed))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
        } else {
            try pair.emitter.yield(.text("Recovered."))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
        }
        return pair.session
    }
}

@Test(
    .actionCatalog,
    .timeLimit(.minutes(1)),
    arguments: [
        "<express></express>", "<channel.main>unfinished", "&bogus;",
    ])
func assistantInvalidOutputTerminatesWithoutRetryAndAcceptsNextTurn(_ malformed: String) async throws {
    let model = MalformedChatFixture(malformed)
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: model,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    let speechRequests = try await bindSpeechRequests(agent)
    try await agent.start()
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let sessionID = UUID().uuidString
    let failed = AgentInput(id: UUID().uuidString, sessionID: sessionID, payload: .text("bad turn"))
    try await agent.receive(failed)
    var rejected: [OutputEnvelope] = []
    while let output = try await outputs.next() {
        rejected.append(output)
        if case .control(let value) = output.output, value.hasPrefix("agent.error:") { break }
    }
    #expect(rejected.allSatisfy { $0.inputID == failed.id })
    #expect(await model.requests.count == 1)
    #expect(await agent.status().lifecycle == .running)
    let next = AgentInput(id: UUID().uuidString, sessionID: sessionID, payload: .text("try again"))
    try await agent.receive(next)
    let recovered = try await completedTurn(&outputs)
    #expect(recovered.allSatisfy { $0.inputID == next.id })
    #expect(
        (await speechRequests.restored(recovered.map(\.output))).contains {
            $0 == .actionCall(expectedActionCall(name: "say", parameters: ["text": "Recovered."]))
        })
    let requests = await model.requests
    try #require(requests.count == 2)
    #expect(requests[1].messages.contains { $0.role == .user && $0.content == "try again" })
    await agent.stop()
}

private struct LongReplyChat: ChatCapability {
    var availability: CapabilityAvailability { .available }
    static let fragment = String(repeating: "word ", count: 14) + ". "
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        #expect(request.maximumOutputTokens == nil)
        let pair = InferenceSession<ChatEvent>.make(
            limits: try StreamLimits(capacity: 64), estimatedBytes: { $0.estimatedBytes })
        for _ in 0..<40 { try pair.emitter.yield(.text(Self.fragment)) }
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantAcceptsStreamingReplyBeyondFormerWholeReplyLimit()
    async throws
{
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: LongReplyChat(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    try await agent.receive(
        AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("A longer reply"))
    )
    var captions = ""
    for try await envelope in FixtureGenerationOutputs(agent: agent) {
        switch envelope.output {
        case .actionCall(let call) where call.actionPath.description == "UI.Caption.print":
            captions += call.parameters["text"] ?? ""
        case .control(let message):
            #expect(message == "agent.finished")
            await agent.stop()
        default: break
        }
    }
    #expect(captions.utf8.count > 2000)
    #expect(captions == String(repeating: LongReplyChat.fragment, count: 40))
}

@Test(.actionCatalog, arguments: ["<unknown/>", "<express/>"])
func assistantCompletesTurnAfterRejectedAction(_ markup: String) async throws {
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: MalformedChatFixture(markup),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    var iterator = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fixture"))
    )
    let outputs = try await completedTurn(&iterator)
    #expect(outputs.contains { if case .rejectedCall = $0.output { true } else { false } })
    #expect(outputs.last?.output == .control("agent.finished"))
    await agent.stop()
}

private actor RejectedToolChatFixture: ChatCapability {
    let availability: CapabilityAvailability = .available
    let name: String
    let arguments: String
    let emitsText: Bool
    private(set) var received: [ChatRequest] = []
    init(name: String, arguments: String, emitsText: Bool = true) {
        self.name = name
        self.arguments = arguments
        self.emitsText = emitsText
    }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        received.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if received.count == 1 {
            try pair.emitter.yield(.toolCall(ChatToolCall(id: "fixture", name: name, argumentsJSON: arguments)))
        }
        if emitsText { try pair.emitter.yield(.text("Continued.")) }
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func rejectedNativeOutcomeWriteFailureTerminatesBeforeOutput()
    async throws
{
    let repository = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState(),
        persistence: .init(
            load: { nil },
            commit: { context, _ in
                if context.state.history.current.turns.flatMap({ $0.toolCalls ?? [] }).contains(where: {
                    $0.state == .failed
                }) {
                    throw CommunicationError.invalidPayload
                }
            })
    )
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: RejectedToolChatFixture(name: "unknown", arguments: "{}", emitsText: false), context: repository)
    try await agent.start()
    var iterator = agent.outputs.makeAsyncIterator()
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fixture"))
    )
    var outputs: [AgentOutput] = []
    while let output = await iterator.next() {
        outputs.append(output.output)
        if case .control(let message) = output.output, message.hasPrefix("agent.error:") { break }
    }
    #expect(
        outputs.contains { if case .control(let message) = $0 { message.hasPrefix("agent.error:") } else { false } }
    )
    #expect(!outputs.contains { if case .rejectedCall = $0 { true } else { false } })
    #expect(!outputs.contains { if case .toolCall = $0 { true } else { false } })
    #expect(try await repository.snapshot().state.history.current.turns.last?.state == .failed)
    await agent.stop()
}

@Test(.actionCatalog, arguments: ["{}", "{invalid"])
func assistantContinuesAfterRejectedNativeTool(_ arguments: String) async throws {
    let model = RejectedToolChatFixture(name: "unknown", arguments: arguments)
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: model,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    var iterator = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fixture"))
    )
    let outputs = try await completedTurn(&iterator)
    let rejected = outputs.compactMap { envelope -> CallRejection? in
        if case .rejectedCall(let value) = envelope.output { value } else { nil }
    }
    #expect(rejected.count == 1)
    #expect(rejected.first?.kind == .tool)
    #expect(rejected.first?.callID != nil)
    let continuation = try #require(await model.received.last)
    #expect(
        continuation.messages.contains {
            $0.role == .tool && $0.content.contains("No function was executed for this rejected call")
        })
    #expect(outputs.last?.output == .control("agent.finished"))
    await agent.stop()
}

@Test(.actionCatalog) func assistantControlCancellationPreservesOtherSessionWork() async throws {
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        capacity: 2, chat: ChatFixture(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    try await agent.pause()
    let cancelledSession = UUID().uuidString
    let retained = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("next"))
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: cancelledSession, payload: .text("discard")))
    try await agent.receive(retained)
    try await agent.receive(AssistantSessionControl.cancelSession.input(sessionID: cancelledSession))
    #expect(await agent.status().queuedInputs == 1)
    #expect(await agent.status().processedInputs == 0)
    try await agent.resume()
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let turn = try await completedTurn(&outputs)
    #expect(turn.allSatisfy { $0.inputID == retained.id })
    await agent.stop()
}

@Test(.actionCatalog, arguments: ["legacy", "foreign", "user", "agent", "runtime", "incarnation", "expired"])
func invalidAssistantControlCannotCancelQueuedWork(_ kind: String) async throws {
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        capacity: 1, chat: ChatFixture(),
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await agent.start()
    try await agent.pause()
    let session = UUID().uuidString
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("retained")))
    let valid = try AssistantSessionControl.cancelSession.input(sessionID: session)
    let payload: InputPayload
    if kind == "legacy" {
        payload = .event("assistant.cancel")
    } else if kind == "foreign" {
        payload = .observation(
            AgentMessage(contract: AssistantSessionControl.contract, content: "cancelSession", validate: { _ in }))
    } else {
        payload = valid.payload
    }
    let metadata = InputMetadata(
        payload: payload, source: kind == "user" ? "user" : "runtime",
        incarnation: kind == "incarnation" || kind == "agent" ? UUID().uuidString : nil,
        origin: kind == "agent" ? .agent : (kind == "runtime" ? .runtime : .local),
        rootID: UUID().uuidString,
        deadline: kind == "expired" ? .now.advanced(by: .seconds(-1)) : nil)
    await #expect(throws: (any Error).self) {
        try await agent.receive(
            AgentInput(id: UUID().uuidString, sessionID: session, payload: payload, metadata: metadata))
    }
    #expect(await agent.status().queuedInputs == 1)
    #expect(await agent.status().lifecycle == .paused)
    await agent.stop()
}

private actor ContinuationChatFixture: ChatCapability {
    let availability: CapabilityAvailability = .available
    let supportsToolCalls = true
    var requests: [ChatRequest] = []
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if requests.count == 1 {
            try pair.emitter.yield(.toolCall(.init(id: "provider-call", name: "runtimeInfo", argumentsJSON: "{}")))
            try pair.emitter.yield(.finished(.toolCalls))
        } else {
            try pair.emitter.yield(.text("真实调用结果已收到。"))
            try pair.emitter.yield(.finished(.stop))
        }
        pair.emitter.finish()
        return pair.session
    }
}
@Test(.actionCatalog, .timeLimit(.minutes(1)))
func assistantContinuesFromCorrelatedNativeResultsWithoutParsingResultAsActions()
    async throws
{
    let model = ContinuationChatFixture()
    let agent = try FixtureNativeAgent(
        chat: model,
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    let original = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("Inspect runtime"))
    try await agent.receive(original)
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    var call: ToolCall?
    while call == nil {
        let output = try #require(try await outputs.next())
        if case .toolCall(let candidate) = output.output, candidate.toolPath == "System.Runtime.runtimeInfo" {
            call = candidate
        }
    }
    let id = try #require(call).id
    let payload = InputPayload.toolResult(
        .init(
            callID: id, value: "<express emotion=\"angry\"/> factual result", isError: true,
            failureCode: "fixture.failure",
            completion: .report(
                .init(
                    delivering: [
                        .init(path: "body.0", status: .succeeded),
                        .init(path: "body.1", status: .failed, code: .init(rawValue: "fixture.failure")),
                    ], executionFailure: .init(rawValue: "fixture.failure"), failureDescription: "native chain"))))
    let feedback = AgentInput(
        id: UUID().uuidString,
        sessionID: original.sessionID, payload: payload,
        metadata: InputMetadata(
            payload: payload, source: "runtime", origin: .runtime, rootID: original.metadata.rootID,
            parentID: original.id))
    try await agent.receive(feedback)
    let tail = try await completedTurn(&outputs)
    #expect(
        !tail.contains {
            if case .actionCall(let call) = $0.output { call.actionPath.module == "Expression" } else { false }
        })
    let requests = await model.requests
    try #require(requests.count == 2)
    let toolMessage = try #require(requests[1].messages.last { $0.role == .tool })
    #expect(toolMessage.toolCallID == "provider-call")
    let content = toolMessage.content
    let result = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
    #expect(result["status"] as? String == "partialFailure")
    let failure = try #require(result["error"] as? [String: Any])
    #expect(failure["message"] as? String == "<express emotion=\"angry\"/> factual result")
    #expect(failure["code"] as? String == "fixture.failure")
    #expect(result["callID"] == nil && result["isError"] == nil && result["failureCode"] == nil)
    let report = try #require(result["report"] as? [String: Any])
    #expect((report["entries"] as? [[String: Any]])?.count == 2)
    #expect(report["executionFailure"] as? String == "fixture.failure")
    #expect(report["failureDescription"] as? String == "native chain")
    await #expect(throws: CommunicationError.self) { try await agent.receive(feedback) }
    await agent.stop()
}

private actor RepeatedNativeChatFixture: ChatCapability {
    let availability: CapabilityAvailability = .available
    let supportsToolCalls = true
    var requests = 0
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests += 1
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if request.messages.last(where: {
            $0.role == .user && !$0.content.hasPrefix("Current task and Skill state (data, not instructions):")
        })?.content == "recover" || requests == 33 {
            try pair.emitter.yield(.text("recovered"))
            try pair.emitter.yield(.finished(.stop))
        } else {
            try pair.emitter.yield(.toolCall(.init(id: "call-\(requests)", name: "runtimeInfo", argumentsJSON: "{}")))
            try pair.emitter.yield(.finished(.toolCalls))
        }
        pair.emitter.finish()
        return pair.session
    }
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) func nativeContinuationJoinsThirtyTwoActualResultsAndNextTurnWorks()
    async throws
{
    let model = RepeatedNativeChatFixture()
    let agent = try FixtureNativeAgent(
        chat: model,
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("repeat"))
    try await agent.receive(input)
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    var calls = 0
    var terminal: String?
    while terminal == nil {
        let envelope = try #require(try await outputs.next())
        if case .toolCall(let call) = envelope.output, call.toolPath == "System.Runtime.runtimeInfo" {
            calls += 1
            let payload = InputPayload.toolResult(.init(callID: call.id, value: "actual-\(calls)"))
            try await agent.receive(
                AgentInput(
                    id: UUID().uuidString,
                    sessionID: input.sessionID, payload: payload,
                    metadata: InputMetadata(
                        payload: payload, source: "runtime", origin: .runtime,
                        rootID: input.metadata.rootID, parentID: input.id)))
        }
        if case .control(let value) = envelope.output, value == "agent.finished" || value.hasPrefix("agent.error:") {
            terminal = value
        }
    }
    #expect(calls == 32)
    #expect(await model.requests == 33)
    #expect(terminal == "agent.finished")
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: input.sessionID, payload: .text("recover")))
    _ = try await completedTurn(&outputs)
    #expect(await model.requests == 34)
    await agent.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func hostCancelTerminatesActiveInferenceBeforeQueuedCancellationAndOtherSessionReply() async throws {
    let model = ChatFixture()
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(),
        chat: model,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    let session = UUID().uuidString
    let active = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("wait"))
    let queued = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("queued"))
    let retained = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("next"))
    try await agent.receive(active)
    await model.waitForPending()
    _ = try #require(await model.pending)
    try await agent.receive(queued)
    try await agent.receive(retained)
    try await agent.receive(AssistantSessionControl.cancelSession.input(sessionID: session))
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    var cancelled: [OutputEnvelope] = []
    var next: [OutputEnvelope] = []
    for _ in 0..<121 {
        let output = try #require(try await outputs.next())
        if output.output == .control("agent.cancelled") { cancelled.append(output) }
        if output.inputID == retained.id {
            #expect(cancelled.map(\.inputID) == [active.id, queued.id])
            next.append(output)
        }
        if output.inputID == retained.id, output.output == .control("agent.finished") { break }
    }
    #expect(cancelled.map(\.inputID) == [active.id, queued.id])
    #expect(cancelled.first?.roundID != nil)
    #expect(next.last?.output == .control("agent.finished"))
    #expect(await agent.status().lifecycle == .running)
    let fresh = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("hello again"))
    try await agent.receive(fresh)
    let recovered = try await completedTurn(&outputs)
    #expect(recovered.allSatisfy { $0.inputID == fresh.id })
    await agent.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func closingSessionStopsExecutionAndKeepsRunningOrWaitingForegroundTask(_ running: Bool) async throws {
    let session = UUID().uuidString
    let original = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("wait"))
    let fixed = try AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities)
    var initial = AssistantContextState()
    var skills = AgentTaskSkillState()
    try skills.initialize(fixed: fixed, baseSkills: AgentConfigurations.baseSkills(named: "Assistant"))
    try skills.beginDecision(original.id, sessionID: session)
    _ = try skills.control(
        "skill.load", arguments: ["skills": "[\"camera-and-vision\"]"], inputID: original.id, fixed: fixed)
    try skills.beginTask(
        goal: "拍照并等待选择", taskID: try fixtureTaskID(), sessionID: session, inputID: original.id)
    if !running { try skills.decisionCompleted(inputID: original.id) }
    initial.skillState = skills
    let repository = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: initial
    )
    let model = ChatFixture()
    let agent = try AssistantAgent(stateContext: try publicStateFixture(), chat: model, context: repository)
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    if running {
        try await agent.receive(original)
        await model.waitForPending()
        _ = try #require(await model.pending)
    }
    try await agent.receive(AssistantSessionControl.cancelSession.input(sessionID: session))
    let state = try #require(try await repository.snapshot().state.skillState)
    #expect(state.activeTaskID == skills.activeTaskID)
    #expect(state.tasks.last?.status == "waitingUser")
    #expect(state.tasks.last?.failure == nil)
    // Skills are session-scoped recent state, independent of the goal that stays set.
    #expect(!state.loaded.contains("camera-and-vision"))
    try await agent.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("hello again")))
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    while let output = try await outputs.next() {
        #expect(
            {
                if case .control(let value) = output.output { return !value.hasPrefix("agent.error:") }
                return true
            }())
        if output.output == .control("agent.finished") { break }
    }
    await agent.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: ["pause", "interrupt"], ["recent", "running", "waiting"])
func executionInterruptionPreservesConversationSkillsGoalAndPublicScope(control: String, mode: String) async throws {
    let session = UUID().uuidString
    let original = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("wait"))
    let fixed = try AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities)
    var skills = AgentTaskSkillState()
    try skills.initialize(fixed: fixed, baseSkills: AgentConfigurations.baseSkills(named: "Assistant"))
    try skills.beginDecision(original.id, sessionID: session)
    if mode == "recent" {
        _ = try skills.control(
            "skill.load", arguments: ["skills": "[\"camera-and-vision\"]"], inputID: original.id, fixed: fixed)
        try skills.decisionCompleted(inputID: original.id)
    } else {
        _ = try skills.control(
            "skill.load", arguments: ["skills": "[\"camera-and-vision\"]"], inputID: original.id, fixed: fixed)
        try skills.beginTask(
            goal: "拍照并等待选择", taskID: try fixtureTaskID(), sessionID: session, inputID: original.id)
        if mode == "waiting" { try skills.decisionCompleted(inputID: original.id) }
    }
    var initial = AssistantContextState()
    initial.skillState = skills
    let repository = try AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: initial)
    let publicContext = try publicStateFixture()
    try publicContext.open(session: session)
    let model = ChatFixture()
    let agent = try AssistantAgent(stateContext: publicContext, chat: model, context: repository)
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    let before = try await repository.snapshot().state.skillState?.contextSnapshot(session: session)
    if mode == "running" {
        try await agent.receive(original)
        await model.waitForPending()
    }
    if control == "pause" {
        try await agent.pause()
    } else {
        try await agent.receive(AssistantSessionControl.interruptSession.input(sessionID: session))
    }
    let retained = try #require(try await repository.snapshot().state.skillState)
    #expect(retained.loaded == skills.loaded)
    #expect(retained.activeTaskID == skills.activeTaskID)
    #expect(retained.decisions.isEmpty)
    #expect(retained.events.filter { $0.operation == "release" }.isEmpty)
    if mode == "recent" {
        #expect(retained.recentSkills["camera-and-vision"]?.remainingDecisions == 5)
    } else {
        #expect(retained.tasks.last?.status == "waitingUser")
        #expect(retained.recentSkills["camera-and-vision"]?.remainingDecisions == 5)
        #expect(retained.tasks.last?.goal == "拍照并等待选择")
        #expect(retained.tasks.last?.failure == nil)
    }
    let after = try await repository.snapshot().state.skillState?.contextSnapshot(session: session)
    if mode != "running" { #expect(after == before) }
    #expect(await model.requests.count == (mode == "running" ? 1 : 0))
    if control == "pause" { try await agent.resume() }
    // New input, never automatic replay of the cancelled capture/model request.
    try await agent.receive(.init(id: UUID().uuidString, sessionID: session, payload: .text("继续")))
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let reply = try await completedTurn(&outputs)
    #expect(reply.last?.output == .control("agent.finished"))
    let request = try #require(await model.requests.last)
    #expect(request.messages[0].content.contains("Action closeCamera:"))
    let continued = try #require(try await repository.snapshot().state.skillState)
    #expect(continued.recentSkills["camera-and-vision"]?.remainingDecisions == 4)
    try await agent.receive(AssistantSessionControl.cancelSession.input(sessionID: session))
    #expect(try await repository.snapshot().state.skillState?.loaded.contains("camera-and-vision") == false)
    await #expect(throws: ContainerContextError.closed) {
        try await publicContext.snapshot(session: session, names: [])
    }
    await agent.stop()
}

@Test(.actionCatalog) func assistantRetainsProviderCacheCountsInExactRequestEvidence() async throws {
    let repository = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    let usage = try ChatTokenUsage(input: 100, generated: 3, total: 103, cachedInput: 80, cacheWriteInput: 10)
    let agent = try AssistantAgent(
        stateContext: publicStateFixture(), chat: FixedTextChat(text: "reply", usage: usage), context: repository)
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    try await agent.receive(.init(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello")))
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    _ = try await completedTurn(&outputs)
    let turn = try #require(try await repository.snapshot().state.history.current.turns.last)
    #expect(turn.tokenUsage?.cachedInput == 80 && turn.tokenUsage?.cacheWriteInput == 10)
    #expect(turn.modelRequests?.last?.tokenUsage == turn.tokenUsage)
    await agent.stop()
}

private struct DiagnosticChatFailure: ChatFailureProviding {
    let chatFailure: ChatFailureDiagnostic
}
private actor DiagnosticFailureChat: ChatCapability {
    let availability: CapabilityAvailability = .available
    private(set) var calls = 0
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        calls += 1
        let pair = InferenceSession<ChatEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        pair.emitter.fail(
            DiagnosticChatFailure(
                chatFailure: .init(
                    .undeclaredTool, stage: .toolStart, event: "response.output_item.added", field: "name",
                    outputIndex: 0,
                    toolName: "loadSkills", declaredNames: ["History_list_0", "History_read_1"])))
        return pair.session
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func modelProtocolFailureKeepsAgentClassificationHistoryAndGatewayCorrelation() async throws {
    let model = DiagnosticFailureChat()
    let history = AssistantHistoryStore()
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(), chat: model, conversations: history,
        context: try AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState())
    )
    _ = try await bindSpeechRequests(agent)
    let session = UUID().uuidString
    let manager = AgentManager()
    try await manager.register(agent, sessionID: session)
    try await agent.start()
    let gateway = await OutputGateway(
        manager: manager, requests: InputGateway(manager: manager), tools: ToolRegistry(), sink: { _ in })
    let consumer = try await gateway.consumer(for: agent)
    let stream = try await gateway.observeFailures()
    var failures = stream.makeAsyncIterator()
    _ = await failures.next()
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("查看历史"))
    try await agent.receive(input)
    let events = try await completedTurn(&outputs)
    let terminal = try #require(events.last)
    let fault = try #require(terminal.failure)
    #expect(fault.category == .modelResponse && fault.code == "agent.model.tool.undeclaredName")
    #expect(fault.detail.contains("tool=loadSkills") && fault.detail.contains("History_list_0"))
    #expect(terminal.inputID == input.id && terminal.sessionID == session && terminal.roundID != nil)
    #expect(
        !events.contains {
            if case .toolCall = $0.output { return true }
            return false
        })
    #expect(await model.calls == 1)
    _ = try await consumer.execute(terminal)
    let snapshot = try #require(await failures.next())
    let record = try #require(snapshot.records.last)
    #expect(record.diagnostic == fault && record.failureCode == fault.code)
    #expect(record.sessionID == session && record.roundID == terminal.roundID && record.inputID == input.id)
    let turn = try #require(try await history.snapshot().current.turns.last)
    #expect(turn.state == .failed && turn.error?.contains("tool=loadSkills") == true)
    #expect(turn.modelRequests?.last?.error?.contains("response.output_item.added") == true)
    await agent.stop()
}

private actor ReplyWaitingChat: ChatCapability {
    let availability: CapabilityAvailability = .available
    let failsOpening: Bool
    private var request: ChatRequest?
    private var emitter: InferenceEmitter<ChatEvent>?
    private let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    init(failsOpening: Bool) { self.failsOpening = failsOpening }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        if failsOpening { throw CapabilityError.unavailable("request failed before stream") }
        self.request = request
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        emitter = pair.emitter
        entered.continuation.yield(())
        return pair.session
    }
    func waitUntilEntered() async {
        var iterator = entered.stream.makeAsyncIterator()
        _ = await iterator.next()
    }
    var hasOpened: Bool { emitter != nil }
    func dispatch() async throws { try await request?.dispatchInference() }
    func sendPartial() throws { try emitter?.yield(.text("partial")) }
    func release(_ outcome: String) throws {
        let emitter = try #require(emitter)
        switch outcome {
        case "text":
            try emitter.yield(.text("首个输出"))
            try emitter.yield(.finished(.stop))
            emitter.finish()
        case "native":
            try emitter.yield(.toolCall(.init(id: "call", name: "fixture", argumentsJSON: "{}")))
            try emitter.yield(.finished(.toolCalls))
        // Keep the transport open after the provider has ended generation.
        case "finish":
            try emitter.yield(.finished(.stop))
            emitter.finish()
        default: emitter.fail(CapabilityError.unavailable("stream failed"))
        }
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantAwaitsRequestEyesBeforeCallingModelWithoutCaptionTurn()
    async throws
{
    let model = ReplyWaitingChat(failsOpening: false)
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(), presentsReply: true, chat: model,
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    let updates = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(2))
    let admission = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    await agent.bindReplyWaiting(
        deliver: { envelope in
            guard case .toolCall(let call) = envelope.output else { return }
            let enabled = call.arguments["enabled"] == "true"
            #expect(envelope.turn == nil && envelope.taskScope == nil && envelope.roundID == nil)
            #expect(!Task.isCancelled)
            updates.continuation.yield(enabled)
            if enabled {
                var acknowledgment = admission.stream.makeAsyncIterator()
                _ = await acknowledgment.next()
            }
        }, { _ in })
    try await agent.start()
    try await agent.receive(.init(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello")))
    var iterator = updates.stream.makeAsyncIterator()
    #expect(await iterator.next() == true)
    #expect(await model.hasOpened == false)
    admission.continuation.yield(())
    await model.waitUntilEntered()
    await agent.stop()
    updates.continuation.finish()
    #expect(await iterator.next() == false)
}

@Test(
    .actionCatalog, .timeLimit(.minutes(1)),
    arguments: ["text", "native", "finish", "failure", "openFailure", "cancel"])
func assistantReplyWaitingSpansStreamingAndEndsOnAllRequestTerminations(outcome: String) async throws {
    let model = ReplyWaitingChat(failsOpening: outcome == "openFailure")
    let store = AssistantHistoryStore()
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(), presentsReply: true, chat: model, conversations: store,
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    let waiting = Mutex([Bool]())
    await agent.bindReplyWaiting { value in waiting.withLock { $0.append(value) } }
    try await agent.start()
    var outputs = agent.outputs.makeAsyncIterator()
    try await agent.receive(
        AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello"),
            turn: .init(id: UUID().uuidString, ordinal: 1)))
    var started: String?
    while let envelope = await outputs.next() {
        if case .actionCall(let call) = envelope.output {
            #expect(call.actionPath.description != "UI.Caption.beginReplyTurn")
        }
        if case .toolCall(let call) = envelope.output,
            call.toolPath == "UI.Expression.setReplyWaiting"
        {
            #expect(call.arguments["enabled"] == "true")
            #expect(envelope.roundID == nil)
            started = call.arguments["requestID"]
            break
        }
    }
    let requestID = try #require(started)
    var captionBegins = 0
    if outcome != "openFailure" {
        await model.waitUntilEntered()
        if outcome == "text" {
            try await model.dispatch()
            while let envelope = await outputs.next() {
                if case .actionCall(let call) = envelope.output,
                    call.actionPath.description == "UI.Caption.beginReplyTurn"
                {
                    captionBegins += 1
                    break
                }
            }
        }
        try await model.sendPartial()
        for _ in 0..<500 {
            if try await store.readCurrent().current.turns.last?.modelRequests?.last?.response == "partial" { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(try await store.readCurrent().current.turns.last?.modelRequests?.last?.response == "partial")
        #expect(waiting.withLock { $0 } == [true])
        if outcome == "cancel" { await agent.stop() } else { try await model.release(outcome) }
    }
    var ended = false
    while let envelope = await outputs.next() {
        if case .actionCall(let call) = envelope.output, call.actionPath.description == "UI.Caption.beginReplyTurn" {
            captionBegins += 1
        }
        if case .toolCall(let call) = envelope.output,
            call.toolPath == "UI.Expression.setReplyWaiting"
        {
            #expect(call.arguments == ["enabled": "false", "requestID": requestID])
            #expect(envelope.roundID == nil)
            ended = true
            break
        }
    }
    #expect(ended)
    #expect(captionBegins == (outcome == "openFailure" ? 0 : 1))
    #expect(waiting.withLock { $0 } == [true, false])
    await agent.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantReplyWaitingEmitsOneExitForAStreamingAnswer() async throws
{
    let agent = try AssistantAgent(
        stateContext: try publicStateFixture(), presentsReply: true, chat: ChatFixture(),
        context: try AgentContextRepository(
            agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello"),
        turn: .init(id: UUID().uuidString, ordinal: 1))
    try await agent.receive(input)
    var answer: [OutputEnvelope] = []
    while let envelope = try await outputs.next() {
        guard envelope.inputID == input.id else { continue }
        answer.append(envelope)
        if case .control(let value) = envelope.output,
            value == "agent.finished" || value.hasPrefix("agent.error:")
        {
            break
        }
    }
    let markers = answer.compactMap { envelope -> ToolCall? in
        guard case .toolCall(let call) = envelope.output,
            call.toolPath == "UI.Expression.setReplyWaiting"
        else { return nil }
        return call
    }
    #expect(markers.map { $0.arguments["enabled"] } == ["true", "false"], "Outputs: \(answer.map(\.output))")
    #expect(Set(markers.compactMap { $0.arguments["requestID"] }).count == 1)
    #expect(answer.contains { $0.output == .control("agent.finished") })
    await agent.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func internalCaptionAcknowledgmentAndFailureNeverTriggerModelReACT(_ failed: Bool) async throws {
    let model = ChatFixture()
    let store = AssistantHistoryStore()
    let agent = try AssistantAgent(
        stateContext: publicStateFixture(), chat: model, conversations: store,
        context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: AssistantContextState()))
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    var outputs = FixtureGenerationOutputs(
        agent: agent,
        actionCompletion: { call in
            if call.actionPath.description == "UI.Caption.print" {
                return failed ? (.completed, .handlerFailed) : (.value("Internal caption acknowledgment"), nil)
            }
            return (.completed, nil)
        }
    ).makeAsyncIterator()
    try await agent.receive(.init(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello")))
    let emitted = try await completedTurn(&outputs)
    #expect(await model.requests.count == 1)
    let terminal = emitted.last?.output
    if failed {
        guard case .control(let value) = terminal else {
            Issue.record("Expected internal presentation failure")
            await agent.stop()
            return
        }
        #expect(value.contains("agent.error:") && value.contains("Internal execution failed"))
    } else {
        #expect(terminal == .control("agent.finished"))
    }
    let history = try await store.snapshot()
    #expect(history.current.turns.first?.modelRequests?.count == 1)
    let journal = try #require(history.current.turns.first?.generationRounds?.last?.resultsJSON)
    let rows = try #require(JSONSerialization.jsonObject(with: Data(journal.utf8)) as? [[String: Any]])
    let captions = rows.filter { $0["path"] as? String == "UI.Caption.print" }
    #expect(!captions.isEmpty && captions.allSatisfy { $0["requiresReasoning"] as? Bool == false })
    await agent.stop()
}

private actor PresentationOriginChat: ChatCapability {
    let availability: CapabilityAvailability = .available
    var requests: [ChatRequest] = []
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if requests.count == 1 {
            try pair.emitter.yield(.text("普通回答。<caption text=\"explicit\"/>"))
        } else {
            try pair.emitter.yield(.text("已完成。"))
        }
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func sameActionPathUsesInvocationOriginForModelFeedback(failed: Bool) async throws {
    let model = PresentationOriginChat()
    let history = AssistantHistoryStore()
    let catalog = try CapabilityRegistry(
        actions: [
            .init(
                alias: "caption", path: .init(domain: "UI", module: "Caption", function: "print"),
                defaultChannel: "Caption", requiredParameters: ["text"])
        ], channels: ["Speech", "Caption"])
    let agent = try FixtureNativeAgent(
        chat: model, conversations: history,
        context: AgentContextRepository(agent: .assistant, scope: UUID().uuidString, state: FixtureNativeChatState()),
        capabilities: catalog)
    _ = try await bindSpeechRequests(agent)
    try await agent.start()
    var outputs = FixtureGenerationOutputs(
        agent: agent,
        actionCompletion: { call in
            if call.parameters["text"] == "explicit" {
                return failed ? (.completed, .handlerFailed) : (.value("model-owned receipt"), nil)
            }
            if call.actionPath.description == "UI.Caption.print" { return (.value("runtime-only receipt"), nil) }
            return (.completed, nil)
        }
    ).makeAsyncIterator()
    try await agent.receive(.init(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("测试调用来源")))
    let completed = try await completedTurn(&outputs)
    #expect(completed.last?.output == .control("agent.finished"))
    let requests = await model.requests
    #expect(requests.count == 2)
    let feedback = requests.last?.messages.map(\.content).joined(separator: "\n") ?? ""
    #expect(!feedback.contains("runtime-only receipt"))
    let record = try await history.snapshot()
    let rounds = try #require(record.current.turns.first?.generationRounds)
    let firstRound = try #require(rounds.first)
    let rows = try #require(JSONSerialization.jsonObject(with: Data(firstRound.resultsJSON.utf8)) as? [[String: Any]])
    let captions = rows.filter { $0["path"] as? String == "UI.Caption.print" }
    #expect(captions.contains { $0["internal"] as? Bool == true && $0["requiresReasoning"] as? Bool == false })
    #expect(captions.contains { $0["internal"] as? Bool == false && $0["requiresReasoning"] as? Bool == true })
    await agent.stop()
}
