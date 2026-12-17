import Actions
import AgentCore
import Foundation
import ModelKit
import Testing
import UI

@testable import Agents

private actor WriterScriptModel: ChatCapability {
    nonisolated var availability: CapabilityAvailability { .available }
    nonisolated let supportsToolCalls = true
    private var scripts: [[ChatEvent]]
    var requests: [ChatRequest] = []
    init(_ scripts: [[ChatEvent]]) { self.scripts = scripts }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        guard !scripts.isEmpty else { throw WriterFailure.incomplete }
        let script = scripts.removeFirst()
        let pair = InferenceSession<ChatEvent>.make(
            limits: try .init(capacity: 256, maximumEventBytes: nil), estimatedBytes: { $0.estimatedBytes })
        for event in script { try pair.emitter.yield(event) }
        pair.emitter.finish()
        return pair.session
    }
}
private actor WriterStreamProbe {
    var chunks: [String] = []
    var completed = false
    var aborted = false
    func append(_ text: String) { chunks.append(text) }
    func complete() -> String {
        completed = true
        return "Saved draft"
    }
    func abort() { aborted = true }
}
private func writerDefinitions(_ names: [String] = ["edit", "finish", "list", "read", "render", "replace"]) throws
    -> [ChatToolDefinition]
{
    try names.map { name in
        try .init(
            declaration: JSONSerialization.data(withJSONObject: [
                "type": "function",
                "function": [
                    "name": name, "parameters": ["type": "object", "properties": [:]],
                ],
            ]))
    }
}

@Test(.actionCatalog) func writerReadSchemaExposesIntegerAndStringRangeParameters() throws {
    let app = try ActionCapabilityNode(
        path: "Editor", summary: "Workspaces",
        children: ActionCapabilityNode.modules(
            for: "Editor",
            actions: CapabilityModules.declarations.filter { $0.path.domain == "Editor" },
            states: []))
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [app])
    let definitions = try WriterToolProjection.editing(ActionCapabilityDirectory(root: root), backend: .editor)
        .definitions()
    let read = try #require(definitions.first { $0.name == "read" })
    let definition = try JSONDecoder().decode(NativeToolDefinition.self, from: read.declaration)
    for key in ["line", "offset", "limit"] {
        #expect(definition.function.parameters.properties[key]?.type == "integer")
    }
    #expect(definition.function.parameters.properties["path"]?.type == "string")
}

