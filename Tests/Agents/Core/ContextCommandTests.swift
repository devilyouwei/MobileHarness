import Actions
import AgentCore
import FunctionContracts
import Testing

@testable import Agents

@Test func contextCommandsProduceActionCallsAndKeepRoleSelectionsIsolated() throws {
    let wait = ActionDeclaration(
        path: .init(domain: "", module: "", function: "wait"), doc: "", tagForm: .both)
    let run = ActionDeclaration(
        path: .init(domain: "Example", module: "", function: "run"), doc: "",
        route: .scheduled)
    let app = try ActionCapabilityNode(
        path: "Example", summary: "", children: [.init(action: run)])
    let root = try ActionCapabilityNode(
        path: "", summary: "", actions: SystemActionApp.contextCommands + [wait], children: [app])
    let sessions = try AgentPromptRegistry(fixtureCapabilityTree(ActionCapabilityDirectory(root: root)))
    try sessions.open(session: "s")
    let configuration = PromptTree.Configuration(startup: [])
    func catalog(_ role: String) throws -> CapabilityRegistry {
        let view = try sessions.tree(session: "s", role: role, configuration: configuration).node()
        return try .init(actions: view.declarations.map { .init(alias: $0.path.description, declaration: $0) })
    }

    let initial = try catalog("caller")
    var parsed = GenerationTrace(capabilities: initial)
    try parsed.append(#"<load path="Example"/>"#)
    parsed.finish()
    let call = try #require(parsed.calls.first)
    #expect(initial.actions.first { $0.path == call.actionPath }?.route == .context)
    #expect(!initial.permits(call))
    #expect(try catalog("other").actions.allSatisfy { $0.path.domain.isEmpty })
    let load = try #require(ActionIdentifier(path: call.actionPath.description))
    _ = try sessions.tree(session: "s", role: "caller", configuration: configuration).apply(
        .init(actionPath: load, parameters: call.parameters))
    #expect(try catalog("caller").resolveAction("Example.run", parameters: [:]).actionPath.nodePath == "Example")
    #expect(try catalog("other").actions.allSatisfy { $0.path.domain.isEmpty })

    var paired = GenerationTrace(capabilities: initial)
    try paired.append(#"<wait><load path="Example"/></wait>"#)
    paired.finish()
    #expect(paired.events.contains(.rejected(.init(kind: .action, alias: "load", reason: .contextCommandInsideGroup))))
    #expect(paired.calls.map(\.actionPath.description) == ["wait", "wait"])
}

@Test func taskAppSelectsReplacementAndDeferredCompletionBeforeHostPersistence() throws {
    #expect(
        try ForegroundTaskTransition.plan(
            active: true, goal: "New goal", summary: "Prior goal done", canCompleteImmediately: true
        ) == .complete(summary: "Prior goal done", replacement: "New goal"))
    #expect(
        try ForegroundTaskTransition.plan(
            active: true, goal: nil, summary: "Done", canCompleteImmediately: false
        ) == .requestFinish(summary: "Done"))
    #expect(throws: ActionArguments.ValidationError.missing("previousSummary")) {
        try ForegroundTaskTransition.plan(active: true, goal: "New goal", summary: nil, canCompleteImmediately: true)
    }
    #expect(throws: ForegroundTaskTransition.Failure.replacementRequiresSettlement) {
        try ForegroundTaskTransition.plan(
            active: true, goal: "New goal", summary: "Prior goal done", canCompleteImmediately: false)
    }
}

@Test func speechAppValidatesWakeConditionsAndProjectsQuietPolicy() throws {
    #expect(try SpeakingPolicyTransition.wakeCondition(" literal:continue ", enabled: false) == "literal:continue")
    #expect(throws: ActionArguments.ValidationError.invalidValue("wakeCondition")) {
        try SpeakingPolicyTransition.wakeCondition("literal:", enabled: false)
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("wakeCondition")) {
        try SpeakingPolicyTransition.wakeCondition("continue", enabled: true)
    }
    let quiet = SpeakingPolicySnapshot(enabled: false, wakeCondition: "literal:continue")
    #expect(
        SpeakingPolicyTransition.project(enabled: false, condition: nil, previous: quiet).wakeCondition
            == "literal:continue")
    #expect(SpeakingPolicyTransition.project(enabled: true, condition: nil, previous: quiet).wakeCondition == nil)
}
