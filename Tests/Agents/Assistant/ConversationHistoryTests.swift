import Actions
import AgentCore
import Foundation
import GRDB
@_spi(ModelManagement) import ModelKit
import StorageChat
import StorageCore
import StorageFiles
import StorageMedia
import StorageTasks
import Testing

@testable import Agents
@testable import ModelKitOpenAI
@testable import StorageSQLite

@Test(.actionCatalog) func legacyContinuationRestoresOnlySettledActionFacts() throws {
    let templates = try AgentPrompts.load(named: "Assistant")
    let first = AssistantModelRequest(
        id: "first", input: "Execution observations (data, not instructions): user text", requestJSON: "[]")
    let next = AssistantModelRequest(id: "next", input: "old mixed tool and action output", requestJSON: "[]")
    var turn = AssistantRecord(
        id: "original", date: Date(), user: first.input, request: [], model: "fixture", maximumOutputTokens: nil,
        temperature: 0)
    turn.modelRequests = [first, next]
    turn.generationRounds = [
        .init(
            id: first.id,
            resultsJSON:
                #"[{"callID":"secret","path":"Camera.takePhoto","protocol":"action","internal":false,"requiresReasoning":true,"status":"succeeded","result":"photo-42"}]"#
        )
    ]
    let user = try AssistantHistoryProjection.messages(for: first, templates: templates, turn: turn)
    #expect(user.first?.role == .user && user.first?.content == first.input)
    let restored = try AssistantHistoryProjection.messages(for: next, templates: templates, turn: turn)
    let facts = try #require(restored.first)
    #expect(facts.role == .system && facts.content.contains("photo-42"))
    #expect(!facts.content.contains("secret") && !restored.contains { $0.role == .user })
}

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func interruptedReplyPromptAndHistoryUseTheSameLocalizedMarker(language: String) throws {
    try AgentPrompts.$language.withValue(language) {
        let templates = try AgentPrompts.load(named: "Assistant")
        let marker = try templates.render("replyInterruptedMarker")
        let decoded = try JSONDecoder().decode([String: Bool].self, from: Data(marker.utf8))
        #expect(decoded == ["replyInterrupted": true])

        let instructions = try AgentPrompts.assistantInput()
        #expect(instructions.contains("`\(marker)`"))
        if language == "zh-Hans" {
            #expect(instructions.contains("自然文本 token 需要播报和关联字幕都完成"))
            #expect(instructions.contains("执行观察提供具体动作的返回值或执行异常"))
        } else {
            #expect(instructions.contains("A text token requires both playback and its associated caption"))
            #expect(
                instructions.contains(
                    "A separate system message with Observations reports returned values and execution errors"))
        }

        var request = AssistantModelRequest(id: "round", input: "input", requestJSON: "[]")
        request.response = "Retained text."
        let ordinary = try AssistantHistoryProjection.messages(for: request, templates: templates)
        #expect(ordinary.last?.content == request.response)
        request.replyTruncation = .init(roundID: request.id, completedCallIDs: ["action"])
        request.generatedResponse = "Retained text. Unexecuted tail."
        let interrupted = try AssistantHistoryProjection.messages(for: request, templates: templates)
        #expect(interrupted.map(\.role) == [.user, .assistant, .system])
        #expect(interrupted[1].content == request.response && interrupted.last?.content == marker)

        request.response = ""
        for native in [false, true] {
            let empty = try AssistantHistoryProjection.messages(
                for: request, nativeHistory: native, templates: templates)
            #expect(
                empty.map(\.role) == [.user, .assistant, .system] && empty[1].content.isEmpty
                    && empty.last?.content == marker)
        }
        var call = ModelToolCall(id: "id", providerID: "call", name: "read", argumentsJSON: "{}")
        call.state = .completed
        call.output = "result"
        request.toolCalls = [call]
        let paired = try AssistantHistoryProjection.messages(for: request, templates: templates)
        #expect(paired.map(\.role) == [.user, .assistant, .system, .assistant, .tool])
        #expect(paired[2].content == marker && paired[3].toolCalls.first?.id == paired[4].toolCallID)
        request.replyTruncation = nil
        request.toolCalls = []
        request.response = marker
        let echoed = try AssistantHistoryProjection.messages(for: request, templates: templates)
        #expect(echoed.map(\.role) == [.user])
        request.response = "Retained text." + marker
        #expect(
            try AssistantHistoryProjection.messages(for: request, templates: templates).last?.content
                == "Retained text.")
    }
}

@Test(.actionCatalog) func completeRetainedTextStillRecordsTheInterruption() async throws {
    let database = try SQLiteRepositories.temporary()
    let records = try AssistantRecordStore(
        repository: database.assistantMessages,
        conversations: database.assistantConversations, logs: database.logs)
    let store = AssistantHistoryStore(records: records)
    let id = UUID().uuidString
    let request = UUID().uuidString
    let text = "<Expression.express emotion=\"smile\"/>"
    _ = try await store.admitUserInput(id: id, user: "Start", model: "Fixture")
    try await store.beginModelRequest(.init(id: request, input: "Start", requestJSON: "[]"), for: id)
    try await store.append(text, to: id)
    try await store.finish(id, state: .completed)
    let marker = AssistantReplyTruncation(roundID: request, completedCallIDs: ["action"])
    #expect(
        try await store.recordReplyTruncation(
            marker, fragments: [0..<text.utf8.count], inputID: id, requestID: request) == text)
    let reopened = try await AssistantHistoryStore(records: records).readCurrent()
    let saved = try #require(reopened.current.turns.first?.modelRequests?.first)
    #expect(saved.response == text && saved.generatedResponse == text)
    #expect(saved.replyTruncation == marker && saved.state == .interrupted)
}