@Test(.actionCatalog, arguments: [false, true]) func writerSeparatesNativeControlAndUnescapedContentStream(large: Bool)
    async throws
{
    let fragment = "<h1>中文 & \"emoji 🌍\"</h1>"
    let chunks =
        large ? Array(repeating: String(repeating: fragment, count: 1000), count: 12) : fragment.map(String.init)
    let source = chunks.joined()
    let model = WriterScriptModel([
        [
            .text(String(repeating: "Planning ", count: 1000)),
            .toolCall(.init(id: "edit", name: "edit", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
        chunks.map(ChatEvent.text) + [.finished(.stop)],
        [
            .toolCall(.init(id: "finish", name: "finish", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
    ])
    let probe = WriterStreamProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            call.id == "edit"
                ? .write(.init(streamID: "runtime-owned", path: "index.html", instruction: "Create HTML"))
                : .finished("完成")
        },
        append: { id, chunk in
            #expect(id == "runtime-owned")
            await probe.append(chunk)
        },
        complete: { _ in await probe.complete() }, abort: { _ in await probe.abort() })
    #expect(try await WriterControlLoop(model: model).run(goal: "画图", scope: "task", tools: tools) == "完成")
    #expect(await probe.chunks.joined() == source)
    #expect(await probe.completed)
    #expect(await !probe.aborted)
    let requests = await model.requests
    #expect(requests.count == 3)
    #expect(requests.allSatisfy { $0.maximumOutputTokens == nil })
    #expect(requests[1].tools.isEmpty)
    #expect(!requests[2].messages.contains { $0.content.contains(source) })
    #expect(requests[2].messages.contains { $0.role == .tool && $0.toolCallID == "edit" })
}
@Test(.actionCatalog) func writerTruncatedContentAbortsWithoutCommitting() async throws {
    let model = WriterScriptModel([
        [
            .toolCall(.init(id: "edit", name: "edit", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
        [.text("partial"), .finished(.lengthLimit)],
        [.text("partial"), .finished(.lengthLimit)],
        [.text("partial"), .finished(.lengthLimit)],
    ])
    let probe = WriterStreamProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { _ in .write(.init(streamID: "s", path: "notes.txt", instruction: "Text")) },
        append: { _, text in await probe.append(text) }, complete: { _ in await probe.complete() },
        abort: { _ in await probe.abort() })
    await #expect(throws: WriterRecoveryFailure.self) {
        try await WriterControlLoop(model: model).run(goal: "Write", scope: "t", tools: tools)
    }
    #expect(await probe.aborted)
    #expect(await !probe.completed)
}

@Test(.actionCatalog) func artifactIncrementalCheckpointsHandleSplitQuotesFencesAndUnicode() throws {
    var html = Actions.ArtifactContentParser(path: "index.html")
    var source = ""
    for chunk in ["<h1 title=\"", "a>", "b\">中", "文 & e", "\u{301}", "</h1>"] {
        source += chunk
        html.append(chunk)
    }
    #expect(html.checkpoint(in: source) == source)
    var pending = Actions.ArtifactContentParser(path: "index.html")
    pending.append("<div title=\"unfinished>")
    #expect(pending.checkpoint(in: "<div title=\"unfinished>").isEmpty)
    var markdown = Actions.ArtifactContentParser(path: "document.md")
    var text = ""
    for chunk in ["`", "`", "`js\n", "const a = 1;", "\n", "```\n"] {
        text += chunk
        markdown.append(chunk)
    }
    #expect(markdown.checkpoint(in: text) == text)
}

@Test(.actionCatalog) func writerCompletesWhenModelFinishesBeyondFormerRoundBudget() async throws {
    let steps = (0..<30).map { index -> [ChatEvent] in
        [
            .toolCall(.init(id: "read-\(index)", name: "list", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ]
    }
    let model = WriterScriptModel(
        steps + [
            [
                .toolCall(.init(id: "finish", name: "finish", argumentsJSON: "{}")),
                .finished(.toolCalls),
            ]
        ])
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { $0.id == "finish" ? .finished("完成") : .observation("Files checked") },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in })
    #expect(try await WriterControlLoop(model: model).run(goal: "检查多文件后完成", scope: "task", tools: tools) == "完成")
    #expect(await model.requests.count == 31)
    #expect(await model.requests.allSatisfy { $0.messages[1].content == "检查多文件后完成" })
}

@Test @MainActor func artifactMarkdownRendersStructuredContentAndEscapesMarkup() async throws {
    let rendered = try await ArtifactTextRendering.document(
        """
        # Title

        **bold** *italic* `code`
        [safe](https://example.com) [bad](javascript:alert)

        <script>bad</script>

        1. first
           - nested

        | 名称 | 状态 |
        | --- | --- |
        | 测试 | 完成 |
        """,
        markdown: true)
    #expect(rendered.html.contains("<strong>bold</strong>"))
    #expect(rendered.html.contains("<em>italic</em>"))
    #expect(rendered.html.contains("<code>code</code>"))
    #expect(rendered.html.contains("href=\"https://example.com\""))
    #expect(!rendered.html.contains("href=\"javascript:"))
    #expect(!rendered.html.contains("<script>"))
    #expect(rendered.html.contains("&lt;script&gt;"))
    #expect(rendered.html.contains("<ol>") && rendered.html.contains("<ul>"))
    #expect(rendered.html.contains("<table>") && rendered.html.contains("<td>完成</td>"))
    #expect(rendered.diagnostics.isEmpty)
}

@Test @MainActor func artifactMarkdownEmbedsWorkspaceSVGImages() async throws {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4"/></svg>"#
    let rendered = try await ArtifactTextRendering.document(
        "![控制图](figures/a.svg)\n\n![越界](../secret.svg)\n\n[打开](figures/a.svg)",
        markdown: true, path: "doc.md", files: ["figures/a.svg": svg, "../secret.svg": svg])
    #expect(rendered.html.contains(#"<img alt="控制图""#) && rendered.html.contains("data:image/svg+xml;base64,"))
    #expect(rendered.html.contains("越界") && !rendered.html.contains(#"alt="越界""#))
    #expect(!rendered.html.contains("<a "))
}

@Test @MainActor func artifactMarkdownRendersMultipleMermaidImagesAndKeepsInvalidSource() async throws {
    let rendered = try await ArtifactTextRendering.document(
        """
        # 软件工程流程图

        ```mermaid
        flowchart TD
          A[开始] --> B{可行}
          B -->|是| C[需求分析]
          B -->|否| D[结束]
        ```

        ```mermaid
        flowchart TD
          A[broken
        ```

        ~~~MERMAID
        sequenceDiagram
          开发者->>系统: 提交
        ~~~

        ```text
        flowchart TD
        ```
        """,
        markdown: true, language: .simplifiedChinese)
    let pattern = try NSRegularExpression(pattern: #"data:image/svg\+xml;base64,([A-Za-z0-9+/=]+)"#)
    let html = rendered.html as NSString
    let images = pattern.matches(in: rendered.html, range: NSRange(location: 0, length: html.length))
    try #require(images.count == 2, "Diagnostics: \(rendered.diagnostics)")
    let charts = try images.map { match in
        String(decoding: try #require(Data(base64Encoded: html.substring(with: match.range(at: 1)))), as: UTF8.self)
    }
    #expect(charts[0].contains("<svg") && charts[0].contains("需求分析"))
    #expect(charts[1].contains("<svg") && charts[1].contains("提交"))
    #expect(rendered.diagnostics.contains("Could not render diagram 2"))
    #expect(rendered.html.contains("无法渲染 Mermaid 图表 2"))
    #expect(rendered.html.contains("alt=\"Mermaid 图表 1\""))
    #expect(rendered.html.contains("A[broken"))
    #expect(rendered.html.contains("<code class=\"language-text\">flowchart TD"))
    #expect(!rendered.html.contains("<script"))
}
@Test(.actionCatalog) func artifactRemovalPreservesUnrelatedReadReferences() async throws {
    let editor = ArtifactEditing(draft: try .init(files: ["index.html": "home", "old.css": "red"]))
    let reference = try await editor.read(path: "old.css")
    let home = try await editor.read(path: "index.html")
    let next = try await editor.remove(path: "old.css", reference: reference.reference)
    #expect(next.files["old.css"] == nil)
    #expect(next.files["index.html"] == "home")
    let stream = try await editor.begin(path: "index.html", reference: home.reference)
    try await editor.cancel(stream)
    await #expect(throws: ArtifactWorkspaceError.readRequired) {
        try await editor.begin(path: "old.css", reference: reference.reference)
    }
}

@Test(.actionCatalog) func writerCancellationJoinsUncancelledDraftCleanup() async throws {
    let model = WriterScriptModel([
        [
            .toolCall(.init(id: "edit", name: "edit", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
        [.text("partial"), .finished(.stop)],
    ])
    let probe = WriterStreamProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { _ in .write(.init(streamID: "s", path: "notes.txt", instruction: "Write")) },
        append: { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }, complete: { _ in await probe.complete() },
        abort: { _ in
            #expect(!Task.isCancelled)
            await probe.abort()
        })
    let task = Task { try await WriterControlLoop(model: model).run(goal: "Write", scope: "task", tools: tools) }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await probe.aborted)
    #expect(await !probe.completed)
}

@Test(.actionCatalog) func writerRelatedContextAndLineReadsKeepUnicodeAndFileVersions() async throws {
    let editor = ArtifactEditing(
        draft: try .init(files: [
            "index.html": "<div class=diagram>🌍</div>\nkeep\nend", "style.css": ".diagram {color:red}",
        ]))
    let html = try await editor.readLines(path: "index.html", line: 2, count: 1)
    #expect(html.content == "keep\n")
    #expect(html.startLine == 2)
    let css = try await editor.read(path: "style.css")
    #expect(try await editor.relatedFiles([css.reference]).first?.text == ".diagram {color:red}")
    let stream = try await editor.begin(path: "index.html", reference: html.reference)
    try await editor.append("changed\n", to: stream)
    _ = try await editor.finish(stream)
    #expect(try await editor.relatedFiles([css.reference]).first?.text.contains(".diagram") == true)
    await #expect(throws: ArtifactWorkspaceError.readRequired) { try await editor.relatedFiles([html.reference]) }
    #expect(await editor.snapshot().files["index.html"] == "<div class=diagram>🌍</div>\nchanged\nend")
}

@Test(.actionCatalog) func writerSubtreeMovesAreAtomicAndRequireEveryAffectedRead() async throws {
    let initial = try ArtifactDraft(files: ["assets/a.css": "red", "assets/b.js": "ok", "index.html": "home"])
    let editor = ArtifactEditing(draft: initial)
    _ = try await editor.read(path: "assets/a.css")
    await #expect(throws: ArtifactWorkspaceError.readRequired) {
        try await editor.relocate(path: "assets", destination: "styles")
    }
    #expect(await editor.snapshot().files == initial.files)
    _ = try await editor.read(path: "assets/b.js")
    await #expect(throws: ArtifactWorkspaceError.invalidPath) {
        try await editor.relocate(path: "assets", destination: "../outside")
    }
    #expect(await editor.snapshot().files == initial.files)
    let moved = try await editor.relocate(path: "assets", destination: "styles")
    #expect(moved.files["styles/a.css"] == "red")
    #expect(moved.files["assets/a.css"] == nil)
    try await editor.restore(initial)
    #expect(await editor.snapshot().files == initial.files)
}

@Test(.actionCatalog) func writerContentReceivesUpdatedGoalRelatedSourceAndFormatPolicy() async throws {
    let model = WriterScriptModel([
        [
            .toolCall(.init(id: "edit", name: "edit", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
        [.text(".diagram {color:red}"), .finished(.stop)],
        [
            .toolCall(.init(id: "finish", name: "finish", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
    ])
    let probe = WriterStreamProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            call.id == "edit"
                ? .write(
                    .init(
                        streamID: "s", path: "style.css", instruction: "File: misleading.md\nUpdate {{goal}}",
                        selection: .init(start: 3, end: 8, before: "old", selected: "\ncss\n", after: "tail"),
                        relatedFiles: [
                            .init(path: "index.html", version: 2, start: 0, end: 19, text: "<div class=diagram>")
                        ]))
                : .finished("done")
        }, append: { _, text in await probe.append(text) }, complete: { _ in await probe.complete() },
        abort: { _ in await probe.abort() })
    let updates = WriterOneShotRevision()
    _ = try await WriterControlLoop(model: model).run(
        goal: "draw", scope: "task", tools: tools, revisions: { await updates.take() })
    let request = try #require(await model.requests.dropFirst().first)
    let user = try #require(request.messages.first { $0.role == .user }).content
    #expect(user.contains("Use red"))
    #expect(user.contains("File: style.css\nFile: misleading.md\nUpdate {{goal}}"))
    #expect(user.contains("range 3..<8. Selected range begins with newline: true; ends with newline: true."))
    #expect(user.contains("Before (data):\nold\nSelected (data):\n\ncss\n\nAfter (data):\ntail"))
    #expect(user.contains("Related file index.html, version 2, range 0..<19 (data):\n<div class=diagram>"))
    #expect(request.messages.contains { $0.role == .system && $0.content.contains("WebKit") })
}

private actor WriterFailureProbe {
    var renders = 0
    func render() throws -> WriterToolOutcome {
        renders += 1
        if renders == 1 { throw WriterToolFailure("Render failed; correct the draft") }
        return .observation("Rendered")
    }
}

@Test(.actionCatalog, arguments: [false, true]) func writerDoesNotRepeatFailedEffectsUntilDraftChanges(repair: Bool)
    async throws
{
    func control(_ id: String, _ name: String) -> [ChatEvent] {
        [.toolCall(.init(id: id, name: name, argumentsJSON: "{}")), .finished(.toolCalls)]
    }
    var script = [control("first", "render")]
    if repair {
        script += [control("edit", "edit"), [.text("Fixed"), .finished(.stop)]]
    }
    script.append(control("second", "render"))
    if repair {
        script.append(control("finish", "finish"))
    } else {
        script.append(control("third", "render"))
    }
    let model = WriterScriptModel(script)
    let probe = WriterFailureProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            if ["first", "second"].contains(call.id) { return try await probe.render() }
            if call.id == "edit" { return .write(.init(streamID: "s", path: "index.html", instruction: "Fix")) }
            return .finished("Done")
        }, append: { _, _ in }, complete: { _ in "Draft changed" }, abort: { _ in })
    if repair {
        #expect(try await WriterControlLoop(model: model).run(goal: "Draw", scope: "t", tools: tools) == "Done")
        #expect(await probe.renders == 2)
    } else {
        await #expect(throws: WriterRecoveryFailure.self) {
            try await WriterControlLoop(model: model).run(goal: "Draw", scope: "t", tools: tools)
        }
        #expect(await probe.renders == 1)
        #expect(await model.requests.count == 3)
    }
}

@Test(.actionCatalog) func invalidReadRangesDoNotMasqueradeAsStorageCapacity() async throws {
    let editor = ArtifactEditing(draft: try ArtifactDraft(files: ["index.html": "hello"]))
    await #expect(throws: ArtifactWorkspaceError.invalidReadRange) {
        try await editor.readLines(path: "index.html", line: 1, count: 0)
    }
    await #expect(throws: ArtifactWorkspaceError.invalidReadRange) {
        try await editor.read(path: "index.html", offset: 6)
    }
    #expect(ArtifactWorkspaceError.invalidReadRange.description.contains("line/offset"))
    #expect(!ArtifactWorkspaceError.invalidReadRange.description.contains("capacity"))
}

private struct WriterRetryModelError: Error, ChatFailureProviding {
    let chatFailure: ChatFailureDiagnostic
}
private actor WriterRetryModel: ChatCapability {
    enum Step: Sendable {
        case events([ChatEvent])
        case failure(ChatFailureDiagnostic)
    }
    nonisolated var availability: CapabilityAvailability { .available }
    nonisolated let supportsToolCalls = true
    var requests: [ChatRequest] = []
    var steps: [Step]
    init(_ steps: [Step]) { self.steps = steps }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        requests.append(request)
        guard !steps.isEmpty else { throw WriterFailure.incomplete }
        switch steps.removeFirst() {
        case .failure(let error): throw WriterRetryModelError(chatFailure: error)
        case .events(let events):
            let pair = InferenceSession<ChatEvent>.make(limits: try .init(), estimatedBytes: { $0.estimatedBytes })
            for event in events { try pair.emitter.yield(event) }
            pair.emitter.finish()
            return pair.session
        }
    }
}
private func writerControl(_ id: String, _ command: String) -> [ChatEvent] {
    [
        .toolCall(.init(id: id, name: command, argumentsJSON: "{}")),
        .finished(.toolCalls),
    ]
}
private func writerFinishTools() throws -> WriterTools {
    WriterTools(
        definitions: try writerDefinitions(), execute: { _ in .finished("Done") },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in })
}

@Test(.actionCatalog, arguments: [408, 429, 503, 401, 403, 422])
func writerRetriesTransientHTTPButNotPermanentRejections(status: Int)
    async throws
{
    let transient = [408, 429, 503].contains(status)
    let model = WriterRetryModel([
        .failure(.init(.httpStatus, stage: .http, statusCode: status)), .events(writerControl("finish", "finish")),
    ])
    if transient {
        #expect(
            try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: writerFinishTools())
                == "Done"
        )
    } else {
        await #expect(throws: WriterRetryModelError.self) {
            try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: writerFinishTools())
        }
    }
    #expect(await model.requests.count == (transient ? 2 : 1))
    #expect(await model.requests.allSatisfy { $0.maximumOutputTokens == nil })
}

