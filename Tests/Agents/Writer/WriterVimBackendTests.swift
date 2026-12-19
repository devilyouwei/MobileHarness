import AgentCore
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import StorageChat
import StorageCore
import StorageFiles
import StorageSQLite
import StorageTasks
import Testing
import UI

@testable import Actions
@testable import Agents

/// Installs the packaged declarations once, identical to the integration catalog fixture.
private struct VimWriterCatalog: TestTrait, TestScoping {
    static let installation = Result {
        try AgentConfigurations.installDeclarations(
            CapabilityModules.declarations,
            translations: ActionLocalization.translations(for: CapabilityModules.declarations))
    }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void)
        async throws
    {
        try Self.installation.get()
        try await function()
    }
}

/// One control turn as the scripted model sees it.
struct VimWriterTurn: @unchecked Sendable {
    let tools: Set<String>
    let context: [String: Any]?
    let messages: [ChatMessage]
    let lastResult: String
    /// The workspace State message Writer appends last to every control request.
    let state: String
    var reference: String { context?["reference"] as? String ?? "" }
    var treeRevision: Int { context?["treeRevision"] as? Int ?? 0 }
    var viewport: String { (context?["viewport"] as? [String: Any])?["text"] as? String ?? "" }
    var path: String { (context?["buffer"] as? [String: Any])?["path"] as? String ?? "" }
}

typealias VimWriterStep = @Sendable (VimWriterTurn) throws -> (name: String, arguments: [String: Any])

/// A control model replaying one business case. Content requests return the source for their instruction.
actor VimWriterScript: ChatCapability {
    nonisolated let availability: CapabilityAvailability = .available
    nonisolated let supportsToolCalls = true
    let steps: [VimWriterStep]
    let sources: [String: String]
    private(set) var turns: [VimWriterTurn] = []
    private(set) var contentRequests = 0
    private(set) var failures: [String] = []
    /// The messages of every editing request, in order.
    private(set) var editingRequests: [[ChatMessage]] = []
    /// The most stall advisories one request carried.
    private(set) var stallAdvisories = 0
    private var position = 0
    private var pending: [(String, [String: String])] = []
    private var rendered = false
    private func emit(_ name: String, _ arguments: [String: String]) throws -> InferenceSession<ChatEvent> {
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        let json = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
        try pair.emitter.yield(.toolCall(.init(id: UUID().uuidString, name: name, argumentsJSON: json)))
        try pair.emitter.yield(.finished(.toolCalls))
        pair.emitter.finish()
        return pair.session
    }

    init(steps: [VimWriterStep], sources: [String: String]) {
        self.steps = steps
        self.sources = sources
    }

    static let contextPrefix = "Vim.context"

    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        try await request.onDispatch?()
        let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
        if request.messages.first?.content.contains("Classify an incoming user message") == true {
            try pair.emitter.yield(.text("followUp"))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
            return pair.session
        }
        if request.tools.isEmpty {
            contentRequests += 1
            let prompt = request.messages.last?.content ?? ""
            guard let source = sources.first(where: { prompt.contains($0.key) })?.value else {
                failures.append("no source for content request")
                throw WriterFailure.invalidOutput
            }
            try pair.emitter.yield(.text(source))
            try pair.emitter.yield(.finished(.stop))
            pair.emitter.finish()
            return pair.session
        }
        if Set(request.tools.map(\.name)) == ["update", "send", "workspace.close"] {
            let requirement = try #require(request.messages.last { $0.role == .user }?.content)
            return try emit("update", ["text": requirement])
        }
        if !pending.isEmpty {
            let (name, args) = pending.removeFirst()
            return try emit(name, args)
        }
        let names = Set(request.tools.map(\.name))
        // Advisories are runtime notices that reach exactly the request after the threshold, never the history.
        if request.messages.contains(where: {
            $0.role == .system && $0.content.contains("produced no new file or render state")
        }) {
            stallAdvisories += 1
        }
        #expect(
            !request.messages.contains {
                $0.role != .system && $0.content.contains("produced no new file or render state")
            })
        // Besides the fixed prompt, every request carries exactly one dynamic System message, and it is last.
        let systems = request.messages.filter { $0.role == .system }
        if systems.count != 2 || request.messages.last?.role != .system {
            failures.append("expected one fixed and one trailing dynamic System message, found \(systems.count)")
        }
        let state = request.messages.last { $0.role == .system }?.content ?? ""
        let observations = state.components(separatedBy: "\n\n").filter { $0.hasPrefix(Self.contextPrefix) }
        var context: [String: Any]?
        if names.contains("keys") {
            editingRequests.append(request.messages)
            // Each editing request carries exactly one current editor observation.
            if observations.count != 1 { failures.append("editing request had \(observations.count) context sections") }
            if let text = observations.last, let start = text.firstIndex(of: "{") {
                context = try JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [String: Any]
            }
            if context == nil { failures.append("missing context JSON") }
        } else if !observations.isEmpty {
            failures.append("library request carried an editor observation")
        }
        let last = request.messages.last { $0.role == .tool }?.content ?? ""
        let turn = VimWriterTurn(
            tools: names, context: context, messages: request.messages, lastResult: last, state: state)
        turns.append(turn)
        guard position < steps.count else {
            failures.append("script exhausted at request \(turns.count)")
            throw WriterFailure.invalidOutput
        }
        let step = try steps[position](turn)
        position += 1
        if step.name == "finish" {
            let summary = try #require(step.arguments["summary"] as? String)
            if rendered { pending.append(("publishWorkspace", ["summary": summary])) }
            rendered = false
            pending.append(("send", ["agent_id": "assistant", "text": summary]))
            pending.append(("finish", ["summary": summary]))
            let (name, args) = pending.removeFirst()
            return try emit(name, args)
        }
        if step.name == "render" { rendered = true }
        if !names.contains(step.name) { failures.append("tool \(step.name) not offered") }
        let arguments = String(decoding: try JSONSerialization.data(withJSONObject: step.arguments), as: UTF8.self)
        try pair.emitter.yield(.toolCall(.init(id: UUID().uuidString, name: step.name, argumentsJSON: arguments)))
        try pair.emitter.yield(.finished(.toolCalls))
        pair.emitter.finish()
        return pair.session
    }
}