@Test(.actionCatalog, arguments: [false, true])
func assistantReplyMarkerPersistsOnlyInModelRequestLog(legacy: Bool) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    let database = try SQLiteRepositories(url: url)
    defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
    let records = try AssistantRecordStore(
        repository: database.assistantMessages,
        conversations: database.assistantConversations, logs: database.logs)
    let store = AssistantHistoryStore(records: records)
    let marker = #"{"replyInterrupted":true}"#
    let input = "interrupted reply"
    let reply = "Audible text."
    let sent = String(decoding: try JSONEncoder().encode([ChatMessage(role: .system, content: marker)]), as: UTF8.self)
    _ = try await store.admitUserInput(id: input, user: "Start", model: "Fixture")
    try await store.beginModelRequest(.init(id: "round", input: "Start", requestJSON: "[]"), for: input)
    try await store.append(reply + marker, to: input)
    try await store.finish(input, state: .completed)
    _ = try await store.recordReplyTruncation(
        .init(roundID: "round", completedCallIDs: ["speak"]), fragments: [0..<reply.utf8.count],
        inputID: input, requestID: "round")
    _ = try await store.admitUserInput(id: "next", user: "Continue", model: "Fixture")
    try await store.beginModelRequest(.init(id: "next-round", input: "Continue", requestJSON: sent), for: "next")
    try await store.append("Continued.", to: "next")
    try await store.finish("next", state: .completed)
    if legacy {
        try database.database.write { db in
            // Recreate the legacy task-specific schema around the persisted chat rows.
            try db.execute(
                sql: """
                    DROP TABLE agent_tasks;
                    CREATE TABLE assistant_tasks(id INTEGER PRIMARY KEY);
                    INSERT INTO assistant_tasks VALUES(1);
                    ALTER TABLE assistant_messages ADD COLUMN task_id INTEGER REFERENCES assistant_tasks(id) ON DELETE SET NULL;
                    UPDATE assistant_messages SET task_id=1;
                    CREATE INDEX assistant_message_task ON assistant_messages(task_id,position,id);
                    DROP INDEX single_writer_scope;
                    ALTER TABLE writer_request_scopes RENAME TO writer_executions;
                    ALTER TABLE writer_executions RENAME COLUMN run_state TO task_state;
                    ALTER TABLE writer_executions RENAME COLUMN runtime_failure_json TO failure_json;
                    ALTER TABLE writer_executions ADD COLUMN pending_question_id TEXT REFERENCES agent_messages(id);
                    ALTER TABLE writer_executions ADD COLUMN pending_question_json TEXT;
                    ALTER TABLE writer_executions ADD COLUMN result_json TEXT CHECK(result_json IS NULL OR json_valid(result_json));
                    ALTER TABLE writer_executions ADD COLUMN request_goal TEXT NOT NULL DEFAULT '';
                    CREATE UNIQUE INDEX single_writer_execution ON writer_executions((1)) WHERE retirement IN ('pending','failed');
                    PRAGMA user_version = 20261123;
                    """)
            try db.execute(
                sql: """
                    UPDATE assistant_messages SET assistant_response_json = json_set(
                        assistant_response_json, '$.replyTruncation.markerText', ?, '$.text', ?, '$.generatedResponse', ?
                    ) WHERE json_extract(assistant_response_json, '$.id') = 'round'
                    """, arguments: [marker, reply + marker, reply + marker])
        }
    }
    try await database.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    try reopened.database.read { db throws -> Void in
        #expect(try !db.tableExists("assistant_tasks"))
        #expect(try !db.tableExists("writer_executions"))
        #expect(try db.tableExists("writer_request_scopes"))
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agent_tasks") == 0)
        let row = try #require(
            try Row.fetchOne(
                db,
                sql: """
                    SELECT json_extract(assistant_response_json, '$.text') AS text,
                           json_extract(assistant_response_json, '$.generatedResponse') AS generated,
                           json_extract(assistant_response_json, '$.replyTruncation.completedCallIDs[0]') AS completed,
                           json_type(assistant_response_json, '$.replyTruncation.markerText') AS marker_type
                    FROM assistant_messages WHERE json_extract(assistant_response_json, '$.id') = 'round'
                    """))
        #expect(row["text"] as String == reply)
        #expect(row["generated"] as String == reply)
        #expect(row["completed"] as String == "speak")
        #expect(row["marker_type"] as String? == nil)
        #expect(
            try String.fetchOne(
                db,
                sql: """
                    SELECT json_extract(generation_meta_json, '$.requestJSON')
                    FROM model_request_log WHERE invocation_id = 'next-round'
                    """) == sent)
    }
    try await reopened.shutdown()
}

private actor LiveTitleChatProbe: ChatCapability {
    let provider: OpenAIChat
    var request: ChatRequest?
    let timing = ChatTiming()
    init(provider: OpenAIChat) { self.provider = provider }
    var availability: CapabilityAvailability { .available }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        var sampled = request
        sampled.timing = timing
        self.request = sampled
        return try await provider.chat(sampled)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["HARNESS_LIVE_CHAT"] == "1"))
func liveCloudTitleUsesProductionGenerator() async throws {
    let environment = ProcessInfo.processInfo.environment
    let endpoint = try #require(environment["HARNESS_LIVE_CHAT_URL"])
    let key = try #require(environment["HARNESS_LIVE_CHAT_KEY"])
    let model = try #require(environment["HARNESS_LIVE_CHAT_MODEL"])
    let configuration = try OpenAIChatConfiguration(
        baseURL: OpenAIChatConfiguration.endpoint(endpoint), apiKey: key, model: model)
    let context = try ModelContext(loadGate: ModelLoadGate(maximumConcurrentLoads: 4), maximumLoadWaiters: 32)
    let provider = try OpenAIChat(context: context, configuration: configuration)
    let probe = LiveTitleChatProbe(provider: provider)
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    _ = try await store.beginFixture(
        id: id, user: "请介绍如何拍摄室内人像照片，安排补光与人物姿态。", system: "fixture", model: "synthetic")
    try await store.append("可使用窗边柔光，保持背景简洁并调整人物角度。", to: id)
    try await store.finish(id, state: .completed)
    let conversation = try #require(try await store.startNew())
    do {
        let title = try await ConversationTitleGenerator.summarize(conversation, using: probe)
        #expect(!title.isEmpty && title.count <= 80 && !title.contains("\n"))
        print(
            "LIVE_TITLE model=\(model) success=true title_characters=\(title.count) ttft=\(String(describing: probe.timing.snapshot?.firstTokenLatency))"
        )
        try await context.unload()
        let sampled = try #require(await probe.request)
        let http = try configuration.request(sampled)
        let encoded = try #require(http.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect((body["reasoning"] as? [String: String])?["effort"] == "none")
        #expect(body["enable_thinking"] as? Bool == false)
        #expect(body["max_output_tokens"] as? Int == 64)
        // A separate explicit probe checks the same synthetic request's server-side thinking metadata.
        let (data, response) = try await URLSession.shared.data(for: http)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        try #require(data.count <= 65536)
        var reasoningTokens: Int?
        var reasoningEvents = 0
        var completed = false
        for line in String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
        where line.hasPrefix("data:") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
            else { continue }
            if (object["type"] as? String)?.hasPrefix("response.reasoning_text.") == true { reasoningEvents += 1 }
            if object["type"] as? String == "response.completed", let terminal = object["response"] as? [String: Any] {
                completed = terminal["status"] as? String == "completed"
                let usage = terminal["usage"] as? [String: Any]
                reasoningTokens = (usage?["output_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? Int
            }
        }
        #expect(completed && reasoningEvents == 0 && reasoningTokens == 0)
        print(
            "LIVE_TITLE wire_completed=\(completed) reasoning_events=\(reasoningEvents) reasoning_tokens=\(String(describing: reasoningTokens))"
        )
    } catch {
        try await context.unload()
        print(
            "LIVE_TITLE model=\(model) error=\(error) ttft=\(String(describing: probe.timing.snapshot?.firstTokenLatency))"
        )
        let request = try #require(await probe.request)
        let (data, response) = try await URLSession.shared.data(for: configuration.request(request))
        print("LIVE_TITLE diagnostic_status=\((response as? HTTPURLResponse)?.statusCode ?? 0)")
        if data.count <= 65536 {
            var types: Set<String> = []
            for line in String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
            where line.hasPrefix("data:") {
                guard
                    let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
                else { continue }
                if let type = object["type"] as? String { types.insert(type) }
                if let terminal = object["response"] as? [String: Any],
                    ["response.completed", "response.incomplete", "response.failed"].contains(
                        object["type"] as? String ?? "")
                {
                    let details = [
                        "status": terminal["status"] ?? "missing", "usage": terminal["usage"] ?? [:],
                        "incomplete_details": terminal["incomplete_details"] ?? [:],
                    ]
                    let encoded = try JSONSerialization.data(withJSONObject: details, options: [.sortedKeys])
                    print(
                        "LIVE_TITLE terminal=\(String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: key, with: "[REDACTED]"))"
                    )
                }
            }
            print("LIVE_TITLE event_types=\(types.sorted())")
        }
        throw error
    }
}

private func journal(at url: URL) throws -> AssistantHistoryStore {
    AssistantHistoryStore(records: try testConversationRecords(directory: url.deletingLastPathComponent()))
}

@Test(.actionCatalog) func conversationJournalRestoresBusinessInputAndMarksInterruptedGeneration() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("history.json")
    let first = try journal(at: url)
    let id = UUID().uuidString
    let original = "  用户原文\n串行执行  "
    let request = try await first.beginFixture(id: id, user: original, system: "system", model: "gpt-4.1")
    #expect(request.request.last?.content == original)
    try await first.append("<wait>\n", to: id)
    try await first.append("hello &amp; world", to: id)
    let recovered = try await journal(at: url).snapshot()
    let turn = try #require(recovered.current.turns.first)
    #expect(turn.user == original && recovered.current.turns.last?.user == original)
    #expect(turn.response.isEmpty)
    #expect(turn.raw.isEmpty)
    #expect(turn.request.isEmpty)
    #expect(turn.state == .interrupted)
    #expect(recovered.current.summaryTitle == nil)
}