@Test(.actionCatalog) func writerStopsAfterThreeTransportAttemptsWithOriginalCause() async throws {
    let model = WriterRetryModel(
        Array(
            repeating: .failure(.init(.transport, stage: .stream, networkReason: .timeout, networkCode: -1001)),
            count: 3))
    do {
        _ = try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: writerFinishTools())
        Issue.record("Expected exhausted recovery")
    } catch let failure as WriterRecoveryFailure {
        #expect(failure.attempts == 3 && failure.phase == "Control request")
        #expect((failure.underlying as? WriterRetryModelError)?.chatFailure.networkCode == -1001)
    }
    #expect(await model.requests.count == 3)
}

@Test(.actionCatalog) func writerCorrectsPlainTextControlAndInvalidTerminalBatchBeforeEffects() async throws {
    let model = WriterScriptModel([
        [.text("I will draw it"), .finished(.stop)],
        [
            .toolCall(.init(id: "finish-early", name: "finish", argumentsJSON: "{}")),
            .toolCall(.init(id: "edit-early", name: "edit", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
        writerControl("finish", "finish"),
    ])
    #expect(
        try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: writerFinishTools()) == "Done")
    let requests = await model.requests
    #expect(requests.count == 3)
    #expect(requests[1].messages.contains { $0.content.contains("the delegation is still active") })
    for id in ["finish-early", "edit-early"] {
        #expect(
            requests[2].messages.contains {
                $0.role == .tool && $0.toolCallID == id && $0.content.contains("Not executed")
            })
    }
}

