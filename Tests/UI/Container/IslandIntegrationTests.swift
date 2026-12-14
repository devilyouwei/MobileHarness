import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import Testing

@testable import Actions
@testable import Agents
@testable import UI

private func islandInput(_ function: String, parameters: [String: String], source: String = "fixture")
    -> FunctionInvocation
{
    .init(
        call: .init(actionPath: .init(domain: "UI", module: "Island", function: function), parameters: parameters),
        context: .init(source: source, sessionID: "island-test", inputID: "input"), executionID: UUID().uuidString,
        results: ActionReportStore())
}
@Test @MainActor func islandActionsRejectCustomGeometryAndNeverReportRenderedPixels() async throws {
    let state = IslandState()
    state.setAvailable(true)
    let service = IslandPresentationService(state: state)
    let id = UUID()
    try state.publish(
        id: id, owner: "fixture:island-test", revision: 1,
        content: .init(title: "测试", primary: .symbol(name: "circle")), generation: state.generation, creating: true)
    for params in [
        ["activityID": id.uuidString, "size": "custom", "width": "900", "height": "300"],
        ["activityID": id.uuidString, "size": "large"],
        ["activityID": id.uuidString, "size": "expanded", "animation": "spring"],
    ] {
        await #expect(throws: IslandError.systemControlled) {
            _ = try await IslandActivities(island: service).setPresentation(
                invocation: islandInput("setPresentation", parameters: params))
        }
    }
    await #expect(throws: IslandError.owner) {
        _ = try await IslandActivities(island: service).end(
            invocation: islandInput(
                "end", parameters: ["activityID": id.uuidString, "revision": "2"], source: "other"))
    }
    // Ordinary status has no details: no generic tap or Action may invent an expanded panel.
    await #expect(throws: IslandError.invalid) {
        _ = try await IslandActivities(island: service).setPresentation(
            invocation: islandInput("setPresentation", parameters: ["activityID": id.uuidString, "size": "expanded"]))
    }
    #expect(state.activities.count == 1)
}
@Test(.actionCatalog) func islandControlsArePublishedByUIApp() throws {
    let declarations = CapabilityModules.declarations
    for name in ["present", "end", "setPresentation"] {
        #expect(declarations.contains { $0.path.description == "UI.Island." + name })
    }
}

@Test @MainActor func islandModuleSupportsBothCallRoutesAndReturnsToolReceipts() throws {
    let module = UIIsland(activities: IslandActivities(island: IslandPresentationService(state: IslandState())))
    for definition in module.definitions {
        let binding = try BehaviorProtocolBindings.bind(definition)
        #expect(binding.protocols == [.action, .tool])
        #expect(binding.directResultPolicy == .returning)
    }
}
@MainActor private final class IslandNativeIntegrationProbe: IslandSystemDriving {
    var onStatus: (@MainActor (UUID, IslandSystemStatus) -> Void)?
    var snapshots: [IslandSystemSnapshot?] = []
    var enabled = true
    func apply(_ value: IslandSystemSnapshot?) async throws -> IslandSystemStatus {
        snapshots.append(value)
        return value == nil ? .ended : enabled ? .active : .disabled
    }
}
@Test @MainActor func islandActionReceiptsDescribeNativeRequestsAndPermissionFailures() async throws {
    let state = IslandState()
    let driver = IslandNativeIntegrationProbe()
    state.installSystemDriver(driver)
    state.setAvailable(true)
    let service = IslandPresentationService(state: state)
    let content = String(
        decoding: try JSONEncoder().encode(
            IslandContent(title: "任务", primary: .symbol(name: "scope"), detail: .init(text: "任务目标"))), as: UTF8.self)
    let result = try await IslandActivities(island: service).present(
        invocation: islandInput(
            "present",
            parameters: [
                "revision": "1", "content": content,
            ]))
    let receipt = try #require(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
    let id = try #require(state.activities.first?.id)
    let reference = try #require(receipt["activityID"] as? String)
    #expect(reference == "activity_1" && state.activities.first?.reference == reference)
    #expect(receipt["state"] as? String == "submitted")
    #expect(receipt["presentation"] as? String == "localAndSystem" && receipt["systemStatus"] as? String == "active")
    #expect(receipt["width"] == nil && receipt["height"] == nil)
    _ = try await IslandActivities(island: service).setPresentation(
        invocation: islandInput(
            "setPresentation",
            parameters: [
                "activityID": reference, "size": "expanded",
            ]))
    #expect(driver.snapshots.last.flatMap { $0 }?.attentionID != nil)
    try state.publish(
        id: id, owner: "fixture:island-test", revision: 2,
        content: .init(title: "下一个阶段", primary: .symbol(name: "scope"), expansionID: "next-stage"),
        generation: state.generation, creating: false)
    try await state.flushSystem(expectedGeneration: state.generation)
    #expect(driver.snapshots.last.flatMap { $0 }?.attentionID?.hasSuffix(":next-stage") == true)
    _ = try await IslandActivities(island: service).end(
        invocation: islandInput(
            "end",
            parameters: [
                "activityID": reference, "revision": "3",
            ]))
    #expect(driver.snapshots.last.flatMap { $0 } == nil && state.activities.isEmpty)
    driver.enabled = false
    _ = try await IslandActivities(island: service).present(
        invocation: islandInput(
            "present",
            parameters: [
                "activityID": UUID().uuidString, "revision": "1", "content": content,
            ]))
    #expect(state.compact != nil && state.localStatus == "pending")
    #expect(state.systemStatus == .disabled)
    await state.stop()
}

