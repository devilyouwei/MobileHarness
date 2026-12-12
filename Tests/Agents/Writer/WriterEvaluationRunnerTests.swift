import AgentCore
import CallRuntime
import Foundation
import FunctionContracts
import Gateway
@_spi(ModelManagement) import ModelKit
import ModelKitOpenAI
import StorageChat
import StorageCore
import StorageFiles
import StorageSQLite
import StorageTasks
import Testing
import UI
import WebKit

@testable import Actions
@testable import Agents

private actor WriterPromptHostSources {
    var files = ["index.html": "<!doctype html><meta charset=utf-8><h1>Production renderer</h1>"]
    func set(_ value: [String: String]) { files = value }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MH_WRITER_RENDER_EVAL"] == "1"))
func writerPromptHostUsesProductionWindowAndRenderingOwners() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sources = WriterPromptHostSources()
    let host = try await WriterPromptHost(
        root: root, event: nil,
        source: { _ in .init(title: "Synthetic preflight", entry: "index.html", files: await sources.files) })
    let id = try #require(WorkspaceID(rawValue: "workspace_1"))
    _ = try await host.render(id)
    #expect(await host.windows.windows.count == 1)
    let first = try await #require(host.windows.windows.first?.id)
    try await host.close(first)
    #expect(await host.windows.windows.isEmpty)
    await sources.set(["index.html": "<h1>Do not reopen</h1>"])
    let blocked = try await host.preview(id)
    #expect(blocked.contains("unavailable") && blocked.contains("closed"))
    await sources.set(["index.html": "<h1>Reopened</h1>"])
    _ = try await host.open(id)
    _ = try await host.render(id)
    #expect(await host.windows.windows.count == 1)
    await host.stop()
    try? FileManager.default.removeItem(at: root)
}

/// A single delegate verifies admission, real model communication, publication and completion.
@Test(.actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_WRITER_SMOKE"] == "1"))
func writerSingleDelegatePublishesAndCompletes() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var configuration = [
        "MH_WRITER_EVAL_API_URL": try #require(env["MH_SMOKE_API_URL"]),
        "MH_WRITER_EVAL_API_KEY": try #require(env["MH_SMOKE_API_KEY"]),
        "MH_WRITER_EVAL_MODEL": try #require(env["MH_SMOKE_MODEL"]),
        "MH_WRITER_EVAL_SECONDS": "90", "MH_WRITER_EVAL_THINKING": "minimum",
    ]
    configuration["MH_WRITER_EVAL_ROOT"] = root.path
    let scenario = WriterPromptCase(
        id: "writer-smoke", goal: "Create a short greeting in note.txt, render it and finish the assignment.",
        entry: "note.txt")
    let result = try await writerPromptCase(scenario, env: configuration, root: root, requestLimit: 8)
    #expect(result["status"] as? String == "completed")
    #expect(result["passed"] as? Bool == true)
}

/// A seeded two-file comparison through the real provider and Vim. Capture the request following the split.
@Test(.actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_WRITER_SPLIT_SMOKE"] == "1"))
func writerLiveCSSAndJSSplitComparison() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("writer-split-" + UUID().uuidString)
    let config = [
        "MH_WRITER_EVAL_API_URL": try #require(env["MH_SMOKE_API_URL"]),
        "MH_WRITER_EVAL_API_KEY": try #require(env["MH_SMOKE_API_KEY"]),
        "MH_WRITER_EVAL_MODEL": try #require(env["MH_SMOKE_MODEL"]),
        "MH_WRITER_EVAL_SECONDS": "120",
    ]
    let seed = WriterPromptSeed(
        name: "board", title: "Board", entry: "index.html",
        files: [
            "index.html": "<link rel=stylesheet href=style.css><div class=board></div><script src=game.js></script>",
            "style.css": ".board { width: 320px; }", "game.js": "const boardWidth = 320;",
        ])
    var scenario = WriterPromptCase(
        id: "split-comparison",
        goal:
            "Open the referenced workspace. Open style.css in the current window. Use splitWindow to show game.js at line 1 in a vertical split. Compare the two widths from both visible panes, then finish with an explanation.",
        entry: seed.entry)
    scenario.seeds = [seed]
    scenario.resumeSeed = seed.name
    scenario.requiredCommands = ["splitWindow"]
    let result = try await writerPromptCase(scenario, env: config, root: root, requestLimit: 9, editingBackend: .vim)
    print("Split comparison evidence: " + root.appendingPathComponent("requests.json").path)
    #expect(result["status"] as? String == "completed")
    #expect(result["passed"] as? Bool == true)
    let trace = try #require(result["requestTrace"] as? [[String: String]])
    let index = try #require(trace.firstIndex { $0["firstTool"] == "splitWindow" })
    let json = try #require(trace.dropFirst(index + 1).first?["messagesJSON"])
    let messages = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: String]])
    let state = try #require(messages.last?["content"])
    #expect(messages.last?["role"] == "system")
    #expect(
        state.contains("otherViewports") && state.contains(".board { width: 320px; }")
            && state.contains("const boardWidth = 320;"))
}

@Test(.actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_WORKFLOW_GUIDE_SMOKE"] == "1"))
func writerLiveRepairsLiteralUsingProjectedGuide() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("writer-guide-" + UUID().uuidString)
    let original = #"element.textContent = "A & B";"#
    let expected = #"element.textContent = "A < B & C";"#
    let seed = WriterPromptSeed(
        name: "demo", title: "Comparison label", entry: "index.html",
        files: [
            "index.html": "<p id='label'></p><script src='app.js'></script>",
            "app.js": "const element = document.querySelector('#label');\n" + original + "\n",
        ])
    var scenario = WriterPromptCase(
        id: "literal-label",
        goal:
            "In the referenced workspace fix the displayed label in app.js. It currently says A & B and should say exactly A < B & C. Preserve the other code and verify the result.",
        entry: seed.entry)
    scenario.seeds = [seed]
    scenario.resumeSeed = seed.name
    scenario.requiredCommands = ["read", "replace", "render", "finish"]
    scenario.exactReplacement = ["path": "app.js", "old": original, "new": expected]
    let config = [
        "MH_WRITER_EVAL_API_URL": try #require(env["MH_SMOKE_API_URL"]),
        "MH_WRITER_EVAL_API_KEY": try #require(env["MH_SMOKE_API_KEY"]),
        "MH_WRITER_EVAL_MODEL": try #require(env["MH_SMOKE_MODEL"]), "MH_WRITER_EVAL_SECONDS": "120",
    ]
    let result = try await writerPromptCase(scenario, env: config, root: root, requestLimit: 9, editingBackend: .vim)
    print("Literal repair evidence: " + root.appendingPathComponent("requests.json").path)
    #expect(
        result["status"] as? String == "completed" && result["passed"] as? Bool == true, "\(result["issues"] ?? "")")
}