private actor WriterRetryEditor {
    let editor: ArtifactEditing
    var streams: [String] = []
    var aborted = 0
    var commits = 0
    let commitFails: Bool
    init(commitFails: Bool = false) throws {
        self.commitFails = commitFails
        editor = ArtifactEditing(draft: try ArtifactDraft(files: [:]))
    }
    func begin() async throws -> WriterToolOutcome {
        let id = try await editor.begin(path: "index.html")
        streams.append(id.uuidString)
        return .write(.init(streamID: id.uuidString, path: "index.html", instruction: "Create demo"))
    }
    func append(_ id: String, _ text: String) async throws {
        try await editor.append(text, to: #require(UUID(uuidString: id)))
    }
    func abort(_ id: String) async throws {
        #expect(!Task.isCancelled)
        aborted += 1
        try await editor.cancel(#require(UUID(uuidString: id)))
    }
    func complete(_ id: String) async throws -> String {
        commits += 1
        if commitFails { throw WriterToolFailure("Commit uncertain") }
        _ = try await editor.finish(#require(UUID(uuidString: id)))
        return "Saved"
    }
}

@Test(.actionCatalog) func writerRegeneratesInterruptedContentInFreshTransactionWithoutDuplicatingPrefix() async throws
{
    let model = WriterScriptModel([
        writerControl("edit", "edit"), [.text("partial"), .finished(.lengthLimit)],
        [.text("<h1>Complete 🌍</h1>"), .finished(.stop)], writerControl("finish", "finish"),
    ])
    let probe = try WriterRetryEditor()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            call.id == "edit" ? try await probe.begin() : .finished("Done")
        }, append: { try await probe.append($0, $1) }, complete: { try await probe.complete($0) },
        abort: { try await probe.abort($0) })
    #expect(try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools) == "Done")
    let requests = await model.requests
    #expect(
        requests[2].messages.contains {
            $0.role == .system && $0.content.contains("Writer.runtime:") && $0.content.contains("writer.incomplete")
                && $0.content.contains("Failed source stream aborted")
        })
    let streams = await probe.streams
    #expect(streams.count == 2 && Set(streams).count == 2)
    #expect(await probe.aborted == 1)
    #expect(await probe.commits == 1)
    #expect(await probe.editor.snapshot().files["index.html"] == "<h1>Complete 🌍</h1>")
}

@Test(.actionCatalog) func writerNeverReplaysAnUncertainCommit() async throws {
    let model = WriterScriptModel([writerControl("edit", "edit"), [.text("complete"), .finished(.stop)]])
    let probe = try WriterRetryEditor(commitFails: true)
    let tools = WriterTools(
        definitions: try writerDefinitions(), execute: { _ in try await probe.begin() },
        append: { try await probe.append($0, $1) }, complete: { try await probe.complete($0) },
        abort: { try await probe.abort($0) })
    await #expect(throws: WriterToolFailure.self) {
        try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools)
    }
    #expect(await probe.streams.count == 1)
    #expect(await probe.commits == 1)
    #expect(await probe.aborted == 1)
    #expect(await model.requests.count == 2)
}

@Test(.actionCatalog) func writerCancellationDuringBackoffDoesNotStartAnotherRequest() async throws {
    let model = WriterRetryModel([.failure(.init(.transport, stage: .http, networkReason: .connection))])
    let tools = try writerFinishTools()
    let task = Task { try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools) }
    let deadline = ContinuousClock.now + .seconds(10)
    do {
        while await model.requests.isEmpty {
            guard ContinuousClock.now < deadline else {
                task.cancel()
                _ = await task.result
                throw WriterFailure.incomplete
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    } catch {
        task.cancel()
        _ = await task.result
        throw error
    }
    try await Task.sleep(for: .milliseconds(30))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await model.requests.count == 1)
}

@Test(.actionCatalog) func writerAbortFailurePreservesBothCausesAndStopsRecovery() async throws {
    let model = WriterScriptModel([writerControl("edit", "edit"), [.text("partial"), .finished(.lengthLimit)]])
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { _ in .write(.init(streamID: "s", path: "index.html", instruction: "Create demo")) },
        append: { _, _ in }, complete: { _ in "not committed" }, abort: { _ in throw WriterToolFailure("abort failed") }
    )
    do {
        _ = try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools)
        Issue.record("Expected cleanup failure")
    } catch let failure as WriterCleanupFailure {
        #expect(failure.primary as? WriterFailure == .incomplete)
        #expect((failure.cleanup as? WriterToolFailure)?.description == "abort failed")
    }
    #expect(await model.requests.count == 2)
}

@Test(.actionCatalog, arguments: ["html", "css", "js", "svg", "json"])
func writerRejectsSplitOuterCodeFencesBeforeCommit(format: String) throws {
    var prefix = WriterContentPrefix(path: "demo.\(format)")
    #expect(try prefix.consume(" \n`") == " \n")
    #expect(try prefix.consume("`") == "")
    #expect(throws: WriterContentFormatFailure.self) { try prefix.consume("`\(format)\nsource") }
    let failure = WriterDiagnostics.make(WriterContentFormatFailure(), stage: "File content request")
    #expect(failure.code == "writer.content.markdownWrapper")
    #expect(WriterRecovery.retryable(WriterContentFormatFailure()))
}

@Test(.actionCatalog) func writerContentPrefixPreservesMarkdownAndLegitimateTemplateLiterals() throws {
    var markdown = WriterContentPrefix(path: "document.md")
    #expect(try markdown.consume("```js\nconsole.log('你好')\n```\n") == "```js\nconsole.log('你好')\n```\n")
    var javascript = WriterContentPrefix(path: "app.js")
    #expect(try javascript.consume("`hello 🌍`;") == "`hello 🌍`;")
    var emptyTemplate = WriterContentPrefix(path: "app.js")
    #expect(try emptyTemplate.consume("``") == "")
    #expect(emptyTemplate.finish() == "``")
}