@Test @MainActor func islandPresentationActionTargetsOnlyItsActivity() async throws {
    let state = IslandState()
    state.setAvailable(true)
    let service = IslandPresentationService(state: state)
    let low = UUID()
    let high = UUID()
    for (id, priority) in [(low, IslandPriority.low), (high, IslandPriority.attention)] {
        try state.publish(
            id: id, owner: "fixture:island-test", revision: 1,
            content: .init(title: "详情", primary: .symbol(name: "scope"), priority: priority, detail: .init(text: "目标")),
            generation: state.generation, creating: true)
    }
    _ = try await IslandActivities(island: service).setPresentation(
        invocation: islandInput(
            "setPresentation",
            parameters: ["activityID": low.uuidString, "size": "compact"]))
    #expect(state.compact?.id == high && state.expanded)
    try state.remove(id: high, owner: "fixture:island-test", revision: 2, generation: state.generation)
    #expect(state.compact?.id == low && !state.expanded && state.detailActivity?.content.detail?.text == "目标")
    await state.stop()
}

@Test func islandActionCatalogOmitsRetiredGeometryAndAnimationParameters() throws {
    let declaration = UIIsland.setPresentationDeclaration
    #expect(declaration.parameters.map(\.name) == ["activityID", "size"])
    for value in ["large", "custom"] {
        #expect(throws: IslandError.systemControlled) {
            try IslandCommand(
                operation: .setPresentation, parameters: ["activityID": UUID().uuidString, "size": value])
        }
    }
}

@Test @MainActor func writerIslandDisplaysTerminalThenEndsWithoutRemovingVoice() async throws {
    let ui = UIContainer()
    try ui.start()
    let service = IslandPresentationService(state: ui.island)
    func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        try #require(condition())
    }
    let writer = WriterIslandPresentation(terminalDuration: .seconds(1))
    await writer.bind { call, session in
        let operation = call.path
        let parameters = call.arguments
        let input = FunctionInvocation(
            call: .init(actionPath: try #require(ActionIdentifier(path: operation)), parameters: parameters),
            context: .init(source: "writer", sessionID: session, inputID: "display"),
            executionID: UUID().uuidString, results: ActionReportStore())
        if operation == "UI.Island.end" {
            _ = try await IslandActivities(island: service).end(invocation: input)
        } else {
            _ = try await IslandActivities(island: service).present(invocation: input)
        }
    }
    await writer.start()
    await writer.begin(delegateID: "writer-run", goal: "画流程图")
    try await wait { ui.island.detailActivity?.owner.hasPrefix("writer:") == true }
    #expect(ui.island.detailActivity?.content.tone == .purple)
    #expect(ui.island.expanded)
    let id = try #require(ui.island.detailActivity?.id)
    try ui.island.publishSlot(
        owner: "test.voice",
        content: .init(
            title: "正在说话", primary: .symbol(name: "speaker.wave.2.fill"), priority: .high, secondary: .spectrum))
    #expect(ui.island.headerActivity?.content.primary == .symbol(name: "speaker.wave.2.fill"))
    try ui.island.setExpanded(false, id: id)
    await writer.update(delegateID: "writer-run", phase: .running, step: "正在绘制节点")
    try await wait { ui.island.detailActivity?.content.detail?.text?.contains("正在绘制节点") == true }
    #expect(ui.island.detailActivity?.id == id)
    #expect(!ui.island.expanded)
    await writer.update(delegateID: "writer-run", phase: .completed, step: "作品已保存")
    try await wait { ui.island.detailActivity?.content.subtitle == "作品已保存" }
    #expect(ui.island.expanded)
    #expect(ui.island.headerActivity?.owner == "test.voice")
    await writer.update(delegateID: "writer-run", phase: .running, step: "迟到进度")
    try await wait { ui.island.detailActivity == nil }
    // Runtime logs are not a producer of Writer Island content.
    ui.runtimeLog.record(.agent(.init(source: "writer", status: "running", isFailure: false)))
    try await Task.sleep(for: .milliseconds(30))
    #expect(ui.island.detailActivity == nil)
    #expect(!ui.island.activities.contains { $0.owner == "domain.writer" })
    await writer.stop()
    service.stop()
    await ui.stop()
}

