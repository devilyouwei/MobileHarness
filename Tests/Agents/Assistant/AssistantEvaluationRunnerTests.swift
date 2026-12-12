import Actions
import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
@_spi(ModelManagement) import ModelKit
import ModelKitOpenAI
import StorageChat
import Testing

@testable import Agents

@Test(.actionCatalog, arguments: ["valid", "nested", "shared", "label", "missing", "root", "order", "silent"])
func qwenExpressionSequenceScoringRejectsBrokenGroups(variant: String) async throws {
    let first = "<Expression.express emotion=\"happy\"/>这是开心。"
    let second = "<Expression.express emotion=\"thinking\"/>这是思考。"
    let valid = "<wait>\(first)</wait><wait>\(second)</wait>"
    let samples: [String: (String, String?)] = [
        "valid": (valid, nil), "nested": ("<wait>\(valid)</wait>", nil),
        "shared": ("<wait>\(first)\(second)</wait>", "expressionNeedsSeparateWaitGroups"),
        "label": (valid.replacingOccurrences(of: "这是思考", with: "这是开心"), "expressionSpeechLabel:thinking"),
        "missing": ("<wait>\(first)</wait>", "expressionSequence:"),
        "root": ("\(first)\(second)", "expressionNeedsSeparateWaitGroups"),
        "order": ("<wait>\(second)</wait><wait>\(first)</wait>", "expressionSequence:"),
        "silent": ("<Expression.express emotion=\"happy\"/><Expression.express emotion=\"thinking\"/>", nil),
    ]
    let sample = try #require(samples[variant])
    let expected = QwenTurn(
        user: "Synthetic offline fixture", expressionSequence: ["happy", "thinking"],
        expressionSpeech: variant != "silent")
    let scenario = QwenCase(id: "offline", category: "expression-sequence", turns: [expected])
    let effects = QwenEffects(scenario: scenario, facts: try QwenFacts(scenario: scenario))
    let catalog = try fixtureAssistantRegistry()
    var trace = GenerationTrace(capabilities: catalog, textMapping: AssistantAgent.mapText)
    try trace.append(sample.0)
    trace.finish()
    try #require(trace.parserError == nil)
    let input = AgentInput(id: "offline", sessionID: "offline", payload: .text(expected.user))
    for event in trace.events {
        let output: AgentOutput
        switch event {
        case .action(let call), .runtimeAction(let call): output = .actionCall(call)
        default:
            Issue.record("Unexpected fixture event")
            continue
        }
        await effects.record(
            OutputEnvelope(
                source: .assistant, context: input.context, output: output, roundID: "offline",
                taskScope: input.taskScope), aliases: [:])
    }
    let issues = qwenExpressionIssues(expected, calls: await effects.calls)
    if let issue = sample.1 {
        #expect(issues.contains { $0.hasPrefix(issue) })
    } else {
        #expect(issues.isEmpty)
    }
}

@Test(.actionCatalog) func qwenRobotSequenceScoringRejectsWrongAxisOrderAndExtraMoves() {
    let expected = QwenTurn(
        user: "synthetic",
        robotSequence: [
            .init(alias: "moveMotor", parameters: ["motor": "1", "deltaDegrees": "90"]),
            .init(alias: "moveMotor", parameters: ["motor": "1", "deltaDegrees": "-45"]),
        ])
    func call(_ motor: String, _ degrees: String) -> QwenCall {
        QwenCall(
            alias: "moveMotor", path: "NexArm.moveMotor", kind: "action",
            parameters: ["motor": motor, "deltaDegrees": degrees], channel: "Robot",
            round: "fixture", input: "fixture", waitPath: [])
    }
    let valid = [call("1", "90"), call("1", "-45")]
    #expect(qwenIssues(expected, calls: valid).isEmpty)
    for invalid in [Array(valid.reversed()), [call("5", "90"), valid[1]], valid + [valid[0]], [valid[0]]] {
        #expect(!qwenIssues(expected, calls: invalid).isEmpty)
    }
}