@Test(.actionCatalog) func writerWrappedContentRetriesWithCorrectionAndFreshStream() async throws {
    let model = WriterScriptModel([
        writerControl("edit", "edit"), [.text("`"), .text("``html\n<h1>Wrong wrapper</h1>\n```"), .finished(.stop)],
        [.text("<h1>你好 🌍</h1>"), .finished(.stop)], writerControl("finish", "finish"),
    ])
    let probe = try WriterRetryEditor()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            call.id == "edit" ? try await probe.begin() : .finished("Done")
        }, append: { try await probe.append($0, $1) }, complete: { try await probe.complete($0) },
        abort: { try await probe.abort($0) })
    #expect(try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools) == "Done")
    #expect(await probe.aborted == 1)
    #expect(await probe.commits == 1)
    #expect(await probe.editor.snapshot().files["index.html"] == "<h1>你好 🌍</h1>")
    #expect(await model.requests[2].messages.first?.content.contains("Previous attempt failed") == true)
}

@Test(.actionCatalog) func writerRepeatedOuterWrappersExhaustRecoveryWithoutPublishing() async throws {
    let wrapped: [ChatEvent] = [.text("```html\n<h1>Wrong</h1>\n```"), .finished(.stop)]
    let model = WriterScriptModel([writerControl("edit", "edit"), wrapped, wrapped, wrapped])
    let probe = try WriterRetryEditor()
    let tools = WriterTools(
        definitions: try writerDefinitions(), execute: { _ in try await probe.begin() },
        append: { try await probe.append($0, $1) }, complete: { try await probe.complete($0) },
        abort: { try await probe.abort($0) })
    do {
        _ = try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools)
        Issue.record("Expected format recovery exhaustion")
    } catch let error as WriterRecoveryFailure {
        #expect(error.attempts == 3)
        #expect(error.underlying is WriterContentFormatFailure)
    }
    #expect(await probe.aborted == 3)
    #expect(await probe.commits == 0)
    #expect(await probe.editor.snapshot().files.isEmpty)
}

@Test(.actionCatalog) func writerExactPatchesPreserveUnicodeAndAllSurroundingBytes() async throws {
    let source = "<!doctype html>\n  <title>计数器 🌍</title>\n<!-- KEEP_ME -->\n"
    let editor = ArtifactEditing(draft: try .init(files: ["index.html": source, "app.js": "const n = 0;\n"]))
    let read = try await editor.readLines(path: "index.html", line: 2, count: 1)
    let unchanged = try await editor.read(path: "app.js")
    let changed = try await editor.replace(
        path: "index.html", reference: read.reference, old: "计数器 🌍", new: "中文测试计数器 🌍")
    #expect(changed.files["index.html"] == source.replacingOccurrences(of: "计数器 🌍", with: "中文测试计数器 🌍"))
    #expect(changed.files["app.js"] == "const n = 0;\n")
    await #expect(throws: ArtifactWorkspaceError.readRequired) {
        try await editor.replace(path: "index.html", reference: read.reference, old: "中文测试计数器", new: "标题")
    }
    _ = try await editor.replace(path: "app.js", reference: unchanged.reference, old: "const n = 0;", new: "")
    #expect(await editor.snapshot().files["app.js"] == "\n")
}

@Test(.actionCatalog) func writerExactPatchesRejectAmbiguityAndCrossRangeWithoutMutation() async throws {
    let original = try ArtifactDraft(files: ["index.html": "same same\nunique\n", "other.txt": "same"])
    let editor = ArtifactEditing(draft: original)
    let first = try await editor.readLines(path: "index.html", line: 1, count: 1)
    for old in ["same", "absent", "unique", ""] {
        await #expect(throws: ArtifactWorkspaceError.ambiguousMatch) {
            try await editor.replace(path: "index.html", reference: first.reference, old: old, new: "changed")
        }
        #expect(await editor.snapshot().files == original.files)
    }
    await #expect(throws: ArtifactWorkspaceError.readRequired) {
        try await editor.replace(path: "other.txt", reference: first.reference, old: "same", new: "changed")
    }
    let narrow = try await editor.read(path: "index.html", offset: 0, limit: 4)
    _ = try await editor.replace(path: "index.html", reference: narrow.reference, old: "same", new: "different")
    #expect(await editor.snapshot().files["index.html"] == "different same\nunique\n")
}

private actor WriterAmendmentProbe {
    private(set) var calls: [String] = []
    private var pending = false

    func observe() -> WriterStateObservation {
        if pending {
            return .init(
                layer: .amendment(workspaceID: "workspace_9", recorded: 1),
                domain: "amendment:workspace_9#1", message: "")
        }
        return .init(
            layer: .editing(workspaceID: "workspace_9"), domain: "editing:workspace_9",
            message: "AgentTask.list", fingerprint: "same-files")
    }

    func take() -> [String] {
        guard calls == ["read"], !pending else { return [] }
        pending = true
        return ["Use red", "Increase font"]
    }

    func execute(_ call: ChatToolCall) -> WriterToolOutcome {
        calls.append(call.name)
        if call.name == "update" { pending = false }
        return call.name == "finish" ? .finished("Done") : .observation("receipt " + call.id)
    }
}

@Test(.actionCatalog) func writerIsolatesNewInputsAndRejectsRepeatedRegistrationWhenEditing() async throws {
    let model = WriterScriptModel([
        writerControl("before", "read"), writerControl("batch", "update"),
        writerControl("duplicate", "update"), writerControl("done", "finish"),
    ])
    let probe = WriterAmendmentProbe()
    var tools = WriterTools(
        definitions: try writerDefinitions(), entryDefinitions: nil, editingInstructions: "",
        execute: { await probe.execute($0) }, append: { _, _ in }, complete: { _ in "" },
        abort: { _ in }, refresh: {}, editingObservation: nil, observe: { await probe.observe() })
    tools.readyDefinitions = try writerDefinitions(["update", "send", "workspace.close"])
    let result = try await WriterControlLoop(model: model).run(
        goal: "Original brief", followUps: ["Recorded answer"], scope: "amend",
        tools: tools, revisions: { await probe.take() })
    #expect(result == "Done")
    #expect(await probe.calls == ["read", "update", "finish"])
    let requests = await model.requests
    try #require(requests.count == 4)
    #expect(requests[1].tools.map(\.name) == ["update"])
    let batch = requests[1].messages.filter { $0.role == .user }.map(\.content)
    try #require(batch.count == 2)
    #expect(batch[0].contains("Use red") && batch[1].contains("Increase font"))
    for request in requests.suffix(2) {
        #expect(!request.tools.contains { $0.name == "update" })
        #expect(request.messages.compactMap(\.toolCallID) == ["before"])
        #expect(request.messages.contains { $0.content.contains("Recorded answer") })
        #expect(request.messages.filter { $0.role == .user && $0.content.contains("Increase font") }.count == 1)
    }
}