private actor WriterIslandPublicationProbe {
    var calls = 0
    var blocked = true
    var first: CheckedContinuation<Void, Never>?
    var failures = 0
    func accept() async throws {
        calls += 1
        if blocked {
            await withCheckedContinuation { first = $0 }
            failures += 1
            throw IslandError.unavailable
        }
    }
    func allow() {
        blocked = false
        first?.resume()
        first = nil
    }
}

@Test @MainActor func writerIslandRetriesOnlyLatestRunAndStopsItsOwnedWorker() async throws {
    let state = IslandState()
    state.setAvailable(true)
    let service = IslandPresentationService(state: state)
    let probe = WriterIslandPublicationProbe()
    let writer = WriterIslandPresentation()
    await writer.bind { call, session in
        let operation = call.path
        let parameters = call.arguments
        try await probe.accept()
        let input = FunctionInvocation(
            call: .init(actionPath: try #require(ActionIdentifier(path: operation)), parameters: parameters),
            context: .init(source: "writer", sessionID: session, inputID: "display"),
            executionID: UUID().uuidString, results: ActionReportStore())
        if operation == "UI.Island.end" {
            _ = try await IslandActivities(island: service).end(invocation: input)
        } else {
            _ = try await IslandActivities(island: service).present(invocation: input)
        }
    }
    await writer.start()
    await writer.begin(delegateID: "old", goal: "旧任务")
    let deadline = ContinuousClock.now + .seconds(3)
    while await probe.calls == 0, ContinuousClock.now < deadline { await Task.yield() }
    #expect(await probe.calls == 1)
    for i in 0..<100 { await writer.update(delegateID: "old", phase: .running, step: "旧步骤 \(i)") }
    await writer.begin(delegateID: "new", goal: String(repeating: "长目标", count: 400))
    await writer.update(delegateID: "new", phase: .running, step: "新任务步骤")
    await writer.update(delegateID: "old", phase: .completed, step: "迟到旧终态")
    await probe.allow()
    let publicationDeadline = ContinuousClock.now + .seconds(3)
    while state.detailActivity == nil, ContinuousClock.now < publicationDeadline { await Task.yield() }
    let item = try #require(state.detailActivity)
    #expect(item.revision <= 103)
    #expect(item.content.expansionID == "new:active")
    #expect(item.content.priority == .high)
    #expect(item.content.title.count <= 80 && (item.content.detail?.text?.count ?? 0) <= 320)
    #expect(item.content.detail?.text?.contains("新任务步骤") == true)
    #expect(item.content.detail?.text?.contains("迟到") == false)
    #expect(await probe.calls == 2)
    #expect(await probe.failures == 1)
    await writer.stop()
    #expect(state.activities.isEmpty)
    let stopped = await probe.calls
    await writer.update(delegateID: "new", phase: .running, step: "迟到回调")
    try await Task.sleep(for: .milliseconds(550))
    #expect(await probe.calls == stopped)
    await state.stop()
}

@Test @MainActor func islandSemanticPriorityArbitratesIndependentlyOfProducerNames() async throws {
    let state = IslandState()
    state.setAvailable(true)
    let lower = try #require(
        try state.publishSlot(
            owner: "arbitrary-critical-sounding-name",
            content: .init(
                title: "低优先级", primary: .symbol(name: "circle"), priority: .low)))
    let higher = try #require(
        try state.publishSlot(
            owner: "ordinary", content: .init(title: "高优先级", primary: .symbol(name: "circle"), priority: .critical)))
    #expect(state.statusActivity?.id == higher)
    _ = try state.publishSlot(
        owner: "arbitrary-critical-sounding-name",
        content: .init(
            title: "同等级新状态", primary: .symbol(name: "circle"), priority: .critical))
    #expect(state.statusActivity?.id == lower)
    // Current content uses semantic priority; numeric-rank payloads are not imported.
    let encoded = try JSONEncoder().encode(try #require(state.statusActivity).content)
    #expect(try JSONDecoder().decode(IslandContent.self, from: encoded).priority == .critical)
    let old = String(decoding: encoded, as: UTF8.self).replacingOccurrences(
        of: "\"priority\":\"critical\"", with: "\"rank\":100")
    #expect(throws: (any Error).self) { try JSONDecoder().decode(IslandContent.self, from: Data(old.utf8)) }
    await state.stop()
}