@Test(.actionCatalog) func contextUsesTenTerminalRoundsAndNewConversationIsIsolated() async throws {
    let store = AssistantHistoryStore()
    for index in 0..<12 {
        let id = UUID().uuidString
        _ = try await store.beginFixture(id: id, user: "question \(index)", system: "system", model: "fixture")
        try await store.beginModelRequest(
            .init(id: UUID().uuidString, input: "question \(index)", requestJSON: "[]"), for: id)
        try await store.append("answer \(index)", to: id)
        try await store.finish(id, state: .completed, reason: "stop")
    }
    let failed = UUID().uuidString
    _ = try await store.beginFixture(id: failed, user: "failed question", system: "system", model: "fixture")
    try await store.append("<wait/>", to: failed)
    try await store.finish(failed, state: .failed, error: "bad syntax")
    let id = UUID().uuidString
    let request = try await store.beginFixture(id: id, user: "next", system: "new system", model: "fixture")
    try #require(request.request.count == 22)
    #expect(request.request[1].content == "question 3")
    #expect(request.request[18].content == "answer 11")
    #expect(request.request.contains { $0.content == "<wait/>" })
    await #expect(throws: AssistantHistoryError.busy) { try await store.startNew() }
    try await store.finish(id, state: .cancelled)
    let past = try #require(try await store.startNew())
    #expect(past.turns.count == 14 && past.archivedAt != nil)
    let fresh = try await store.beginFixture(
        id: UUID().uuidString, user: "fresh", system: "system", model: "fixture")
    #expect(fresh.request.count == 2)
    try await store.setTitle("A summarized topic", for: past.id)
    let snapshot = try await store.snapshot()
    #expect(snapshot.current.turns.last?.user == "fresh" && snapshot.current.summaryTitle == nil)
    #expect(snapshot.past.first?.summaryTitle == "A summarized topic")
    try await store.deleteArchived(past.id)
    #expect(try await store.snapshot().past.isEmpty)
}

@Test(.actionCatalog) func largeResponseIsPreservedAndAdmissionFailureDoesNotOverwriteJournal() async throws {
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "original", system: "system", model: "fixture")
    let prefix = String(repeating: "x", count: 262144)
    try await store.append(prefix, to: id)
    try await store.append("x", to: id)
    try await store.finish(id, state: .completed)
    #expect(try await store.snapshot().current.turns.first?.raw == prefix + "x")
    await #expect(throws: AssistantHistoryError.invalidRecord) {
        try await store.beginFixture(
            id: UUID().uuidString, user: String(repeating: "x", count: 4097), system: "system",
            model: "fixture")
    }
    #expect(try await store.snapshot().current.turns.count == 1)
}

private actor HistoryModel: ChatCapability {
    let availability: CapabilityAvailability = .available
    let text: String
    let leaveOpen: Bool
    let finishReason: ChatEvent.FinishReason
    var requests: [ChatRequest] = []
    init(_ text: String, leaveOpen: Bool = false, finishReason: ChatEvent.FinishReason = .stop) {
        self.text = text
        self.leaveOpen = leaveOpen
        self.finishReason = finishReason
    }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.text(text))
        if !leaveOpen {
            try pair.emitter.yield(.finished(finishReason))
            pair.emitter.finish()
        }
        return pair.session
    }
}

@Test(.actionCatalog) func assistantRecordsMalformedOutputBeforeParsingAndContextSurvivesNewInstance() async throws {
    let store = AssistantHistoryStore()
    let model = HistoryModel("<wait x='1'>")
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: model, conversations: store,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await agent.start()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("请串行"))
    try await agent.receive(input)
    var iterator = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let output = try #require(try await iterator.next())
    guard case .control(let message) = output.output else {
        Issue.record("Expected error")
        return
    }
    #expect(message.hasPrefix("agent.error:"))
    let turn = try #require(try await store.snapshot().current.turns.first)
    #expect(turn.user == "请串行" && turn.state == .failed)
    #expect(turn.raw == "<wait x='1'>")
    #expect(await model.requests.count == 1)
    #expect(turn.modelRequests?.allSatisfy { $0.state == .failed && $0.response == "<wait x='1'>" } == true)
    #expect(turn.error != nil)
    await agent.stop()
}

@Test(.actionCatalog) func cancellationPersistsReceivedTextBeforeStoppingProducer() async throws {
    let store = AssistantHistoryStore()
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: HistoryModel("partial", leaveOpen: true), conversations: store,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await agent.start()
    try await agent.receive(
        AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("original")))
    try await openFixtureRound(agent)
    for _ in 0..<10000 {
        if let snapshot = try? await store.snapshot(), snapshot.current.turns.first?.raw == "partial" { break }
        await Task.yield()
    }
    await agent.stop()
    let turn = try #require(try await store.snapshot().current.turns.first)
    #expect(turn.raw == "partial" && turn.state == .cancelled)
}