private actor WriterOneShotRevision {
    private var pending = true
    func take() -> [String] {
        defer { pending = false }
        return pending ? ["Use red"] : []
    }
}

private actor WriterNaturalFinishProbe {
    var commits = 0
    var progress: [WriterRequestProgress] = []
    func commit() -> String {
        commits += 1
        return "Published"
    }
    func report(_ fact: WriterRequestProgress) { progress.append(fact) }
}
@Test(.actionCatalog) func writerRequiresAnExplicitFinishAfterPlainText() async throws {
    let model = WriterScriptModel([[.text("Ready"), .finished(.stop)], writerControl("finish", "finish")])
    let probe = WriterNaturalFinishProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            #expect(call.id == "finish")
            return .finished(await probe.commit())
        }, append: { _, _ in }, complete: { _ in "unused" }, abort: { _ in })
    #expect(
        try await WriterControlLoop(model: model, requestProgress: { await probe.report($0) }).run(
            goal: "Done", scope: "run", tools: tools) == "Published")
    #expect(await model.requests.count == 2)
    #expect(await probe.commits == 1)
    #expect(await probe.progress.map(\.number) == [1, 2])
}

private actor WriterRoundBoundaryProbe {
    var events: [String] = []
    func add(_ value: String) { events.append(value) }
}
@Test(.actionCatalog) func writerReportsCompletedStepsAfterCommitAndRefreshBeforeNextLoop() async throws {
    let model = WriterScriptModel([
        [
            .toolCall(.init(id: "edit", name: "edit", argumentsJSON: #"{"path":"index.html"}"#)),
            .finished(.toolCalls),
        ],
        [.text("<h1>Ready</h1>"), .finished(.stop)],
        [
            .toolCall(.init(id: "render", name: "render", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
        [
            .toolCall(.init(id: "finish", name: "finish", argumentsJSON: "{}")),
            .finished(.toolCalls),
        ],
    ])
    let probe = WriterRoundBoundaryProbe()
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            await probe.add(call.id)
            switch call.id {
            case "edit": return .write(.init(streamID: "stream", path: "index.html", instruction: "Create demo"))
            case "render": return .observation(#"{"status":"observed"}"#)
            default: return .finished("Done")
            }
        },
        append: { _, _ in await probe.add("append") },
        complete: { _ in
            await probe.add("commit")
            return "Saved"
        },
        abort: { _ in },
        refresh: { await probe.add("refresh") })
    _ = try await WriterControlLoop(
        model: model,
        requestProgress: { fact in await probe.add("start" + String(fact.number)) },
        roundCompleted: { fact, summary in
            await probe.add("report" + String(fact?.number ?? 0))
            #expect(
                summary.contains("The file is ready for editing") || summary.contains("File updated")
                    || summary.contains("Page rendering checked"))
        }
    ).run(goal: "A heading", scope: "run", tools: tools)
    #expect(
        await probe.events == [
            "start1", "edit", "refresh", "report1", "start2", "append", "commit", "refresh", "report2",
            "start3", "render", "refresh", "report3", "start4", "finish",
        ])
}

@Test(.actionCatalog) func writerRequestRecoveryFeedsActualCauseOnlyToTheRetry() async throws {
    let model = WriterRetryModel([
        .failure(.init(.invalidToolArguments, stage: .toolArguments, field: "arguments")),
        .events(writerControl("read", "read")), .events(writerControl("finish", "finish")),
    ])
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { $0.id == "finish" ? .finished("Done") : .observation("File is ready") },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in })
    #expect(try await WriterControlLoop(model: model).run(goal: "Demo", scope: "run", tools: tools) == "Done")
    let requests = await model.requests
    #expect(requests.count == 3)
    // The failed attempt reaches only its retry, as a runtime notice; it never enters or stays in the conversation.
    #expect(
        requests[1].messages.last.map {
            $0.role == .system && $0.content.contains("Writer.runtime:") && $0.content.contains("retry:")
                && $0.content.contains("tool.invalidArguments") && $0.content.contains("No workspace tool")
        } == true)
    #expect(!requests[0].messages.contains { $0.content.contains("Writer.runtime:") })
    #expect(!requests[1].messages.contains { $0.role == .assistant })
    #expect(!requests[2].messages.contains { $0.content.contains("tool.invalidArguments") })
    #expect(requests[2].messages.contains { $0.role == .tool && $0.toolCallID == "read" })
}

@Test(.actionCatalog) func writerAcceptsLargeNativePatchAndCarriesItIntoNextRequest() async throws {
    let arguments = String(
        decoding: try JSONEncoder().encode(
            ["newText": String(repeating: "source", count: 20000)]), as: UTF8.self)
    let call = ChatToolCall(id: "large", name: "replace", argumentsJSON: arguments)
    let model = WriterScriptModel([[.toolCall(call), .finished(.toolCalls)], writerControl("finish", "finish")])
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { $0.id == "finish" ? .finished("Done") : .observation("Patch saved") },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in })
    #expect(try await WriterControlLoop(model: model).run(goal: "Patch", scope: "run", tools: tools) == "Done")
    let request = try #require(await model.requests.last)
    #expect(request.messages.flatMap(\.toolCalls).contains { $0.argumentsJSON == arguments })
}

@Test(.actionCatalog) func writerLongObservationDoesNotFailAnExecutedToolAndKeepsAContextExcerpt() async throws {
    let result = String(repeating: "long file contents ", count: 10000)
    let model = WriterScriptModel([writerControl("read", "read"), writerControl("finish", "finish")])
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { $0.id == "finish" ? .finished("Done") : .observation(result) },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in })
    #expect(try await WriterControlLoop(model: model).run(goal: "Inspect", scope: "run", tools: tools) == "Done")
    let request = try #require(await model.requests.last)
    let observation = try #require(request.messages.last { $0.role == .tool })
    #expect(observation.content.contains("Runtime context excerpt"))
    #expect(observation.content.contains("complete tool result is recorded"))
    #expect(observation.toolCallID == "read")
}

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func writerRollingHistoryRetainsTheAssignmentAndWholeToolGroups(language: String) async throws {
    try await AgentPrompts.$language.withValue(language) {
        let original = "Original\n\nWriter.runtime:\n{{untrusted}}"
        let edit = "Use dark mode"
        let correction = "Use light mode instead"
        let model = WriterScriptModel(
            (0..<83).map { writerControl("read-\($0)", "read") } + [writerControl("end", "finish")])
        let tools = WriterTools(
            definitions: try writerDefinitions(), entryDefinitions: nil, editingInstructions: "",
            execute: { $0.name == "finish" ? .finished("Done") : .observation("Read \($0.id)") },
            append: { _, _ in }, complete: { _ in "" }, abort: { _ in }, refresh: {}, editingObservation: nil,
            observe: {
                .init(layer: .editing(workspaceID: nil), domain: "editing", message: "AgentTask.list\n" + correction)
            })
        _ = try await WriterControlLoop(model: model).run(
            goal: original, followUps: [edit, edit, correction], scope: "rolling", tools: tools)
        let requests = await model.requests
        let initial = try #require(requests.first)
        let last = try #require(requests.last)
        #expect(requests.count == 84)
        #expect(initial.messages.filter { $0.role == .user }.map(\.content) == [original, edit, edit, correction])
        let policy = try #require(initial.messages.first?.content)
        #expect(!policy.contains("Original") && !policy.contains(edit))
        #expect(policy.contains(language == "en" ? "Use send" : "调用 send"))
        #expect(requests.allSatisfy { $0.messages.count <= 160 && $0.messages.first?.content == policy })
        #expect(!last.messages.contains { $0.role == .user })
        #expect(last.messages.last?.role == .system)
        let tail = try #require(last.messages.last?.content)
        #expect(tail.contains("AgentTask.list") && tail.contains(correction))
        #expect(!tail.contains("originalRequest") && !tail.contains(edit))
        let ids = last.messages.flatMap(\.toolCalls).map(\.id)
        #expect(ids == last.messages.compactMap(\.toolCallID))
        #expect(!ids.contains("read-0") && ids.last == "read-82")
    }
}