@Test @MainActor func writerAllTerminalStatesEndAndCannotResurrect() async throws {
    let state = IslandState()
    state.setAvailable(true)
    let service = IslandPresentationService(state: state)
    let writer = WriterIslandPresentation(terminalDuration: .milliseconds(250))
    await writer.bind { call, session in
        let operation = call.path
        let parameters = call.arguments
        let input = FunctionInvocation(
            call: .init(actionPath: try #require(ActionIdentifier(path: operation)), parameters: parameters),
            context: .init(source: "writer", sessionID: session, inputID: "display"),
            executionID: UUID().uuidString, results: ActionReportStore())
        if operation == "UI.Island.end" {
            _ = try await IslandActivities(island: service).end(invocation: input)
        } else {
            _ = try await IslandActivities(island: service).present(invocation: input)
        }
    }
    await writer.start()
    for phase in [WriterIslandPresentation.Phase.completed, .declined, .failed, .cancelled, .interrupted] {
        let run = UUID().uuidString
        await writer.begin(delegateID: run, goal: "测试终态")
        let start = ContinuousClock.now + .seconds(3)
        while state.detailActivity == nil, ContinuousClock.now < start { await Task.yield() }
        try #require(state.detailActivity != nil)
        await writer.update(delegateID: run, phase: .waitingUser)
        await writer.update(delegateID: run, phase: .cancelling)
        await writer.update(delegateID: run, phase: phase, step: phase.title)
        let expansionID = run + ":" + phase.rawValue
        let terminal = ContinuousClock.now + .seconds(2)
        while state.detailActivity?.content.expansionID != expansionID, ContinuousClock.now < terminal {
            await Task.yield()
        }
        #expect(state.detailActivity?.content.subtitle == phase.title)
        let end = ContinuousClock.now + .seconds(3)
        while state.detailActivity != nil, ContinuousClock.now < end { await Task.yield() }
        #expect(state.activities.isEmpty)
        await writer.update(delegateID: run, phase: .running, step: "迟到")
        await Task.yield()
        #expect(state.activities.isEmpty)
    }
    await writer.stop()
    await state.stop()
}

@Test func assistantTaskIslandFollowsTaskJournalLifecycle() throws {
    var tasks = ForegroundTaskJournal()
    #expect(tasks.islandContent == nil)
    try tasks.beginTask(goal: "测试前台目标", taskID: "task_1", sessionID: nil, inputID: UUID().uuidString)
    let content = try #require(tasks.islandContent)
    #expect(content.detail?.text == "测试前台目标")
    #expect(content.expansionID == tasks.activeTaskID)
    try tasks.requestFinish(summary: "完成")
    try tasks.settleTask()
    #expect(tasks.islandContent == nil)
}

@Test @MainActor func taskAppPublishesActivityAndEndsItOnShutdown() async throws {
    let state = IslandState()
    state.setAvailable(true)
    let failures = AgentRuntimeLogWorkflow()
    let presentation = ForegroundTaskPresentation(island: state, failures: failures)
    var tasks = ForegroundTaskJournal()
    try tasks.beginTask(goal: "Assistant 独立前台目标", taskID: "task_1", sessionID: nil, inputID: UUID().uuidString)
    presentation.submit(tasks)
    let deadline = ContinuousClock.now + .seconds(5)
    while state.detailActivity == nil, ContinuousClock.now < deadline { await Task.yield() }
    #expect(state.detailActivity?.content.detail?.text == "Assistant 独立前台目标")
    try await presentation.stop()
    #expect(state.activities.isEmpty)
    await state.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func cameraAndApplicationControlOwnIndependentIslandSlots() async throws {
    let ui = UIContainer()
    try ui.start()
    let manager = AgentManager()
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let service = IslandPresentationService(state: ui.island)
    let camera = CameraActivityState(presentation: ui.camera, island: ui.island)
    let assembly = try BehaviorAssembly(capabilityModules: [
        UIIsland(activities: IslandActivities(island: service)),
        CameraActionApp(view: CameraView(ui: ui, activity: camera)),
    ])
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly))
    let output = await AgentOutputRouter(
        manager: manager, requests: input, tools: assembly.tools, policy: policy, sink: { _ in })
    let visionPerception = try VisionPerceptionAgent(
        sessionID: UUID().uuidString, uiCamera: ui.camera,
        context: AgentContextRepository(
            agent: .visionPerception, scope: UUID().uuidString, state: CameraRequestContext()))
    let application = try ApplicationControlAgent(
        sessionID: UUID().uuidString,
        context: AgentContextRepository(
            agent: .applicationControl, scope: UUID().uuidString, state: ApplicationControlContextState()))
    let cameraSession = VisionPerceptionExecutionSession(manager: manager, output: output, agent: visionPerception)
    let applicationSession = ApplicationControlExecutionSession(manager: manager, output: output, agent: application)
    try await cameraSession.prepareForInteraction()
    try await applicationSession.prepareForInteraction()
    func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        try #require(condition())
    }
    camera.countdown = 3
    #expect(ui.camera.snapshot.countdown == 3)
    camera.controlBusy = true
    let reflected = try #require(
        try JSONSerialization.jsonObject(with: try await directory.readState(path: "Camera.presentation").facts)
            as? [String: Any])
    #expect(reflected["busy"] as? Bool == true)
    #expect(reflected["countdown"] as? Int == 3)
    camera.controlBusy = false
    try await wait { ui.island.headerActivity?.owner == "Camera" }
    #expect(ui.island.headerActivity?.content.title == "Photo countdown")
    try await application.observeConnection(.init(availability: .available, phase: .connected, recovery: .idle))
    try await wait { ui.island.activities.contains { $0.owner.hasPrefix("applicationControl:") } }
    camera.countdown = nil
    try await wait { !ui.island.activities.contains { $0.owner == "Camera" } }
    try await application.observeConnection(.init(availability: .poweredOff, phase: .idle, recovery: .idle))
    try await wait {
        ui.island.activities.contains { $0.owner.hasPrefix("applicationControl:") && $0.content.tone == .warning }
    }
    try await wait { ui.island.activities.isEmpty }
    camera.photoBusy = true
    try await wait { ui.island.activities.contains { $0.owner == "Camera" } }
    await cameraSession.shutdown()
    #expect(ui.island.headerActivity?.owner == "Camera")
    camera.setForeground(false)
    #expect(ui.island.activities.isEmpty)
    camera.setForeground(true)
    #expect(ui.island.headerActivity?.content.title == "Processing photo")
    camera.photoBusy = false
    await applicationSession.shutdown()
    #expect(ui.island.activities.isEmpty)
    #expect(await application.presentationFailure == nil)
    await output.shutdown()
    await ui.stop()
}