@Test(.actionCatalog) func titleGenerationIsSeparateAndStoredOnlyOnArchivedConversation() async throws {
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "Compare channel and wait", system: "system", model: "fixture")
    try await store.append("Some answer", to: id)
    try await store.finish(id, state: .completed)
    let archived = try #require(try await store.startNew())
    let model = HistoryModel("Channel and wait coordination")
    let title = try await ConversationTitleGenerator.summarize(archived, using: model)
    try await store.setTitle(title, for: archived.id)
    #expect(try await store.snapshot().past.first?.summaryTitle == title)
    #expect(try await store.snapshot().current.turns.isEmpty)
    let request = try #require(await model.requests.first)
    #expect(request.maximumOutputTokens == nil)
    #expect(!request.messages[0].content.contains("CALLABLE ACTIONS"))
    await #expect(throws: (any Error).self) {
        try await ConversationTitleGenerator.summarize(archived, using: HistoryModel("<wait x='1'>"))
    }
}

@Test(arguments: ["", "Partial title"])
func titleGenerationNeverAcceptsIncompleteOutput(text: String) async throws {
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "Synthetic title subject", system: "fixture", model: "synthetic")
    try await store.append("Fixture answer", to: id)
    try await store.finish(id, state: .completed)
    let archived = try #require(try await store.startNew())
    await #expect(throws: CapabilityError.invalidRequest("Incomplete conversation title")) {
        try await ConversationTitleGenerator.summarize(archived, using: HistoryModel(text, finishReason: .lengthLimit))
    }
}