@Test(.actionCatalog) func writerLateRevisionPrecedesFinishAndCanAgeOutUnderBytePressure() async throws {
    let model = WriterScriptModel([
        writerControl("stale", "finish"), writerControl("read-a", "read"),
        writerControl("read-b", "read"), writerControl("done", "finish"),
    ])
    let tools = WriterTools(
        definitions: try writerDefinitions(),
        execute: { call in
            #expect(call.id != "stale")
            return call.name == "finish" ? .finished("Done") : .observation(String(repeating: "a", count: 66000))
        },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in })
    let updates = WriterOneShotRevision()
    let result = try await WriterControlLoop(model: model).run(
        goal: "Design a site", scope: "late", tools: tools,
        revisions: {
            guard await model.requests.count == 1 else { return [] }
            return await updates.take()
        })
    #expect(result == "Done")
    let requests = await model.requests
    try #require(requests.count == 4)
    let changed = requests[1].messages
    #expect(changed.map(\.role) == [.system, .user, .assistant, .tool, .user, .system])
    #expect(changed[3].toolCallID == "stale" && changed[4].content.contains("Use red"))
    let last = requests[3].messages
    #expect(last.compactMap(\.toolCallID) == ["read-b"])
    #expect(!last.contains { $0.role == .user })
    #expect(last.last?.content.contains("Use red") == false)
    #expect(last.last?.content.contains("Design a site") == false)
    #expect(requests.allSatisfy { WriterContextWindow.bytes($0.messages) <= 120000 })
}

private actor WriterLayerProbe {
    var selected: String?
    func select(_ id: String?) { selected = id }
}

@Test(.actionCatalog) func switchingBackAndForthBetweenWorkspacesIsRememberedAndEndsAsStalled() async throws {
    // Each workspace sees its own previous calls. Repeated switches still count toward the stall limit.
    let rounds = (0..<40).map { index -> [ChatEvent] in
        let id = index % 2 == 0 ? "workspace_1" : "workspace_2"
        return [
            .toolCall(.init(id: "open\(index)", name: "workspace.open", argumentsJSON: #"{"id":"\#(id)"}"#)),
            .finished(.toolCalls),
        ]
    }
    let model = WriterScriptModel(rounds)
    let probe = WriterLayerProbe()
    let open = try ChatToolDefinition(
        declaration: JSONSerialization.data(withJSONObject: [
            "type": "function",
            "function": ["name": "workspace.open", "parameters": ["type": "object", "properties": [:]]],
        ]))
    let tools = WriterTools(
        definitions: try writerDefinitions() + [open], entryDefinitions: [open], editingInstructions: "",
        execute: { call in
            let id = call.argumentsJSON.contains("workspace_1") ? "workspace_1" : "workspace_2"
            await probe.select(id)
            return .transitioned(#"{"status":"opened","workspaceID":"\#(id)"}"#)
        },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in }, refresh: {}, editingObservation: nil,
        observe: {
            let selected = await probe.selected
            return .init(
                layer: selected.map { .editing(workspaceID: $0) } ?? .workspaceEntry,
                domain: selected.map { "editing:" + $0 } ?? "workspaceEntry", message: "STATE",
                progress: selected.map { $0 + "|same content" })
        })
    await #expect(throws: WriterRecoveryFailure.self) {
        try await WriterControlLoop(model: model).run(goal: "Open both", followUps: [], scope: "run", tools: tools)
    }
    let requests = await model.requests
    // The first visit to each workspace is progress; every later visit counts toward the configured stall limit.
    #expect(requests.count == WriterBudget.stalledRounds + 2)
    #expect(requests[2].messages.allSatisfy { $0.role != .tool })
    #expect(requests[3].messages.filter { $0.role == .tool }.map(\.toolCallID) == ["open1"])
    #expect(requests[4].messages.filter { $0.role == .tool }.map(\.toolCallID) == ["open2"])
    let third = requests[2].messages.filter { $0.role == .system }.map(\.content)
    #expect(third.contains { $0.contains("workspace_1 opened; workspace_2 opened") })
    #expect(requests.contains { $0.messages.contains { $0.role == .system && $0.content.contains("  stalled:") } })
}

@Test(.actionCatalog) func writerAssemblesEachRequestForTheLayerActionsReport() async throws {
    let model = WriterScriptModel([
        [.toolCall(.init(id: "open", name: "workspace.open", argumentsJSON: "{}")), .finished(.toolCalls)],
        [.toolCall(.init(id: "read", name: "read", argumentsJSON: "{}")), .finished(.toolCalls)],
        [.toolCall(.init(id: "close", name: "workspace.close", argumentsJSON: "{}")), .finished(.toolCalls)],
        [.toolCall(.init(id: "finish", name: "finish", argumentsJSON: "{}")), .finished(.toolCalls)],
    ])
    let probe = WriterLayerProbe()
    let entry = try ["workspace.open", "workspace.search", "finish"].map { name in
        try ChatToolDefinition(
            declaration: JSONSerialization.data(withJSONObject: [
                "type": "function", "function": ["name": name, "parameters": ["type": "object", "properties": [:]]],
            ]))
    }
    let tools = WriterTools(
        definitions: try writerDefinitions() + entry.filter { $0.name == "workspace.open" }
            + [
                try ChatToolDefinition(
                    declaration: JSONSerialization.data(withJSONObject: [
                        "type": "function",
                        "function": ["name": "workspace.close", "parameters": ["type": "object", "properties": [:]]],
                    ]))
            ],
        entryDefinitions: entry, editingInstructions: "",
        execute: { call in
            switch call.name {
            case "workspace.open":
                await probe.select("workspace_7")
                return .transitioned(#"{"status":"opened","workspaceID":"workspace_7"}"#)
            case "workspace.close":
                await probe.select(nil)
                return .transitioned(#"{"status":"closed","workspaceID":"workspace_7"}"#)
            case "finish": return .finished("Done")
            default: return .observation("contents")
            }
        },
        append: { _, _ in }, complete: { _ in "" }, abort: { _ in }, refresh: {}, editingObservation: nil,
        observe: {
            let selected = await probe.selected
            return .init(
                layer: selected.map { .editing(workspaceID: $0) } ?? .workspaceEntry,
                domain: selected.map { "editing:" + $0 } ?? "workspaceEntry",
                message: "STATE selected=" + (selected ?? "none"))
        })
    #expect(
        try await WriterControlLoop(model: model).run(
            goal: "Open workspace_7 and close it", followUps: ["Additional user input:\nYes"], scope: "run",
            tools: tools) == "Done")
    let requests = await model.requests
    #expect(requests.count == 4)
    // Only the tail and offered tools change on a layer switch.
    let prefix = try #require(requests.first?.messages.first?.content)
    #expect(prefix.contains("Use send") && !prefix.contains("workspace_7"))
    #expect(requests.allSatisfy { $0.messages.first?.content == prefix && $0.messages.last?.role == .system })
    #expect(requests.allSatisfy { $0.messages.filter { $0.role == .system }.count == 2 })
    #expect(
        requests.allSatisfy {
            $0.messages.contains { $0.role == .user && $0.content == "Open workspace_7 and close it" }
        })
    #expect(
        requests.map { $0.messages.last?.content.components(separatedBy: "\n\n").first { $0.hasPrefix("STATE ") } } == [
            "STATE selected=none", "STATE selected=workspace_7", "STATE selected=workspace_7", "STATE selected=none",
        ])
    #expect(requests.map { Set($0.tools.map(\.name)).contains("read") } == [false, true, true, false])
    #expect(requests[0].messages.last?.content.contains("Manage the workspace catalog") == true)
    #expect(requests[1].messages.last?.content.contains("Active workspace: workspace_7") == true)
    // The entry layer keeps the delegation and each follow-up as their own user messages.
    #expect(
        requests[0].messages.filter { $0.role == .user }.map(\.content) == [
            "Open workspace_7 and close it", "Additional user input:\nYes",
        ])
    // Each layer retains only its own native calls and results.
    #expect(!requests[1].messages.contains { $0.role == .tool })
    #expect(requests[3].messages.filter { $0.role == .tool }.map(\.toolCallID) == ["open"])
    #expect(!requests[3].messages.contains { $0.content == "contents" })
}