@Test(arguments: [false, true]) @MainActor
func assistantInterruptionShowsOnlyLeadingIconAndPreservesTaskExpansion(expanded: Bool) async throws {
    let state = IslandState()
    state.setAvailable(true)
    defer { state.setAvailable(false) }
    let service = IslandPresentationService(state: state)
    try state.publishSlot(
        owner: "test.task",
        content: .init(
            title: "任务", primary: .symbol(name: "scope"), priority: .normal, detail: .init(text: "当前任务")))
    try state.setExpanded(expanded)
    let id = UUID().uuidString
    let content = AssistantExecutionSession.inputDecisionContent
    #expect(content.liveActivity == false)
    let payload = String(decoding: try JSONEncoder().encode(content), as: UTF8.self)
    _ = try await IslandActivities(island: service).present(
        invocation: islandInput(
            "present", parameters: ["activityID": id, "revision": "1", "content": payload], source: "assistant"))
    #expect(state.headerActivity?.content.primary == .symbol(name: "stop.circle"))
    #expect(state.headerActivity?.content.secondary == nil)
    #expect(state.detailActivity?.owner == "test.task")
    #expect(state.expanded == expanded)
    #expect(state.selected?.owner == "test.task")
    _ = try await IslandActivities(island: service).end(
        invocation: islandInput(
            "end", parameters: ["activityID": id, "revision": "2"], source: "assistant"))
    #expect(state.statusActivity == nil)
    #expect(state.expanded == expanded)
    #expect(state.detail?.text == (expanded ? "当前任务" : nil))
}