/// One model and one input; verifies the real Assistant and its in-process Actions round trip, not answer quality.
@Test(.actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_ASSISTANT_SMOKE"] == "1"))
func assistantSingleModelRequestCompletesWithActions() async throws {
    let env = ProcessInfo.processInfo.environment
    let context = try ModelContext(loadGate: ModelLoadGate(maximumConcurrentLoads: 1), maximumLoadWaiters: 4)
    do {
        let provider = try OpenAIChat(
            context: context,
            configuration: OpenAIChatConfiguration(
                baseURL: OpenAIChatConfiguration.endpoint(try #require(env["MH_SMOKE_API_URL"])),
                apiKey: try #require(env["MH_SMOKE_API_KEY"]), model: try #require(env["MH_SMOKE_MODEL"]), timeout: 90))
        let scenario = QwenCase(
            id: "assistant-smoke", category: "communication", turns: [.init(user: "Say hello briefly.")])
        let result = try await qwenRun(scenario, provider: provider, requestLimit: 8)
        #expect(result.runtimeIssues.isEmpty)
        #expect(result.turns.count == 1)
        #expect(result.passed)
        try await context.unload()
    } catch {
        try await context.unload()
        throw error
    }
}

/// Observe the first model decision for each independent creation request before any delegate runs.
@Test(.actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_ASSISTANT_WRITER_ROUTING"] == "1"))
func assistantRoutesWorkspaceCreationRequestsToWriter() async throws {
    let env = ProcessInfo.processInfo.environment
    let context = try ModelContext(loadGate: ModelLoadGate(maximumConcurrentLoads: 1), maximumLoadWaiters: 4)
    do {
        let provider = try OpenAIChat(
            context: context,
            configuration: OpenAIChatConfiguration(
                baseURL: OpenAIChatConfiguration.endpoint(try #require(env["MH_SMOKE_API_URL"])),
                apiKey: try #require(env["MH_SMOKE_API_KEY"]), model: try #require(env["MH_SMOKE_MODEL"]), timeout: 90))
        try await AgentPrompts.$language.withValue("zh-Hans") {
            let configuration = try AgentConfigurations.load(named: "Assistant")
            let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
            let selection = try ActionCapabilitySelection(AgentConfigurations.actionContext(named: "Assistant").startup)
            let registry = try fixtureAssistantRegistry()
            let system = try AssistantContextState.systemPrompt(
                registry, tasks: nil, communication: configuration.communication,
                displayName: nil, tree: directory.markdown(selection, language: "zh-Hans"))
            for goal in ["帮我开发一个个人作品集网站", "给我做一个能玩的贪吃蛇游戏", "帮我画一张从下单到收货的流程图", "给我开发一个可以记账的小软件"] {
                let request = try ChatRequest(messages: [
                    .init(role: .system, content: system), .init(role: .user, content: goal),
                ])
                let session = try await provider.chat(request)
                var trace = GenerationTrace(capabilities: registry, textMapping: AssistantAgent.mapText)
                for try await event in session.events {
                    if case .text(let text) = event { try trace.append(text) }
                }
                trace.finish()
                #expect(trace.parserError == nil)
                let sends = trace.calls.filter { $0.actionPath.description == "send" }
                #expect(
                    sends.count == 1 && sends.first?.parameters["agent_id"] == "writer",
                    "Goal: \(goal), output: \(trace.raw)")
                #expect(sends.first?.parameters["text"]?.isEmpty == false)
            }
        }
        try await context.unload()
    } catch {
        try await context.unload()
        throw error
    }
}

/// Validates the generated schedule without activating a physical camera.
@Test(
    .actionCatalog, .enabled(if: ProcessInfo.processInfo.environment["MH_WORKFLOW_GUIDE_SMOKE"] == "1"),
    arguments: ["相机已经打开。先说“请看镜头”，等你说完就拍一张照片。", "帮我拍张照", "打开摄像头拍一张照", "打开摄像头"])
func assistantLiveCameraSchedule(requestText: String) async throws {
    let env = ProcessInfo.processInfo.environment
    let context = try ModelContext(loadGate: ModelLoadGate(maximumConcurrentLoads: 1), maximumLoadWaiters: 4)
    do {
        let provider = try OpenAIChat(
            context: context,
            configuration: OpenAIChatConfiguration(
                baseURL: OpenAIChatConfiguration.endpoint(try #require(env["MH_SMOKE_API_URL"])),
                apiKey: try #require(env["MH_SMOKE_API_KEY"]), model: try #require(env["MH_SMOKE_MODEL"]), timeout: 90))
        try await AgentPrompts.$language.withValue("zh-Hans") {
            let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
            let config = try AgentConfigurations.load(named: "Assistant")
            let selection = try ActionCapabilitySelection(
                AgentConfigurations.actionContext(named: "Assistant").startup + ["Camera"])
            let registry = try fixtureAssistantRegistry(loading: ["Camera"])
            let system = try AssistantContextState.systemPrompt(
                registry, tasks: nil, communication: config.communication,
                displayName: nil, tree: directory.markdown(selection, language: "zh-Hans"))
            let request = try ChatRequest(messages: [
                .init(role: .system, content: system),
                .init(role: .user, content: requestText),
            ])
            var trace = GenerationTrace(capabilities: registry, textMapping: AssistantAgent.mapText)
            let session = try await provider.chat(request)
            for try await event in session.events {
                if case .text(let delta) = event { try trace.append(delta) }
            }
            trace.finish()
            print(requestText + " → " + trace.raw)
            #expect(trace.parserError == nil)
            let calls = trace.calls
            let camera = calls.filter { $0.actionPath.description.hasPrefix("Camera.") }
            if requestText == "打开摄像头" {
                #expect(camera.map { $0.actionPath.description } == ["Camera.open"])
                return
            }
            if !requestText.contains("请看镜头") {
                #expect(camera.map { $0.actionPath.description } == ["Camera.open", "Camera.takePhoto"])
                #expect(camera.last?.parameters["delaySeconds"] == "3")
                return
            }
            let start = try #require(calls.firstIndex { $0.actionPath.description == "wait" && $0.scope == .start })
            let end = try #require(calls.firstIndex { $0.actionPath.description == "wait" && $0.scope == .end })
            let photo = try #require(calls.firstIndex { $0.actionPath.description == "Camera.takePhoto" })
            #expect(start < end && end < photo)
            #expect(calls[(start + 1)..<end].contains { $0.parameters["text"]?.contains("请看镜头") == true })
        }
        try await context.unload()
    } catch {
        try await context.unload()
        throw error
    }
}