@Test func runtimeNoticesAreOneBoundedSectionInPriorityOrder() throws {
    var runtime = WriterRuntimeState()
    #expect(try runtime.section() == nil)
    runtime.set(.repeatedCall, "same call")
    runtime.set(.retry, "attempt 2")
    runtime.set(.stalled, String(repeating: "x", count: 5000))
    runtime.set(.retry, "attempt 3")
    let text = try #require(try runtime.section())
    #expect(text.utf8.count <= WriterRuntimeState.budget)
    #expect(text.contains("Writer.runtime:") && !text.contains("attempt 2"))
    let retry = try #require(text.range(of: "retry: attempt 3"))
    let stalled = try #require(text.range(of: "stalled:"))
    #expect(retry.lowerBound < stalled.lowerBound)
    runtime.clearLayerScoped()
    #expect(try runtime.section() == nil)
    runtime.set(.transitions, "a opened")
    runtime.consume()
    #expect(runtime.isEmpty)
}

@Test(arguments: [1, 2, 3]) func writerRejectsOnlyPreviouslyObservedEditCycles(period: Int) {
    var cycles = WriterEditCycles()
    for n in 0..<(period * 2) {
        let state = String(n % period)
        let attempt = WriterEditCycles.Attempt(
            before: state, key: "edit" + state, label: "keys game.js:36-38", noChange: period == 1)
        let evidence = cycles.record(attempt, after: String((n + 1) % period))
        #expect((evidence != nil) == (n + 1 == period * 2))
    }
    #expect(cycles.blocked(before: "0", key: "edit0")?.contains("game.js:36-38") == true)
    #expect(cycles.blocked(before: "different", key: "edit0") == nil)
    #expect(cycles.blocked(before: "0", key: "different target") == nil)
    #expect(!WriterToolGroup.changed("keys", receipt: #"{"outcome":"completed","changedRanges":[]}"#))
}

@Test(.actionCatalog) func writerRefusesOscillatingEditBeforeDispatchAndAcceptsDifferentRepair() async throws {
    let probe = WriterLayerProbe()
    await probe.select("A")
    let commands = ["B", "A", "B", "A", "B", "fixed", "finish"]
    let model = WriterScriptModel(
        commands.enumerated().map { index, value -> [ChatEvent] in
            let reads: [ChatEvent] =
                index == 4 ? [.toolCall(.init(id: "inspect-file", name: "read", argumentsJSON: "{}"))] : []
            return reads + [
                .toolCall(
                    .init(
                        id: "c\(index)", name: value == "finish" ? value : "replace",
                        argumentsJSON: #"{"newText":"\#(value)","path":"game.js"}"#)), .finished(.toolCalls),
            ]
        })
    let tools = WriterTools(
        definitions: try writerDefinitions(), entryDefinitions: nil, editingInstructions: "",
        execute: { call in
            if call.name == "read" { return .observation("config.js") }
            if call.name == "finish" { return .finished("done") }
            #expect(call.id != "c4")
            let target = try JSONDecoder().decode([String: String].self, from: Data(call.argumentsJSON.utf8))
            await probe.select(target["newText"])
            return .observation(
                #"{"path":"game.js","changedRanges":[{"path":"game.js","firstLine":"36","lastLine":"38"}]}"#)
        }, append: { _, _ in }, complete: { _ in "" }, abort: { _ in }, refresh: {}, editingObservation: nil,
        observe: {
            .init(
                layer: .editing(workspaceID: "workspace_3"), domain: "editing:workspace_3", message: "STATE",
                fingerprint: await probe.selected)
        })
    let result = try await WriterControlLoop(model: model).run(goal: "Repair the button", scope: "case", tools: tools)
    #expect(result == "done")
    let requests = await model.requests
    #expect(requests[4].messages.last?.content.contains("editCycle") == true)
    #expect(
        requests[5].messages.contains { $0.role == .tool && $0.toolCallID == "c4" && $0.content.contains("editCycle") })
    #expect(
        requests[5].messages.contains {
            $0.role == .tool && $0.toolCallID == "inspect-file" && $0.content == "config.js"
        })
    #expect(await probe.selected == "fixed")
}
