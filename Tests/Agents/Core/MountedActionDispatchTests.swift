import Actions
import AgentCore
import FunctionContracts
import Testing

@Test func mountDeclarationsProduceActionCallsAndKeepCallerStateIsolated() throws {
    let load = ActionDeclaration(
        path: .init(domain: "", module: "", function: "load"), doc: "", parameters: [.init("path")])
    let wait = ActionDeclaration(
        path: .init(domain: "", module: "", function: "wait"), doc: "", tagForm: .both)
    let run = ActionDeclaration(
        path: .init(domain: "Example", module: "", function: "run"), doc: "",
        route: .scheduled)
    let app = try ActionCapabilityNode(
        path: "Example", summary: "", children: [.init(action: run)])
    let root = try ActionCapabilityNode(
        path: "", summary: "", actions: [load, wait], children: [app],
        mountControls: [
            .init(declaration: load) { mount, arguments in
                try mount.load(ActionArguments(arguments).requiredString("path", maximumUTF8Bytes: 256))
            }
        ])
    var caller = try ActionCapabilityMount(root: root)
    let other = try ActionCapabilityMount(root: root)
    func catalog(_ mount: ActionCapabilityMount) throws -> CapabilityRegistry {
        try .init(actions: mount.view().loadedDeclarations.map { .init(alias: $0.path.description, declaration: $0) })
    }

    let initial = try catalog(caller)
    var parsed = GenerationTrace(capabilities: initial)
    try parsed.append(#"<load path="Example"/>"#)
    parsed.finish()
    let call = try #require(parsed.calls.first)
    #expect(initial.actions.first { $0.path == call.actionPath }?.usesMount == true)
    #expect(!initial.permits(call))
    #expect(try catalog(other).actions.allSatisfy { $0.path.domain.isEmpty })
    try caller.perform(load.path, arguments: call.parameters)
    #expect(try catalog(caller).resolveAction("Example.run", parameters: [:]).channel == "Example")
    #expect(try catalog(other).actions.allSatisfy { $0.path.domain.isEmpty })

    var paired = GenerationTrace(capabilities: initial)
    try paired.append(#"<wait><load path="Example"/></wait>"#)
    paired.finish()
    #expect(paired.events.contains(.rejected(.init(kind: .action, alias: "load", reason: .mountedActionInsideGroup))))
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