@Test(.actionCatalog, arguments: ["completed", "interrupted", "failed"])
func assistantLoadsSQLiteHistoryWithFreshRuntimeWithoutReplayingActions(outcome: String) async throws {
    let interrupted = outcome == "interrupted"
    let failed = outcome == "failed"
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let scope = UUID().uuidString
    let firstRepository = try AgentContextRepository(
        agent: .assistant, scope: scope, state: AssistantContextState()
    )
    let firstStore = try fixtureAssistantStore(repository: firstRepository, directory: directory)
    let previousID = UUID().uuidString
    _ = try await firstStore.beginFixture(id: previousID, user: "previous user", system: "old system", model: "fixture")
    let priorRequest = UUID().uuidString
    let priorReply = "<Expression.express emotion=\"happy\"/>"
    try await firstStore.beginModelRequest(
        .init(id: priorRequest, input: "previous user", requestJSON: "[]"), for: previousID)
    try await firstStore.append(priorReply, to: previousID)
    if interrupted || failed {
        let journal = #"""
            [
              {"callID":"action","path":"Expression.express","protocol":"action","internal":false,"requiresReasoning":true,"status":"succeeded","effect":"contractCompleted","result":"retained-value"},
              {"callID":"other","path":"Expression.express","protocol":"action","internal":false,"requiresReasoning":true,"status":"succeeded","effect":"contractCompleted","result":"unconfirmed-value"},
              {"callID":"incomplete","path":"Expression.express","protocol":"action","internal":false,"requiresReasoning":true,"status":"cancelled","effect":"unknown","result":"cancelled-value"}
            ]
            """#
        try await firstStore.recordGenerationRound(.init(id: priorRequest, resultsJSON: journal), for: previousID)
    }
    try await firstStore.finish(previousID, state: failed ? .failed : .completed, reason: failed ? "error" : "stop")
    if interrupted {
        _ = try await firstStore.recordReplyTruncation(
            .init(roundID: priorRequest, completedCallIDs: ["action"]), fragments: [0..<priorReply.utf8.count],
            inputID: previousID, requestID: priorRequest)
    }
    let model = HistoryModel("<Expression.express emotion=\"smile\"/>")
    let repository = try AgentContextRepository(
        agent: .assistant, scope: scope, state: AssistantContextState()
    )
    let restored = try fixtureAssistantStore(repository: repository, directory: directory)
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), chat: model, conversations: restored, context: repository)
    try await agent.start()
    try await agent.receive(
        AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("continue")))
    var iterator = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    let action = try #require(try await iterator.next())
    #expect(action.output == .actionCall(expectedActionCall(name: "express", parameters: ["emotion": "smile"])))
    #expect(try await iterator.next()?.output == .control("agent.finished"))
    let request = try #require(await model.requests.first)
    try #require(request.messages.count == (interrupted ? 7 : (failed ? 6 : 5)))
    #expect(request.messages[interrupted ? 4 : 3].content.hasPrefix("## Latest State\n"))
    if interrupted {
        #expect(request.messages[3] == .init(role: .system, content: #"{"replyInterrupted":true}"#))
        #expect(request.messages[5].content.contains("retained-value"))
        #expect(!request.messages[5].content.contains("unconfirmed-value"))
    } else if failed {
        #expect(request.messages[4].role == .system && request.messages[4].content.contains("retained-value"))
        #expect(!request.messages[4].content.contains("cancelled-value"))
        #expect(request.messages.filter { $0.content.contains("retained-value") }.count == 1)
    }
    #expect(request.messages.last?.content == "continue")
    #expect(
        request.messages.first?.content.contains("\n\n# System") == true)
    #expect(request.messages[1].content == "previous user")
    #expect(request.messages[2].content == "<Expression.express emotion=\"happy\"/>")
    let stored = try #require(try await restored.snapshot().current.turns.last?.modelRequests?.first)
    #expect(stored.requestParametersJSON == nil)
    let detail = try await restored.message(try #require(stored.messageID))
    let payload = try #require(detail.turns.first?.modelRequests?.first?.requestParametersJSON)
    let logged = try #require(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
    let sentMessages = try #require(logged["messages"] as? [[String: Any]])
    #expect(request.messages.map(\.content) == sentMessages.compactMap { $0["content"] as? String })
    await agent.stop()
    #expect(try await restored.snapshot().current.turns.count == 2)
}

@Test(.actionCatalog) func conversationTokenBudgetPreservesExplicitValuesAndDefault() async throws {
    let store = AssistantHistoryStore()
    let record = try await store.beginFixture(
        id: UUID().uuidString, user: "hello", system: "system", model: "fixture")
    #expect(record.maximumOutputTokens == nil)
    let encoded = try JSONEncoder().encode(record)
    #expect(try JSONDecoder().decode(AssistantRecord.self, from: encoded).maximumOutputTokens == nil)
    var fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    fields["maximumOutputTokens"] = 256
    let restored = try JSONDecoder().decode(
        AssistantRecord.self, from: JSONSerialization.data(withJSONObject: fields))
    #expect(restored.maximumOutputTokens == 256)
}

@Test(.actionCatalog) func toolJournalPersistsInputsUsageAndLateArchivedOutcomes() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("history.json")
    let store = try journal(at: url)
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "打开摄像头", system: "system", model: "fixture")
    try await store.recordToolDefinitions(["camera declaration"], for: id)
    let call = ModelToolCall(
        id: UUID().uuidString, providerID: "provider-1", name: "Camera.open", argumentsJSON: "{}")
    try await store.recordToolCall(call, for: id)
    try await store.recordTokenUsage(
        ModelTokenUsage(input: 12, generated: 4, total: 16, cachedInput: 8, cacheWriteInput: 2), for: id)
    try await store.finish(id, state: .completed, reason: "toolCalls")
    let archivedID = try #require(try await store.startNew()).id
    try await store.recordToolOutcome(call.id, for: id, state: .completed)
    let restored = try #require(try await journal(at: url).conversation(archivedID).turns.first)
    #expect(restored.toolDefinitions == ["camera declaration"])
    #expect(
        restored.tokenUsage
            == ModelTokenUsage(input: 12, generated: 4, total: 16, cachedInput: 8, cacheWriteInput: 2))
    let result = try #require(restored.toolCalls?.first)
    #expect(result.providerID == "provider-1" && result.argumentsJSON == "{}" && result.state == .completed)
    #expect(result.output == nil)
    try await store.recordToolOutcome(call.id, for: id, state: .failed, output: "permission denied", error: "fixture")
    #expect(try await store.conversation(archivedID).turns.first?.toolCalls?.first?.output == "permission denied")
    // An internal UI Tool or non-journal input does not create a model-call record.
    try await store.recordToolOutcome(
        UUID().uuidString, for: UUID().uuidString, state: .completed)
}

@Test(.actionCatalog) func admittedConversationRecordHasNoToolOrUsageEvidence() async throws {
    let store = AssistantHistoryStore()
    let record = try await store.beginFixture(
        id: UUID().uuidString, user: "input", system: "system", model: "fixture")
    let restored = try JSONDecoder().decode(AssistantRecord.self, from: JSONEncoder().encode(record))
    #expect(restored.toolCalls == nil && restored.toolDefinitions == nil && restored.tokenUsage == nil)
}

private struct NativeRuntimeHistoryChat: ChatCapability {
    var availability: CapabilityAvailability { .available }
    var supportsToolCalls: Bool { true }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        #expect(request.maximumOutputTokens == nil)
        #expect(request.tools.contains { $0.name == "runtimeInfo" })
        let pair = InferenceSession<ChatEvent>.make(limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        if request.messages.last?.role == .tool {
            try pair.emitter.yield(.text("<Expression.express emotion=\"smile\"/>"))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
            return pair.session
        }
        try pair.emitter.yield(.text("<Expression.express emotion=\"smile\"/>"))
        try pair.emitter.yield(
            .toolCall(ChatToolCall(id: "cloud-runtime", name: "runtimeInfo", argumentsJSON: "{}")))
        try pair.emitter.yield(.usage(try ChatTokenUsage(input: 100, generated: 20, total: 120)))
        try pair.emitter.yield(.finished(.toolCalls))
        pair.emitter.finish()
        return pair.session
    }
}

@Test(.actionCatalog) func assistantJournalsMixedActionNativeToolAndUsageWithRuntimeCorrelation() async throws {
    let store = AssistantHistoryStore()
    let agent = try FixtureNativeAgent(
        chat: NativeRuntimeHistoryChat(), conversations: store,
        context: try AgentContextRepository(
            agent: FixtureNativeChatState.agentID, scope: UUID().uuidString, state: FixtureNativeChatState())
    )
    try await agent.start()
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("打开摄像头并微笑"))
    try await agent.receive(input)
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    var observedAction = false
    var native: NodeInvocation?
    var emittedRound: String?
    while !observedAction || native == nil {
        let output = try #require(try await outputs.next())
        switch output.output {
        case .actionCall: observedAction = true
        case .nodeRequest(let call):
            native = call
            emittedRound = output.roundID
        default:
            Issue.record("Unexpected generation output: \(output.output)")
            await agent.stop()
            return
        }
    }
    let call = try #require(native)
    #expect(call.path == "System.Runtime.runtimeInfo")
    let feedbackPayload = ExecutionReceipt.Payload.toolResult(
        .init(callID: call.id, value: "completed", roundID: try #require(emittedRound)))
    try await agent.receiveExecution(
        ExecutionReceipt(
            sessionID: input.sessionID, causality: .init(inputID: input.id, rootID: input.metadata.rootID),
            payload: feedbackPayload))
    while let output = try await outputs.next() { if output.output == .control("agent.finished") { break } }
    let record = try #require(try await store.snapshot().current.turns.first)
    #expect(record.state == .completed && record.finishReason == "stop")
    #expect(record.toolCalls?.first?.id == call.id)
    #expect(record.toolCalls?.first?.providerID == "cloud-runtime")
    #expect(record.toolCalls?.first?.state == .completed)
    #expect(record.tokenUsage?.generated == 20)
    #expect(record.toolDefinitions?.contains { $0.contains("runtimeInfo") } == true)
    let conversation = try await store.snapshot().current
    let actionOnly = try AssistantContextState.buildChatMessages(
        system: "actions", user: "next", conversation: conversation)
    #expect(actionOnly.contains { $0.role == .tool && $0.content == "completed" })
    #expect(actionOnly.contains { !$0.toolCalls.isEmpty })
    #expect(try ChatRequest(messages: actionOnly).tools.isEmpty)

    await agent.stop()
}

@Test(.actionCatalog) func concurrentGenerationAndToolOutcomesPreserveBothDurableUpdates() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("history.json")
    let store = try journal(at: url)
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "concurrent fixture", system: "system", model: "fixture")
    let call = ModelToolCall(
        id: UUID().uuidString, providerID: "cloud", name: "Camera.close", argumentsJSON: "{}")
    try await store.recordToolCall(call, for: id)
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<8 { group.addTask { try await store.append("fragment-\(index)", to: id) } }
        group.addTask { try await store.recordToolOutcome(call.id, for: id, state: .completed) }
        group.addTask {
            try await store.recordTokenUsage(ModelTokenUsage(input: 1, generated: 2, total: 3), for: id)
        }
        try await group.waitForAll()
    }
    try await store.finish(id, state: .completed)
    let restored = try #require(try await journal(at: url).snapshot().current.turns.first)
    #expect((0..<8).allSatisfy { restored.response.contains("fragment-\($0)") })
    #expect(restored.toolCalls?.first?.state == .completed)
    #expect(restored.tokenUsage?.total == 3)
}

extension AssistantHistoryStore {
    fileprivate func beginFixture(id: String, user: String, system: String, model: String) async throws
        -> AssistantRecord
    {
        let read = try await readCurrent()
        let request = try AssistantContextState.buildChatMessages(
            system: system, user: user, conversation: read.current
        ).compactMap { message in
            ModelMessage.Role(rawValue: message.role.rawValue).map { ModelMessage(role: $0, content: message.content) }
        }
        return try await begin(id: id, user: user, request: request, expecting: read.token, model: model)
    }
}

@Test(.actionCatalog) func historyRejectsStaleAndForeignReadTokens() async throws {
    let store = AssistantHistoryStore()
    let read = try await store.readCurrent()
    let request = [ModelMessage(role: .user, content: "exact caller payload")]
    let id = UUID().uuidString
    let record = try await store.begin(id: id, user: "raw", request: request, expecting: read.token, model: "fixture")
    #expect(record.request == request)
    try await store.finish(id, state: .completed)
    await #expect(throws: AssistantHistoryError.conflict) {
        try await store.begin(
            id: UUID().uuidString, user: "raw", request: request, expecting: read.token, model: "fixture")
    }
    let beforeArchive = try await store.readCurrent()
    _ = try await store.startNew()
    await #expect(throws: AssistantHistoryError.conflict) {
        try await store.begin(
            id: UUID().uuidString, user: "raw", request: request, expecting: beforeArchive.token,
            model: "fixture")
    }
    let other = try await AssistantHistoryStore().readCurrent()
    await #expect(throws: AssistantHistoryError.conflict) {
        try await store.begin(
            id: UUID().uuidString, user: "raw", request: request, expecting: other.token, model: "fixture")
    }
    #expect(try await store.snapshot().current.turns.isEmpty)
}

@Test(.actionCatalog) func historyAdmitsUserAfterReplyUpdatesWithoutWeakeningRequestFence() async throws {
    let store = AssistantHistoryStore()
    let first = UUID().uuidString
    _ = try await store.admitUserInput(id: first, user: "first", model: "pending")
    let prior = try await store.readCurrent()
    try await store.append("partial reply", to: first)
    let second = UUID().uuidString
    await #expect(throws: AssistantHistoryError.conflict) {
        try await store.begin(
            id: second, user: "second", request: [], expecting: prior.token, model: "fixture")
    }
    let admitted = try await store.admitUserInput(id: second, user: "second", model: "pending")
    #expect(admitted.awaitingModel && admitted.request.isEmpty && admitted.state == .generating)
    let snapshot = try await store.snapshot()
    let current = snapshot.current
    #expect(current.id == prior.current.id)
    #expect(current.turns.map(\.id) == [first, second])
    #expect(current.turns.first?.response == "partial reply")
    await #expect(throws: AssistantHistoryError.invalidRecord) {
        try await store.admitUserInput(id: second, user: "second", model: "pending")
    }
    let afterDuplicate = try await store.snapshot()
    #expect(afterDuplicate.revision == snapshot.revision)
    #expect(afterDuplicate.current.turns.map(\.id) == [first, second])
}

@Test(.actionCatalog) func assistantConflictDoesNotCallModelOrWriteNewTurn() async throws {
    let store = AssistantHistoryStore()
    let model = HistoryModel("should not run")
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: model, conversations: store,
        modelName: {
            _ = try await store.startNew()
            return "fixture"
        },
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "assistant"), scope: UUID().uuidString, state: AssistantContextState())
    )
    try await agent.start()
    let previous = UUID().uuidString
    _ = try await store.beginFixture(id: previous, user: "previous", system: "system", model: "fixture")
    try await store.finish(previous, state: .completed)
    try await agent.receive(
        AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("next")))
    var iterator = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    guard case .control(let message) = try await iterator.next()?.output else {
        Issue.record("Expected admission error")
        await agent.stop()
        return
    }
    #expect(message.hasPrefix("agent.error:"))
    #expect(await model.requests.isEmpty)
    #expect(try await store.snapshot().current.turns.last?.user == "next")
    #expect(try await store.snapshot().current.turns.last?.state == .failed)
    await agent.stop()
}

@Test(.actionCatalog) func assistantPersistenceFailureDoesNotCallModel() async throws {
    let store = AssistantHistoryStore()
    let repository = try AgentContextRepository(
        agent: .assistant, scope: UUID().uuidString, state: AssistantContextState(),
        persistence: AgentContextPersistence(
            load: { nil },
            commit: { context, _ in
                if !context.records.isEmpty { throw DocumentStorageError.capacityExceeded }
            })
    )
    let model = HistoryModel("should not run")
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), chat: model, conversations: store, context: repository)
    try await agent.start()
    await #expect(throws: DocumentStorageError.capacityExceeded) {
        try await agent.receive(
            AgentInput(
                id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("next")))
    }
    #expect(await model.requests.isEmpty)
    #expect(try await store.snapshot().current.turns.isEmpty)
    #expect(try await repository.snapshot().records.isEmpty)
    await agent.stop()
}

@Test(.actionCatalog) func joinedSpeechAndObservationReplaySeparatelyAfterSQLiteReopen() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("history.json")
    let store = try journal(at: url)
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "capture", system: "policy", model: "fixture")
    try await store.beginModelRequest(.init(id: UUID().uuidString, input: "capture", requestJSON: "[]"), for: id)
    try await store.append("<Camera.takePhoto/>", to: id)
    try await store.finishModelRequest(id, reason: "stop")
    let speech = "try again\nUser (ASR) ｜ 11:09:58"
    let result = "## Observations\n" + #"[{"status":"rejected"}]"#
    var next = AssistantModelRequest(id: UUID().uuidString, input: speech, requestJSON: "[]")
    next.producerMetadata = ["joinedInput": "true", "actionObservations": result]
    try await store.beginModelRequest(next, for: id)
    try await store.append("OK", to: id)
    try await store.finishModelRequest(id, reason: "stop")
    try await store.finish(id, state: .completed)
    let conversation = try await journal(at: url).snapshot().current
    let messages = try AssistantHistoryProjection.request(
        system: "policy", user: "next", conversation: conversation, templates: AgentPrompts.load(named: "Assistant"))
    #expect(messages.map(\.role) == [.system, .user, .assistant, .system, .user, .assistant, .user])
    #expect(messages.map(\.content) == ["policy", "capture", "<Camera.takePhoto/>", result, speech, "OK", "next"])
}

@Test(.actionCatalog) func modelRequestJournalKeepsFirstTokenUsageAndLateOutcomesWithTheirRequest() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("history.json")
    let store = try journal(at: url)
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "question", system: "system", model: "fixture")
    let first = AssistantModelRequest(id: UUID().uuidString, input: "question", requestJSON: "[]")
    try await store.beginModelRequest(first, for: id, awaitingDispatch: true)
    try await store.markModelRequestDispatched(id, modelID: "apple-system", displayName: "Apple System LLM")
    let arrival = first.date.addingTimeInterval(0.125)
    try await store.recordModelTiming(startedAt: first.date, firstTokenAt: arrival, latency: 0.125, for: id)
    try await store.recordModelTiming(
        startedAt: first.date, firstTokenAt: arrival.addingTimeInterval(1), latency: 1.125, for: id)
    try await store.append("first", to: id)
    let call = ModelToolCall(
        id: UUID().uuidString, providerID: "provider", name: "inspect", argumentsJSON: "{}")
    try await store.recordToolCall(call, for: id)
    try await store.recordTokenUsage(.init(input: 2, generated: 3, total: 5), for: id)
    try await store.finishModelRequest(id, reason: "toolCalls")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "result", requestJSON: "[]"), for: id, awaitingDispatch: true)
    try await store.markModelRequestDispatched(id, modelID: "gemma4-e2b", displayName: "Gemma 4 E2B")
    try await store.append("second", to: id)
    try await store.recordTokenUsage(.init(input: 6, generated: 7, total: 13), for: id)
    try await store.finishModelRequest(id, reason: "stop")
    try await store.finish(id, state: .completed)
    let archived = try #require(try await store.startNew())
    try await store.recordToolOutcome(call.id, for: id, state: .completed, output: "late result")
    let record = try #require(try await journal(at: url).conversation(archived.id).turns.first)
    let requests = try #require(record.modelRequests)
    #expect(requests.map(\.modelID) == ["apple-system", "gemma4-e2b"])
    #expect(requests.map(\.model) == ["Apple System LLM", "Gemma 4 E2B"])
    #expect(record.raw == "firstsecond" && requests.map { $0.response } == ["first", "second"])
    #expect(requests[0].firstTokenAt == arrival && requests[1].firstTokenAt == nil)
    #expect(requests[0].toolCalls.first?.output == "late result" && requests[1].toolCalls.isEmpty)
    #expect(requests[0].tokenUsage?.total == 5 && requests[1].tokenUsage?.total == 13)
}

@Test(.actionCatalog) func interruptedModelChainRetainsCompletedMessagesAndLosesUnsavedOutput() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("history.json")
    let store = try journal(at: url)
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "question", system: "system", model: "fixture")
    for index in 0..<8 {
        try await store.beginModelRequest(
            .init(id: UUID().uuidString, input: "round \(index)", requestJSON: "[]"), for: id)
        if index == 7 {
            try await store.append("partial", to: id)
        } else {
            try await store.finishModelRequest(id, reason: "toolCalls")
        }
    }
    await #expect(throws: AssistantHistoryError.invalidRecord) {
        try await store.beginModelRequest(
            .init(id: UUID().uuidString, input: "excess", requestJSON: "[]"), for: id)
    }
    let record = try #require(try await journal(at: url).snapshot().current.turns.first)
    #expect(record.state == .interrupted && record.modelRequests?.count == 8 && record.response.isEmpty)
    try await store.finish(id, state: .cancelled)
    #expect(try await store.snapshot().current.turns.first?.modelRequests?.last?.state == .cancelled)
}

@Test(.actionCatalog) func requestInterfaceTimingIsImmutableAndPersistsSeparatelyFromAdmissionDate() async throws {
    let store = AssistantHistoryStore()
    let read = try await store.readCurrent()
    let id = UUID().uuidString
    _ = try await store.begin(id: id, user: "hello", request: [], expecting: read.token, model: "stub")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "hello", requestJSON: "[]"), for: id)
    let start = Date(timeIntervalSinceReferenceDate: 100)
    let first = start.addingTimeInterval(0.2)
    try await store.recordModelTiming(startedAt: start, firstTokenAt: first, latency: 0.2, for: id)
    try await store.recordModelTiming(startedAt: first, firstTokenAt: first, latency: 0, for: id)
    let request = try #require(try await store.snapshot().current.turns.first?.modelRequests?.first)
    #expect(request.modelRequestStartedAt == start && request.firstTokenAt == first)
    #expect(request.firstTokenLatency == 0.2 && request.date != start)
    let encoded = try JSONEncoder().encode(request)
    let decoded = try JSONDecoder().decode(AssistantModelRequest.self, from: encoded)
    #expect(decoded.firstTokenLatency == 0.2 && decoded.modelRequestStartedAt == start)
    await #expect(throws: AssistantHistoryError.invalidRecord) {
        try await store.recordModelTiming(startedAt: start, firstTokenAt: first, latency: -1, for: id)
    }
}

@Test(.actionCatalog) func failedModelAttemptAllowsNextRequestWithoutCompletingItsTurn() async throws {
    let store = AssistantHistoryStore()
    let input = UUID().uuidString
    _ = try await store.beginFixture(id: input, user: "goal", system: "system", model: "fixture")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "goal", requestJSON: "[]"), for: input)
    try await store.append("partial", to: input)
    try await store.finishModelRequest(input, reason: "error", error: "HTTP 500")
    let failed = try #require(try await store.snapshot().current.turns.first)
    #expect(failed.state == .generating)
    #expect(failed.modelRequests?.first?.state == .failed)
    #expect(failed.modelRequests?.first?.error == "HTTP 500")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "HTTP 500", requestJSON: "[]"), for: input)
    try await store.append("recovered", to: input)
    try await store.finishModelRequest(input, reason: "stop")
    try await store.finish(input, state: .completed)
    let completed = try #require(try await store.snapshot().current.turns.first)
    #expect(completed.state == .completed)
    #expect(completed.modelRequests?.map(\.state) == [.failed, .completed])
    #expect(completed.modelRequests?.last?.error == nil)
}

@Test(.actionCatalog) func historyOrderPreservesInterleavedInputContinuations() async throws {
    let store = AssistantHistoryStore()
    let first = UUID().uuidString
    let second = UUID().uuidString
    let token = try await store.readCurrent().token
    _ = try await store.begin(id: first, user: "A", request: [], expecting: token, model: "stub")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "A1", requestJSON: "[]"), for: first)
    try await store.append("A1 output", to: first)
    try await store.finishModelRequest(first, reason: "stop")
    let next = try await store.readCurrent().token
    _ = try await store.begin(id: second, user: "B", request: [], expecting: next, model: "stub")
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "B1", requestJSON: "[]"), for: second)
    try await store.append("B1 output", to: second)
    try await store.finish(second, state: .completed)
    try await store.beginModelRequest(
        .init(id: UUID().uuidString, input: "A2", requestJSON: "[]"), for: first)
    try await store.append("A2 output", to: first)
    try await store.finish(first, state: .completed)
    let current = try await store.snapshot().current
    let ordered = current.indexedHistory().map(\.request.input)
    #expect(ordered == ["A1", "B1", "A2"])
    let rows = try AssistantHistoryProjection.request(
        system: "s", user: "next", conversation: current, templates: AgentPrompts.load(named: "Assistant"))
    #expect(rows.filter { $0.role == .assistant }.map(\.content) == ["A1 output", "B1 output", "A2 output"])
    let result =
        try JSONSerialization.jsonObject(
            with: Data(
                try await HistoryQueryService(store: store).read(reference: .init(id: current.id), offset: 1, limit: 2)
                    .utf8))
        as? [String: Any]
    let items = try #require(result?["items"] as? [[String: Any]])
    #expect(items.count == 2 && (items[0]["user"] as? [String: Any])?["value"] as? String == "B1")
}

@Test(.actionCatalog) func assistantFileCheckpointRestoresBeforeSkillInitializationAndIgnoresOldFiles() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let scope = UUID().uuidString
    let first = try AgentContextRepository(
        agent: .assistant, scope: scope, state: AssistantContextState()
    )
    let firstStore = try fixtureAssistantStore(repository: first, directory: root)
    let agent = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(),
        chat: HistoryModel("<Expression.express emotion=\"happy\"/>"), conversations: firstStore, context: first)
    try await agent.start()
    try await agent.receive(
        .init(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("remember this")))
    var outputs = FixtureGenerationOutputs(agent: agent).makeAsyncIterator()
    while let output = try await outputs.next() { if output.output == .control("agent.finished") { break } }
    await agent.stop()
    // Deliberately corrupt obsolete files: the new path must not read them.
    try Data("obsolete invalid data".utf8).write(to: root.appendingPathComponent("assistant.history-v2.context.json"))
    try Data("obsolete invalid data".utf8).write(to: root.appendingPathComponent("assistant.context.json"))
    let second = try AgentContextRepository(
        agent: .assistant, scope: scope, state: AssistantContextState()
    )
    let secondStore = try fixtureAssistantStore(repository: second, directory: root)
    let restarted = try AssistantAgent(
        promptRegistry: try publicPromptRegistry(), chat: HistoryModel("unused"), conversations: secondStore,
        context: second)
    try await restarted.start()
    let restored = try await second.snapshot()
    #expect(restored.state.history.current.turns.first?.user == "remember this")
    #expect(restored.state.history.current.turns.first?.response == "<Expression.express emotion=\"happy\"/>")
    #expect(restored.state.history.current.turns.first?.state == .completed)
    #expect(restored.records.isEmpty && restored.consumedBatches.isEmpty && restored.state.history.past.isEmpty)
    await restarted.stop()
}

@Test(.actionCatalog) func historyRejectsInvalidCacheUsageWithoutChangingEvidence() async throws {
    let store = AssistantHistoryStore()
    let id = UUID().uuidString
    _ = try await store.beginFixture(id: id, user: "usage", system: "system", model: "fixture")
    let usage = ModelTokenUsage(input: 12, generated: 2, total: 14, cachedInput: 8, cacheWriteInput: 2)
    try await store.recordTokenUsage(usage, for: id)
    await #expect(throws: AssistantHistoryError.invalidRecord) {
        try await store.recordTokenUsage(
            .init(input: 12, generated: 2, total: 14, cachedInput: 11, cacheWriteInput: 2), for: id)
    }
    #expect(try await store.snapshot().current.turns.first?.tokenUsage == usage)
    let legacy = try JSONDecoder().decode(
        ModelTokenUsage.self, from: Data(#"{"input":12,"generated":2,"total":14}"#.utf8))
    #expect(legacy.cachedInput == nil && legacy.cacheWriteInput == nil)
}

@Test func admittedInputPreparationSurvivesOtherWritesInTheSameDialog() async throws {
    let store = AssistantHistoryStore()
    _ = try await store.admitUserInput(id: "queued", user: "next", model: "pending")
    let snapshot = try await store.readCurrent()
    _ = try await store.admitUserInput(id: "later", user: "another", model: "pending")
    await #expect(throws: AssistantHistoryError.conflict) {
        _ = try await store.begin(id: "queued", user: "next", request: [], expecting: snapshot.token, model: "fixture")
    }
    let prepared = try await store.prepareAdmittedInput(
        id: "queued", dialogID: snapshot.current.id, user: "next", request: [], model: "fixture")
    #expect(!prepared.awaitingModel && prepared.id == "queued")
    await #expect(throws: AssistantHistoryError.conflict) {
        _ = try await store.prepareAdmittedInput(
            id: "later", dialogID: "another-dialog", user: "another", request: [], model: "fixture")
    }
}

@Test func sharedTaskUpgradePreservesHistoryAndAcceptsCancellation() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
    let old = try SQLiteRepositories(url: url)
    let id = try old.agentTasks.update(agent: "writer", text: "first")
    try old.agentTasks.end(agent: "writer", id: id, outcome: .failed("timeout"))
    try old.database.write { db in
        try db.execute(
            sql: """
                ALTER TABLE agent_tasks RENAME COLUMN reason TO failure_reason;
                PRAGMA user_version = 20261215;
                """)
    }
    try await old.shutdown()
    let current = try SQLiteRepositories(url: url)
    let task = try current.agentTasks.update(agent: "writer", text: "second")
    try current.agentTasks.end(agent: "writer", id: task, outcome: .cancelled("withdrawn"))
    try await current.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    let history = try reopened.agentTasks.history(agent: "writer", before: nil, limit: 3)
    #expect(history.map(\.id) == [task, id])
    #expect(history.map(\.status) == [.cancelled, .failed])
    #expect(history.map(\.reason) == ["withdrawn", "timeout"])
    try reopened.database.read { db throws -> Void in
        #expect(try !db.tableExists("previous_agent_tasks"))
        #expect(try !db.tableExists("assistant_tasks"))
    }
    try await reopened.shutdown()
}

@Test func taskUpgradeRetainsNewestOwnerWorkAndAllHistoryAcrossSessions() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
    let old = try SQLiteRepositories(url: url)
    let dialog = try await old.assistantConversations.current()
    let completed = try old.agentTasks.update(agent: "assistant", text: "Done", requestID: "r1")
    try old.agentTasks.end(agent: "assistant", id: completed, outcome: .completed("Result"), requestID: "r2")
    let saved = try old.agentTasks.update(agent: "assistant", text: "Continue", requestID: "r3")
    try old.database.write { db in
        try db.execute(
            sql: """
                DROP INDEX active_agent_task;
                ALTER TABLE agent_tasks ADD COLUMN session_id TEXT NOT NULL DEFAULT 'first';
                CREATE UNIQUE INDEX active_agent_task ON agent_tasks(session_id,agent_id) WHERE status='running';
                INSERT INTO agent_tasks(agent_id,session_id,requirements_json,created_at,updated_at,start_request_id)
                  VALUES('assistant','other','["Older"]',1,2,'r4');
                PRAGMA user_version = 20261217;
                """)
    }
    try await old.shutdown()
    let reopened = try SQLiteRepositories(url: url)
    #expect(try await reopened.assistantConversations.current().id == dialog.id)
    #expect(try reopened.agentTasks.active(agent: "assistant")?.id == saved)
    #expect(try reopened.agentTasks.update(agent: "assistant", text: "More") == saved)
    let history = try reopened.agentTasks.history(agent: "assistant", before: nil, limit: 10)
    #expect(history.map(\.status) == [.failed, .running, .completed])
    #expect(history.map(\.startRequestID) == ["r4", "r3", "r1"])
    #expect(history.last?.endRequestID == "r2")
    #expect(history[1].requirements == ["Continue", "More"])
    try reopened.database.read { db throws -> Void in
        #expect(try !db.columns(in: "agent_tasks").contains { $0.name == "session_id" })
    }
    try await reopened.shutdown()
}