/// Receives Writer task signals for the requester.
private actor VimWriterRequesterAgent: Agent {
    nonisolated let descriptor = AgentDescriptor(
        category: .cognition, id: .assistant, name: "Assistant fixture", inputs: [.observation],
        outputs: [.communication])
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    func start() {}
    func pause() {}
    func resume() {}
    func stop() {}
    func receive(_ input: AgentInput) throws {}
    func status() -> AgentStatus { .init(lifecycle: .running, queuedInputs: 0, processedInputs: 0) }
}

/// A complete Writer host with the Vim backend: Actions, Gateway, Writer and a requester.
final class VimWriterHost: @unchecked Sendable {
    let root: URL
    let records: SQLiteRepositories
    let workspace: ArtifactWorkspace
    let artifacts: ArtifactService
    let vim: VimService
    let renders = VimRenderLog()
    private var renderer: VimRenderFake?
    private var actions: ActionsContainer?
    private var gateway: GatewayContainer?
    private var output: AgentOutputRouter?
    private var writer: WriterAgent?
    private var messaging: AgentMessaging?
    private let session = UUID().uuidString

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vim-writer-" + UUID().uuidString)
        records = try SQLiteRepositories.temporary()
        workspace = ArtifactWorkspace(disk: try DiskFileStore(root: root), catalog: records.workspaces)
        let renders = renders
        _ = renders
        artifacts = ArtifactService(workspace: workspace, present: { _, _, _, _ in #"{"status":"source"}"# })
        vim = VimService(workspace: artifacts)
    }

    func start(model: VimWriterScript) async throws {
        let islandState = await IslandState()
        await islandState.setAvailable(true)
        let island = await IslandPresentationService(state: islandState)
        let renderer = await VimRenderFake(workspace: workspace, log: renders)
        self.renderer = renderer
        let assembly = try BehaviorAssembly(
            capabilityModules: [
                AgentTaskActionApp(
                    repository: records.agentTasks, assistant: AssistantAgent.self, writer: WriterAgent.self),
                WorkspaceActionApp(editor: artifacts, vim: vim, renderer: renderer),
                EditorActionApp(workspace: artifacts), VimActionApp(service: vim), WebActionApp(workspaces: renderer),
                UIIsland(activities: IslandActivities(island: island)),
            ], rootFunctions: SystemActionApp.functions)
        let actions = await ActionsContainer()
        try await actions.configure(assembly)
        try await actions.configureExecution(resources: [])
        try await actions.start()
        let tree = try await actions.installedTree()
        let writer = try WriterAgent(
            capabilityTree: tree,
            model: { ChatModel(capability: model, modelName: "vim-script") },
            streaming: vim,
            history: WriterHistoryStore(
                records: try WriterRecordStore(repository: records.writerMessages, logs: records.logs)),
            executions: records.writerExecutions, communications: records.agentMessages, editingBackend: .vim)
        let requester = VimWriterRequesterAgent()
        let manager = AgentManager()
        try await manager.register(requester, sessionID: session)
        try await manager.register(writer)
        let policy = try CommunicationPolicy(
            contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
        let gateway = await GatewayContainer()
        let transport = try await gateway.configure()
        let input = AgentPeerTransport(
            manager: manager, policy: policy, signals: transport.signals, admission: transport.admission)
        try await gateway.start()
        let output = AgentOutputRouter(
            manager: manager, requests: input, actions: try await AgentActionPorts(actions, scheduling: false),
            policy: policy,
            admission: transport.admission, sink: { _ in })
        try await output.bindCommunications(records.agentMessages)
        let writerOutput = try await output.bindOutput(for: writer)
        await writer.bind(
            execution: writerOutput.execution, peer: writerOutput.peer,
            messaging: try await output.messaging(for: .writer))
        try await manager.start(.writer)
        _ = try await output.bindOutput(for: requester)
        messaging = try await output.messaging(for: .assistant)
        self.actions = actions
        self.gateway = gateway
        self.output = output
        self.writer = writer
    }

    /// A new request can only be admitted once Writer retires the previous grant.
    func run(_ goal: String, seconds: Int = 30) async throws -> String {
        let message = AgentTaskRequest(text: goal)
        let report = try await messaging!.sendResult(
            message.message, parent: .init(id: UUID().uuidString, sessionID: session, payload: .text(message.text)),
            to: .writer)
        try #require(report.rejected.isEmpty, "Writer rejected the request: \(report.rejected)")
        let deadline = ContinuousClock.now + .seconds(seconds)
        while true {
            let status = try await records.writerExecutions.requestStatus(message.id, agent: "writer")
            if status == "waiting" { return "waiting" }
            if let status, ["completed", "failed", "cancelled"].contains(status) {
                let execution = try await records.writerExecutions.request(message.id, agent: "writer")
                if execution.retirement == "done" { return status }
                if execution.retirement == "failed" { return "retirement failed" }
            }
            guard ContinuousClock.now < deadline else { return "timeout: " + (status ?? "missing") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func stop() async throws {
        await writer?.stop()
        await output?.shutdown()
        try await gateway?.stop()
        try await actions?.stop()
        try await records.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    func published() async throws -> ArtifactProject {
        let projects = try await workspace.list()
        return try #require(projects.last)
    }
}

actor VimRenderLog {
    private(set) var renders: [[String: String]] = []
    func record(_ files: [String: String]) { renders.append(files) }
}

/// Web render windows backed by the stored workspace source. A script that throws reports diagnostics.
@MainActor final class VimRenderFake: WorkspaceRendering {
    private let workspace: ArtifactWorkspace
    private let log: VimRenderLog
    private var windows: [String: WebWorkspaceFacts] = [:]
    init(workspace: ArtifactWorkspace, log: VimRenderLog) {
        self.workspace = workspace
        self.log = log
    }
    func open(_ id: WorkspaceID) async throws -> String {
        let title = try await workspace.currentSource(id)?.title ?? ""
        windows[id.rawValue] =
            windows[id.rawValue]
            ?? .init(
                workspaceID: id.rawValue, windowID: "window_1", title: title, renderStatus: "notRendered",
                renderedFingerprint: nil, diagnostics: nil)
        return #"{"status":"preview","windowID":"window_1"}"#
    }
    func render(_ id: WorkspaceID) async throws -> String {
        let source = try #require(try await workspace.currentSource(id))
        await log.record(source.files)
        let failing = source.files.contains { $0.key.hasSuffix(".js") && $0.value.contains("throw new Error") }
        let status = failing ? "errors" : "observed"
        let fingerprint = ContentFingerprint.workspace(source.files)
        windows[id.rawValue] = .init(
            workspaceID: id.rawValue, windowID: "window_1", title: source.title, renderStatus: status,
            renderedFingerprint: fingerprint, diagnostics: failing ? "Uncaught Error: WRITER_TEST" : nil)
        return failing
            ? #"{"status":"errors","diagnostics":"Uncaught Error: WRITER_TEST","windowID":"window_1"}"#
            : #"{"status":"observed","entry":"\#(source.entry)","windowID":"window_1"}"#
    }
    func preview(_ id: WorkspaceID) async throws -> String { #"{"status":"preview"}"# }
    func close(_ id: WorkspaceID) async throws { windows[id.rawValue] = nil }
    func workspaceFacts() -> [WebWorkspaceFacts] { windows.values.sorted { $0.workspaceID < $1.workspaceID } }
}

// MARK: Case sources

private let counterHTML = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8">
      <title>计数器</title>
      <link rel="stylesheet" href="style.css">
    </head>
    <body>
      <!-- KEEP_ME -->
      <h1>计数器</h1>
      <p id="count">0</p>
      <button id="increment">+1</button>
      <script src="app.js"></script>
    </body>
    </html>

    """
private let counterCSS = "body { font-family: sans-serif; text-align: center; }\n#count { font-size: 3rem; }\n"
private let counterJS = """
    const count = document.getElementById("count");
    let value = 0;
    document.getElementById("increment").addEventListener("click", () => {
      value += 1;
      count.textContent = String(value);
    });

    """

private func ok(_ condition: Bool, _ message: String) throws {
    guard condition else { throw VimWriterScriptError(message) }
}

struct VimWriterScriptError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// The first workspace on the catalog page reflected in the request's State message.
private func workspaceID(fromState state: String) throws -> String {
    let lines = state.components(separatedBy: "\n")
    guard let index = lines.firstIndex(of: "Editor.workspaceCatalog"), index + 1 < lines.count,
        let data = try JSONSerialization.jsonObject(with: Data(lines[index + 1].utf8)) as? [String: Any],
        let items = data["items"] as? [[String: Any]], let id = items.first?["workspaceID"] as? String
    else { throw VimWriterScriptError("no workspace on the catalog page") }
    return id
}

/// Steps that create the three-file counter from an empty index.html.
private let multifileSteps: [VimWriterStep] = [
    { _ in ("workspace.create", ["title": "计数器", "entry": "index.html"]) },
    { turn in
        try ok(turn.path == "index.html" && turn.context?["mode"] as? String == "normal", "entry buffer open")
        return ("generateInsert", ["reference": turn.reference, "entry": "i", "instruction": "COUNTER_HTML"])
    },
    { turn in
        try ok(turn.viewport.contains("KEEP_ME"), "html inserted")
        return ("openBuffer", ["path": "style.css", "reference": turn.reference])
    },
    { turn in
        try ok(turn.path == "style.css", "style buffer")
        return ("generateInsert", ["reference": turn.reference, "entry": "i", "instruction": "COUNTER_CSS"])
    },
    { turn in ("openBuffer", ["path": "app.js", "reference": turn.reference]) },
    { turn in ("generateInsert", ["reference": turn.reference, "entry": "i", "instruction": "COUNTER_JS"]) },
    { _ in ("render", [:]) },
    { turn in
        try ok(turn.lastResult.contains("observed"), "render observed")
        return ("finish", ["summary": "计数器已完成"])
    },
]

private let counterSources = ["COUNTER_HTML": counterHTML, "COUNTER_CSS": counterCSS, "COUNTER_JS": counterJS]

private func runCase(
    _ steps: [VimWriterStep], sources: [String: String], goal: String, host: VimWriterHost, seconds: Int = 30
) async throws -> VimWriterScript {
    let model = VimWriterScript(steps: steps, sources: sources)
    try await host.start(model: model)
    let status = try await host.run(goal, seconds: seconds)
    let failures = await model.failures
    #expect(failures.isEmpty, "\(failures)")
    let requests = await model.turns.count
    #expect(status == "completed", "status \(status) after \(requests) requests")
    return model
}

/// Run the counter creation, then a second task on the same Writer and workspace store.
private func runAfterCounter(_ steps: [VimWriterStep], goal: String, host: VimWriterHost) async throws {
    let model = VimWriterScript(steps: multifileSteps + steps, sources: counterSources)
    try await host.start(model: model)
    #expect(try await host.run("制作计数器") == "completed")
    let status = try await host.run(goal)
    let failures = await model.failures
    #expect(failures.isEmpty, "\(failures)")
    let requests = await model.turns.count
    #expect(status == "completed", "status \(status) after \(requests) requests")
}

// MARK: Business cases

@Suite(.serialized) struct WriterVimBackendTests {
    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func requestObservesEveryPaneInTheVisibleTab() async throws {
        let host = try VimWriterHost()
        let steps: [VimWriterStep] =
            Array(multifileSteps.dropLast(2)) + [
                { turn in
                    (
                        "splitWindow",
                        ["reference": turn.reference, "orientation": "vertical", "path": "style.css", "line": 1]
                    )
                },
                { turn in
                    (
                        "splitWindow",
                        ["reference": turn.reference, "orientation": "horizontal", "path": "index.html", "line": 1]
                    )
                },
                { turn in
                    let panes = turn.context?["otherViewports"] as? [[String: Any]] ?? []
                    try ok(turn.path == "index.html" && turn.viewport.contains("KEEP_ME"), "active HTML pane")
                    try ok(
                        Set(panes.compactMap { $0["path"] as? String }) == ["style.css", "app.js"],
                        "both comparison panes")
                    for pane in panes {
                        let source = pane["path"] as? String == "style.css" ? counterCSS : counterJS
                        let text = (pane["viewport"] as? [String: Any])?["text"] as? String ?? ""
                        try ok(text.contains(String(source.prefix(16))), "comparison source in dynamic context")
                    }
                    return ("render", [:])
                },
                { _ in ("finish", ["summary": "Checked the three open files"]) },
            ]
        _ = try await runCase(steps, sources: counterSources, goal: "Compare the counter files", host: host)
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func repairWithEarlierReadReferenceAfterVimError() async throws {
        let host = try VimWriterHost()
        let special = #"""
            const title = "中文 & $1 <Esc>";
            const pattern = /\n/;
            """#
        let steps: [VimWriterStep] =
            Array(multifileSteps.dropLast(2)) + [
                { _ in ("read", ["path": "app.js"]) },
                { _ in ("read", ["path": "index.html"]) },
                { turn in ("openBuffer", ["path": "index.html", "reference": turn.reference]) },
                { turn in ("keys", ["reference": turn.reference, "keys": ":1a<CR>"]) },
                { turn in
                    try ok(turn.lastResult.contains("replace"), "recovery gives the literal replacement route")
                    let receipt = turn.messages.filter { $0.role == .tool }.compactMap {
                        try? JSONSerialization.jsonObject(with: Data($0.content.utf8)) as? [String: Any]
                    }.first { $0["path"] as? String == "app.js" && $0["firstLine"] != nil }
                    guard let reference = receipt?["reference"] as? String else {
                        throw VimWriterScriptError("missing read reference")
                    }
                    return (
                        "replace",
                        ["path": "app.js", "reference": reference, "oldText": "ORIGINAL", "newText": special]
                    )
                },
                { turn in
                    try ok(
                        turn.path == "index.html" && turn.lastResult.contains("changedRanges"), "focus and edit receipt"
                    )
                    return ("render", [:])
                },
                { _ in ("finish", ["summary": "updated"]) },
            ]
        var sources = counterSources
        sources["COUNTER_JS"] = "// ORIGINAL"
        _ = try await runCase(steps, sources: sources, goal: "Update app.js", host: host)
        let js = try #require(try await host.published().files["app.js"])
        #expect(js.utf8.elementsEqual(("// " + special + "\n").utf8))
        let owner = try await host.published().id.rawValue
        let rows = try await host.records.writerMessages.messages(ownerID: owner, after: nil, limit: 50)
        let calls = try rows.filter { $0.kind == "response" }.flatMap {
            try JSONDecoder().decode(WriterModelRequest.self, from: $0.detail).toolCalls
        }
        #expect(calls.filter { $0.name == "replace" }.map(\.state) == [.completed])
        #expect(calls.contains { $0.name == "keys" && $0.state == .failed })
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func rejectedVimReplayAllowsCorrectedInsert() async throws {
        let host = try VimWriterHost()
        let bad: VimWriterStep = { turn in
            ("keys", ["reference": turn.reference, "keys": ":1a<CR><Esc>:w<CR>"])
        }
        let steps: [VimWriterStep] = [
            { _ in ("workspace.create", ["title": "Repair", "entry": "index.html"]) },
            bad,
            { turn in
                try ok(
                    turn.lastResult.contains("E492") && turn.lastResult.contains("unsupportedCommand"),
                    "editor rejection")
                return ("read", ["path": "index.html"])
            },
            bad,
            { turn in
                let feedback = try JSONDecoder().decode([String: String].self, from: Data(turn.lastResult.utf8))
                let details = try JSONDecoder().decode(
                    [String: String].self, from: Data((feedback["details"] ?? "").utf8))
                try ok(
                    feedback["status"] == "failed" && details["executed"] == "false", "replay refused before execution")
                return ("insert", ["reference": turn.reference, "entry": "O", "text": "<main>fixed</main>"])
            },
            { _ in ("render", [:]) },
            { _ in ("finish", ["summary": "fixed"]) },
        ]
        _ = try await runCase(steps, sources: [:], goal: "Repair the page", host: host)
        #expect(try await host.published().files["index.html"]?.contains("<main>fixed</main>") == true)
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func alternatingVimErrorsExhaustToolRecovery() async throws {
        let host = try VimWriterHost()
        var steps: [VimWriterStep] = [{ _ in ("workspace.create", ["title": "Repair", "entry": "index.html"]) }]
        for keys in [":1a<CR><Esc>:w<CR>", ":1O<Esc>:w<CR>", ":1a<CR><Esc>:w<CR>"] {
            steps.append { turn in ("keys", ["reference": turn.reference, "keys": keys]) }
        }
        let model = VimWriterScript(steps: steps, sources: [:])
        try await host.start(model: model)
        #expect(try await host.run("Repair the page") == "failed")
        #expect(await model.turns.count == steps.count)
        #expect(await model.failures.isEmpty)
        let record = try #require(try await host.records.writerExecutions.delegations(before: nil, limit: 1).first)
        #expect(record.failure?.contains("Tool correction") == true)
        let rows = try await host.records.writerMessages.messages(ownerID: record.workspaceID, after: nil, limit: 30)
        let calls = try rows.filter { $0.kind == "response" }.flatMap {
            try JSONDecoder().decode(WriterModelRequest.self, from: $0.detail).toolCalls
        }.filter { $0.name == "keys" }
        #expect(calls.map { $0.state } == [.failed, .failed, .failed])
        #expect(calls.map { $0.failureDiagnostic?.details["executed"] } == ["true", "true", "false"])
        #expect(calls.map { $0.output != nil } == [true, true, false])
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func multifileCounterThroughVim() async throws {
        let host = try VimWriterHost()
        let goal =
            "制作一个极简计数器demo，恰好三个文件index.html、style.css、app.js。标题是计数器，按钮id=increment，数字id=count，初始0，点击加1。HTML用相对路径引用CSS和JS。HTML里保留注释KEEP_ME。不要额外功能。"
        _ = try await runCase(multifileSteps, sources: counterSources, goal: goal, host: host)
        let project = try await host.published()
        #expect(project.files == ["index.html": counterHTML, "style.css": counterCSS, "app.js": counterJS])
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func partialResumeChangesOnlyTitles() async throws {
        let second = try VimWriterHost()
        let steps: [VimWriterStep] = [
            { _ in ("workspace.search", ["query": "计数器"]) },
            { turn in ("workspace.open", ["workspaceID": try workspaceID(fromState: turn.state)]) },
            { turn in
                // Reopening resumes the workspace's Vim session at the buffer the last delegation left active.
                try ok(turn.path == "app.js", "resumed session keeps its last buffer")
                return ("openBuffer", ["path": "index.html", "reference": turn.reference])
            },
            { turn in
                try ok(turn.viewport.contains("<title>计数器</title>"), "read index before editing")
                return ("ex", ["reference": turn.reference, "command": "%s/<title>计数器</<title>中文测试计数器</"])
            },
            { turn in ("keys", ["reference": turn.reference, "keys": "/<lt>h1>/e<CR>lct<lt>中文测试计数器<Esc>"]) },
            { _ in ("render", [:]) },
            { _ in ("finish", ["summary": "标题已更新"]) },
        ]
        try await runAfterCounter(steps, goal: "继续已有计数器，只将页面标题和主标题改为“中文测试计数器”", host: second)
        let project = try await second.published()
        let expected = counterHTML.replacingOccurrences(of: "<title>计数器</title>", with: "<title>中文测试计数器</title>")
            .replacingOccurrences(of: "<h1>计数器</h1>", with: "<h1>中文测试计数器</h1>")
        #expect(project.files["index.html"] == expected)
        #expect(project.files["app.js"] == counterJS && project.files["style.css"] == counterCSS)
        try await second.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func fileOperationsMoveEditCreateAndRemove() async throws {
        let second = try VimWriterHost()
        let steps: [VimWriterStep] = [
            { _ in ("workspace.search", ["query": "计数器"]) },
            { turn in ("workspace.open", ["workspaceID": try workspaceID(fromState: turn.state)]) },
            { _ in ("list", [:]) },
            { turn in
                try ok(turn.lastResult.contains("app.js"), "listed app.js")
                return ("search", ["query": "app.js"])
            },
            { turn in
                try ok(turn.lastResult.contains("index.html"), "found reference")
                return ("move", ["path": "app.js", "destination": "assets/main.js", "treeRevision": turn.treeRevision])
            },
            { turn in ("openBuffer", ["path": "index.html", "reference": turn.reference]) },
            { turn in
                ("ex", ["reference": turn.reference, "command": #"%s/src="app.js"/src="assets\/main.js"/"#])
            },
            { turn in
                try ok(turn.viewport.contains("assets/main.js"), "script path updated")
                return ("createFile", ["path": "notes.txt", "treeRevision": turn.treeRevision])
            },
            { turn in ("openBuffer", ["path": "notes.txt", "reference": turn.reference]) },
            { turn in ("insert", ["reference": turn.reference, "entry": "i", "text": "临时备注"]) },
            { turn in
                try ok(turn.viewport.contains("临时备注"), "read notes")
                return ("openBuffer", ["path": "index.html", "reference": turn.reference])
            },
            { turn in ("remove", ["path": "notes.txt", "treeRevision": turn.treeRevision]) },
            { _ in ("render", [:]) },
            { _ in ("finish", ["summary": "文件已整理"]) },
        ]
        try await runAfterCounter(steps, goal: "移动 app.js 到 assets/main.js 并更新引用", host: second)
        let project = try await second.published()
        #expect(Set(project.files.keys) == ["index.html", "style.css", "assets/main.js"])
        #expect(project.files["assets/main.js"] == counterJS)
        #expect(project.files["index.html"]?.contains(#"<script src="assets/main.js"></script>"#) == true)
        #expect(project.files["index.html"]?.contains("KEEP_ME") == true)
        try await second.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func markdownReport() async throws {
        let host = try VimWriterHost()
        let report = """
            # Writer测试报告

            1. 创建工作区
            2. 写入内容
            3. 渲染检查

            | 步骤 | 结果 |
            | --- | --- |
            | 渲染 | 通过 |

            ```js
            console.log("ok");
            ```

            """
        let steps: [VimWriterStep] = [
            { _ in ("workspace.create", ["title": "Writer测试报告", "entry": "document.md"]) },
            { turn in ("generateInsert", ["reference": turn.reference, "entry": "i", "instruction": "MARKDOWN_REPORT"])
            },
            { _ in ("render", [:]) },
            { _ in ("finish", ["summary": "报告已完成"]) },
        ]
        _ = try await runCase(
            steps, sources: ["MARKDOWN_REPORT": report], goal: "写一个简短Markdown测试报告document.md", host: host)
        let text = try #require(try await host.published().files["document.md"])
        #expect(text == report && text.split(separator: "\n", omittingEmptySubsequences: false).count <= 21)
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func diagramPage() async throws {
        let host = try VimWriterHost()
        let page = """
            <!DOCTYPE html>
            <html><body>
            <svg viewBox="0 0 200 120"><rect x="10" y="10" width="80" height="30"/><text x="20" y="30">开始</text>
            <line x1="50" y1="40" x2="50" y2="80"/><rect x="10" y="80" width="80" height="30"/><text x="20" y="100">测试</text></svg>
            </body></html>

            """
        let steps: [VimWriterStep] = [
            { _ in ("workspace.create", ["title": "测试流程图", "entry": "index.html"]) },
            { turn in ("generateInsert", ["reference": turn.reference, "entry": "i", "instruction": "FLOW_DIAGRAM"]) },
            { _ in ("render", [:]) },
            { _ in ("finish", ["summary": "流程图已完成"]) },
        ]
        _ = try await runCase(steps, sources: ["FLOW_DIAGRAM": page], goal: "绘制一份简单的测试流程图", host: host)
        #expect(try await host.published().files["index.html"]?.contains("<svg") == true)
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func javascriptRepairLoop() async throws {
        let host = try VimWriterHost()
        let html = """
            <!DOCTYPE html>
            <html><body><p id="count">0</p><button id="increment">+1</button><script src="app.js"></script></body></html>

            """
        let steps: [VimWriterStep] = [
            { _ in ("workspace.create", ["title": "修复测试", "entry": "index.html"]) },
            { turn in ("generateInsert", ["reference": turn.reference, "entry": "i", "instruction": "REPAIR_HTML"]) },
            { turn in ("openBuffer", ["path": "app.js", "reference": turn.reference]) },
            { turn in
                ("insert", ["reference": turn.reference, "entry": "i", "text": "throw new Error(\"WRITER_TEST\");\n"])
            },
            { _ in ("render", [:]) },
            { turn in
                try ok(turn.lastResult.contains("WRITER_TEST"), "render reported the error")
                try ok(turn.viewport.contains("throw new Error"), "app.js visible before repair")
                return ("generateInsert", ["reference": turn.reference, "entry": "ggcG", "instruction": "REPAIR_JS"])
            },
            { _ in ("render", [:]) },
            { turn in
                try ok(turn.lastResult.contains("observed"), "render clean")
                return ("finish", ["summary": "已修复"])
            },
        ]
        _ = try await runCase(
            steps, sources: ["REPAIR_HTML": html, "REPAIR_JS": counterJS], goal: "创建最小两个文件并测试修复循环",
            host: host)
        let project = try await host.published()
        #expect(project.files["app.js"] == counterJS && project.files["index.html"] == html)
        #expect(await host.renders.renders.count == 2)
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(3)))
    func repeatedNavigationsKeepOneCurrentView() async throws {
        let host = try VimWriterHost()
        var steps = Array(multifileSteps.dropLast(2))
        // Sixteen navigation rounds stay below the stall limit.
        for index in 0..<8 {
            let file = ["index.html", "style.css", "app.js"][index % 3]
            steps.append { turn in ("openBuffer", ["path": file, "reference": turn.reference]) }
            steps.append { turn in
                try ok(turn.path == file, "switched to \(file)")
                return ("keys", ["reference": turn.reference, "keys": index % 2 == 0 ? "G" : "gg"])
            }
        }
        steps += [{ _ in ("render", [:]) }, { _ in ("finish", ["summary": "完成"]) }]
        let model = try await runCase(
            steps, sources: counterSources, goal: "制作计数器并浏览文件", host: host, seconds: 150)
        #expect(await model.turns.count == steps.count)
        #expect(await model.stallAdvisories == 2)
        // The Vim backend offers its line-range read as `read`.
        #expect(await model.turns.last?.tools.contains("read") == true)
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func anEarlierDelegationOfTheWorkspaceReachesTheNextOneAsLabelledHistory() async throws {
        let host = try VimWriterHost()
        let second: [VimWriterStep] = [
            { _ in ("workspace.search", ["query": "计数器"]) },
            { turn in ("workspace.open", ["workspaceID": try workspaceID(fromState: turn.state)]) },
            { _ in ("finish", ["summary": "只查看了作品"]) },
        ]
        let model = VimWriterScript(steps: multifileSteps + second, sources: counterSources)
        try await host.start(model: model)
        #expect(try await host.run("制作计数器") == "completed")
        let firstRequests = await model.editingRequests.count
        #expect(try await host.run("看一下计数器") == "completed")
        let requests = await model.editingRequests
        // The first delegation began with no history: system, its goal and the State.
        #expect(requests.first?.filter { $0.role == .assistant }.isEmpty == true)
        // The second delegation's editing requests carry the first as a labelled projection before their own goal.
        let laterRequests = requests.dropFirst(firstRequests)
        let messages = try #require(laterRequests.first)
        let goal = try #require(messages.firstIndex { $0.role == .user && $0.content == "看一下计数器" })
        let earlier = try #require(messages.firstIndex { $0.role == .user && $0.content == "制作计数器" })
        let projection = messages[earlier + 1]
        #expect(earlier < goal && projection.role == .assistant)
        #expect(
            projection.content.hasPrefix("[该工作区的历史委托结果]") || projection.content.hasPrefix("[Earlier delegation result"))
        #expect(projection.content.contains("3 completed file edits") || projection.content.contains("3 次"))
        #expect(!messages[..<goal].contains { $0.role == .tool || !$0.toolCalls.isEmpty })
        // Shared workflows are projected against the registered aliases in the actual editing request.
        let policy = try #require(messages.first).content
        let system = try #require(messages.last).content
        #expect(!policy.contains("Vim editing guide") && !policy.contains("看一下计数器"))
        #expect(system.contains("AgentTask.list") && system.contains("看一下计数器"))
        #expect(system.contains("Vim editing guide") && !system.contains("```xml") && !system.contains("<Vim."))
        #expect(system.contains("read(path=\"game.js\", line=1, count=40)") && system.contains("For replace use"))
        #expect(
            !system.contains("[[") && !system.contains("Vim.Files.viewLines")
                && !system.contains("resumeWorkspace with"))
        try await host.stop()
    }

    @Test(VimWriterCatalog(), .timeLimit(.minutes(1)))
    func navigationWithoutChangesStopsAsStalled() async throws {
        let host = try VimWriterHost()
        let setup = Array(multifileSteps.dropLast(2))
        var steps = setup
        for index in 0..<40 {
            steps.append { turn in ("keys", ["reference": turn.reference, "keys": index % 2 == 0 ? "G" : "gg"]) }
        }
        let model = VimWriterScript(steps: steps, sources: counterSources)
        try await host.start(model: model)
        #expect(try await host.run("修复计数器") == "failed")
        // The rounds after the last edit: advisories after 6 and 12, then the stall limit of 20 ends the run.
        #expect(await model.turns.count == setup.count + 20)
        #expect(await model.stallAdvisories == 2)
        #expect(await model.failures.isEmpty)
        try await host.stop()
    }
}
