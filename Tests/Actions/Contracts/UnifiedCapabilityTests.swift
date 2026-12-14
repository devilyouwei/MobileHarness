import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageCore
import Testing

@testable import Actions
@testable import Agents

private struct UnifiedFixtureModule: FixtureRoutes {
    let definitions: [ActionBinding]
}
private actor UnifiedFixtureLog {
    private(set) var values: [String] = []
    func record(_ value: String) { values.append(value) }
}

@Test(.actionCatalog) func oneImplementationReturnsTheSameValueThroughBothProtocols() async throws {
    let session = UUID().uuidString
    let input = UUID().uuidString
    let correlation = UUID().uuidString
    let context = ActionExecutionContext(
        source: "fixture", sessionID: session, inputID: input,
        sequence: 4, correlationID: correlation, ordinal: 2)
    let log = UnifiedFixtureLog()
    let path = ActionIdentifier(domain: "Fixture", module: "Query", function: "read")
    let function = ActionFunction(
        path: path, displayName: "Read", kind: .finite, completion: "Return the selected value.",
        resolvingResources: { request in
            [ActionResource(rawValue: "fixture." + (request.parameters["target"] ?? "missing"))]
        }, dynamicTimeout: { _ in try .init(expected: .zero, timeout: .seconds(2)) },
        completing: { invocation in
            #expect(invocation.context == context)
            await log.record(invocation.context.source)
            return .value(invocation.call.parameters["target"] ?? "missing")
        })
    let actionBinding = ActionBinding(function: function)
    let toolBinding = ActionBinding(
        function: function, protocols: [.tool], executionPolicy: .direct, directResultPolicy: .returning)
    let actionRegistry = try ScheduledFixture(definitions: [actionBinding])
    let toolRegistry = try DirectFixture(modules: [UnifiedFixtureModule(definitions: [toolBinding]).tools])
    let scheduled = FunctionInvocation(
        call: .init(actionPath: path, parameters: ["target": "one"]),
        context: context, executionID: UUID().uuidString)
    #expect(try await FunctionExecutor(registry: actionRegistry).execute(scheduled) == .value("one"))
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: path.description, arguments: ["target": "one"])
    #expect(try await toolRegistry.resources(for: call) == [ActionResource(rawValue: "fixture.one")])
    #expect(try await toolRegistry.timeout(for: call) == .seconds(2))
    let result = try await toolRegistry.execute(
        call,
        context: .init(
            source: "fixture", sessionID: session, inputID: input, sequence: 4,
            correlationID: correlation, ordinal: 2))
    #expect(result?.completion == .value("one"))
    #expect(result?.value == "one" && result?.callID == call.id && result?.isError == false)
    #expect(await log.values == ["fixture", "fixture"])
}

@Test(.actionCatalog) func oneGazeFunctionRunsScheduledAndDirectWithPreservedContext() async throws {
    let log = UnifiedFixtureLog()
    let definition = ActionBinding(
        function: AvatarActionApp.moveEyesDefinition(handler: { invocation in
            try await AvatarActionApp(
                gaze: GazeControl(
                    updates: ClosureAvatarUpdates(onGaze: { _, invocation in
                        await log.record(invocation.context.source + ":" + String(invocation.context.sequence))
                    })
                )
            ).moveEyes(invocation: invocation)
        }), protocols: [.action, .tool], executionPolicy: .direct
    ).exposed(as: [.action, .tool])
    let module = UnifiedFixtureModule(definitions: [definition])
    let scheduler = ChannelScheduler(registry: try ScheduledFixture(modules: [module.actions]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("fixture"))
    let call = ActionCall(
        actionPath: .init(domain: "Avatar", module: "", function: "moveEyes"), parameters: ["x": "0.2", "y": "0.3"])
    let agent = AgentID(rawValue: "fixture")
    try await scheduler.enqueue(invocation: FunctionInvocation(source: agent, input: input, call: call, sequence: 7))
    try await scheduler.finish(scope: .input(input.id), source: agent)
    let tool = NodeInvocation(
        id: UUID().uuidString, fixturePath: definition.path.description, arguments: ["x": "0.2", "y": "0.3"])
    let result = try await DirectFixture(modules: [module.tools]).execute(
        tool,
        context: .init(source: "fixture", sessionID: input.sessionID, inputID: input.id, sequence: 8))
    #expect(result == nil)
    #expect(await log.values == ["fixture:7", "fixture:8"])
}

@Test(.actionCatalog) func implementationProtocolAvailabilityDoesNotGrantAgentPermission() throws {
    let path = ActionIdentifier(domain: "Fixture", module: "Query", function: "read")
    let module = UnifiedFixtureModule(definitions: [
        ActionBinding(path: path.description, handler: { _ in "ok" })
    ])
    let permissions = try CapabilityRegistry(internalActions: [
        InternalAction(domain: "Fixture", module: "Query", function: "read")
    ])
    #expect(throws: HarnessError.forbiddenFunction) {
        try CapabilityCoverage.validate(
            actions: ScheduledFixture(modules: [module.actions]),
            toolPaths: [path.description], capabilities: [permissions])
    }
    #expect(!permissions.permits(NodeInvocation(id: UUID().uuidString, fixturePath: path.description)))
}

private actor UnifiedGate {
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func open() {
        opened = true
        waiter?.resume()
        waiter = nil
    }
}
private actor UnifiedReceiptAgent: Agent {
    nonisolated let descriptor: AgentDescriptor
    nonisolated let outputs = AsyncStream<OutputEnvelope> { $0.finish() }
    private var lifecycle: AgentLifecycle = .registered
    private(set) var receipts: [ToolResult] = []
    init(capabilities: CapabilityRegistry) {
        descriptor = .init(
            category: .cognition, id: .init(rawValue: "fixture"), name: "Unified fixture", inputs: [],
            executionContracts: [ExecutionFeedback.toolResultContract],
            outputs: [.actionCall, .nodeRequest], capabilities: capabilities)
    }
    func start() { lifecycle = .running }
    func pause() { lifecycle = .paused }
    func resume() { lifecycle = .running }
    func stop() { lifecycle = .stopped }
    func status() -> AgentStatus { .init(lifecycle: lifecycle, queuedInputs: 0, processedInputs: receipts.count) }
    func receive(_ input: AgentInput) throws { throw HarnessError.unsupportedInput }
    func receiveExecution(_ input: ExecutionReceipt) throws {
        guard lifecycle == .running, case .toolResult(let result) = input.payload else {
            throw HarnessError.unsupportedInput
        }
        guard receipts.count < 8 else { throw HarnessError.queueFull }
        receipts.append(result)
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func nativeToolUsesSharedResourcesAndJoinsCancellationCleanup()
    async throws
{
    let started = UnifiedGate()
    let release = UnifiedGate()
    let nativeStarted = UnifiedGate()
    let cleaned = UnifiedGate()
    let log = UnifiedFixtureLog()
    let path = ActionIdentifier(domain: "Fixture", module: "Work", function: "run")
    let definition = ActionBinding(
        path: path, displayName: "Work", kind: .finite,
        completion: "Return after work or joined cleanup.",
        protocols: [.action, .tool], executionPolicy: .direct, directResultPolicy: .returning,
        resources: [.init(rawValue: "fixture.work")],
        completing: { invocation in
            let mode = invocation.call.parameters["mode"] ?? "missing"
            await log.record(mode + ":" + invocation.context.inputID)
            if mode == "first" {
                await started.open()
                await release.wait()
            }
            if mode == "hold" {
                await nativeStarted.open()
                do { try await Task.sleep(for: .seconds(20)) } catch {
                    await cleaned.open()
                    throw error
                }
            }
            return .value(mode)
        })
    let module = UnifiedFixtureModule(definitions: [definition])
    let resources = try ResourceCoordinator(definitions: [
        ResourceDefinition(id: .init(rawValue: "fixture.work"), allowedOwners: [.init(rawValue: "fixture")]) {}
    ])
    let scheduler = ChannelScheduler(registry: try ScheduledFixture(modules: [module.actions]), resources: resources)
    let permissions = try CapabilityRegistry(
        tools: [ToolRegistration(alias: "run", path: path.description, requiredParameters: ["mode"])],
        internalActions: [
            InternalAction(domain: "Fixture", module: "Work", function: "run", required: ["mode"])
        ])
    let agent = UnifiedReceiptAgent(capabilities: permissions)
    let manager = AgentManager()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(agent.descriptor.id)
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        tools: try DirectFixture(modules: [module.tools]), actions: scheduler, sink: { _ in })
    let first = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("fixture"))
    let executionOwner = ExecutionOwner(
        agent: agent.descriptor.id, incarnation: try await manager.identity(agent.descriptor.id), sessionID: session)
    let scheduled = OutputEnvelope(
        source: agent.descriptor.id, context: first.context,
        output: .actionCall(.init(actionPath: path, parameters: ["mode": "first"])), sequence: 1)
    await #expect(throws: HarnessError.forbiddenOutput) { try await gateway.dispatch(scheduled) }
    // Occupy the scheduler resource directly. Only Assistant generation can submit through the router.
    try await scheduler.enqueueFixture(
        invocation: ScheduledAction(envelope: scheduled, owner: executionOwner, feedback: .none))
    await started.wait()
    let native = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("native"))
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: path.description, arguments: ["mode": "second"])
    let work = Task {
        try await gateway.execute(
            .init(source: agent.descriptor.id, context: native.context, output: .nodeRequest(call), sequence: 2))
    }
    let rejected = try await work.value
    #expect(rejected.isError == true)
    #expect(await log.values == ["first:" + first.id])
    await release.open()
    try await scheduler.finish(scope: .input(first.id), source: .endpoint(executionOwner))
    let result = try await gateway.dispatch(
        .init(
            source: agent.descriptor.id, context: native.context,
            output: .nodeRequest(
                NodeInvocation(id: UUID().uuidString, fixturePath: path.description, arguments: call.arguments)),
            sequence: 2))
    #expect(result?.completion == .value("second"))
    #expect(await log.values == ["first:" + first.id, "second:" + native.id])
    let receipts = await agent.receipts
    #expect(receipts.count == 2 && receipts.first?.isError == true && receipts.last?.completion == .value("second"))
    try await scheduler.finish(scope: .input(first.id), source: .endpoint(executionOwner))
    let held = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("hold"))
    let cancellation = Task {
        try await gateway.dispatch(
            .init(
                source: agent.descriptor.id, context: held.context,
                output: .nodeRequest(
                    .init(id: UUID().uuidString, fixturePath: path.description, arguments: ["mode": "hold"])),
                sequence: 3))
    }
    await nativeStarted.wait()
    cancellation.cancel()
    await #expect(throws: CancellationError.self) { try await cancellation.value }
    await cleaned.wait()
    #expect(await scheduler.executionSnapshot().records.count == 1)
    #expect(await agent.receipts.count == 2)
    await gateway.shutdown()
}

@Test(.actionCatalog) func canonicalCatalogRejectsCrossProtocolDuplicatesAndHiddenInvalidMetadata() throws {
    let path = ActionIdentifier(domain: "Fixture", module: "Work", function: "run")
    let scheduled = ActionBinding(
        path: path, displayName: "Run", kind: .finite, completion: "Completed.", handler: { _ in })
    let native = ActionBinding(path: path.description, completing: { _ in })
    #expect(throws: ActionExecutionError.duplicateDefinition(path)) {
        try FixtureCatalog(definitions: [scheduled, native])
    }
    let hidden = scheduled.exposed(as: [])
    #expect(throws: ActionExecutionError.invalidDefinition(path)) {
        try FixtureCatalog(definitions: [hidden])
    }
}

@Test(.actionCatalog, arguments: ["success", "failure", "cancelled"])
func normalizedNativeInvocationRetainsFailurePrecedenceValueAndCallIdentity(_ outcome: String) async throws {
    let id = UUID().uuidString
    let context = ActionExecutionContext(
        source: "fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString, sequence: 7,
        correlationID: UUID().uuidString, ordinal: 3)
    let report = try ActionReport(entries: [
        .init(
            path: "Fixture.Query.read",
            status: outcome == "success" ? .succeeded : outcome == "failure" ? .failed : .cancelled,
            code: outcome == "success" ? nil : outcome == "failure" ? .handlerFailed : .cancelled)
    ])
    let definition = ActionBinding(
        path: .init(domain: "Fixture", module: "Query", function: "read"),
        displayName: "Read", kind: .finite, completion: "Read acknowledged.",
        protocols: [.tool], executionPolicy: .direct,
        directResultPolicy: .returning,
        completing: { invocation in
            #expect(invocation.executionID == id)
            #expect(invocation.context == context)
            #expect(invocation.call.parameters == ["value": "native"])
            try await invocation.results.record(report)
            return .value("actual result")
        })
    let module = UnifiedFixtureModule(definitions: [definition])
    let response = try #require(
        try await DirectFixture(modules: [module.tools]).execute(
            NodeInvocation(id: id, fixturePath: "Fixture.Query.read", arguments: ["value": "native"]), context: context)
    )
    #expect(response.callID == id && response.isError == (outcome != "success"))
    #expect(response.completion == (outcome == "success" ? .value("actual result") : .report(report)))
}

private struct PureFunctionFixture: CapabilityModule {
    let definitions: [ActionFunction]
}

@Test(.actionCatalog) func pureCatalogValidatesAndAdditionalDomainsRegisterWithoutGatewayChanges() throws {
    let path = ActionIdentifier(domain: "Fixture", module: "Query", function: "read")
    let function = ActionFunction(
        path: path, displayName: "Read", kind: .finite, completion: "Read completed.", handler: { _ in })
    #expect(throws: ActionExecutionError.duplicateDefinition(path)) {
        try CapabilityCatalog(modules: [PureFunctionFixture(definitions: [function, function])])
    }
    let invalid = ActionFunction(
        path: path, displayName: "", kind: .finite, completion: "Completed.", handler: { _ in })
    #expect(throws: ActionExecutionError.invalidDefinition(path)) {
        try CapabilityCatalog(modules: [PureFunctionFixture(definitions: [invalid])])
    }
    let extended = try BehaviorAssembly(capabilityModules: [PureFunctionFixture(definitions: [function])])
    #expect(extended.actions.functions.contains(path))
}

@Test(.actionCatalog) func producerFailureCodeIsIndependentOfCallProtocol() async throws {
    let log = UnifiedFixtureLog()
    let function = AvatarActionApp.moveEyesDefinition(handler: { invocation in
        try await AvatarActionApp(
            gaze: GazeControl(updates: ClosureAvatarUpdates(onGaze: { _, _ in await log.record("effect") }))
        ).moveEyes(
            invocation: invocation)
    })
    let path = function.path
    let invocation = FunctionInvocation(
        call: .init(actionPath: path, parameters: ["x": "2", "y": "0"]),
        context: .init(
            source: "fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString),
        executionID: UUID().uuidString)
    let action = try FunctionExecutor(registry: ScheduledFixture(definitions: [ActionBinding(function: function)]))
    do {
        _ = try await action.execute(invocation)
        Issue.record("Invalid arguments executed")
    } catch {
        #expect(ActionReport.code(for: error).rawValue == "invalidArguments")
    }
    let binding = ActionBinding(function: function, protocols: [.tool], executionPolicy: .direct)
    let native = try DirectFixture(modules: [UnifiedFixtureModule(definitions: [binding]).tools])
    let response = try await native.execute(
        NodeInvocation(
            id: UUID().uuidString, fixturePath: path.description, arguments: invocation.call.parameters),
        context: invocation.context)
    #expect(response?.failureCode == .invalidArguments && response?.isError == true)
    #expect(await log.values.isEmpty)
}

@Test(.actionCatalog) func sharedFunctionRegistryOwnsImplementationResourcesAndBudgetAcrossProtocolViews() async throws
{
    let path = ActionIdentifier(domain: "Fixture", module: "Query", function: "read")
    let log = UnifiedFixtureLog()
    let function = ActionFunction(
        path: path, displayName: "Read", kind: .finite, completion: "Read completed.",
        resources: [.init(rawValue: "fixture.journal")], timeout: .seconds(2),
        completing: { input in
            await log.record(input.context.source)
            return .value("canonical")
        })
    let functions = try FunctionRegistry(definitions: [function])
    let shadow = ActionFunction(
        path: path, displayName: "Read", kind: .finite, completion: "Read completed.",
        completing: { _ in
            Issue.record("Registration must not replace the canonical handler")
            return .value("shadow")
        })
    let actions = try ScheduledFixture(definitions: [ActionBinding(function: shadow)], functions: functions)
    let native = ActionBinding(
        function: shadow, protocols: [.tool], executionPolicy: .direct, directResultPolicy: .returning)
    let tools = try DirectFixture(modules: [UnifiedFixtureModule(definitions: [native]).tools], functions: functions)
    let invocation = FunctionInvocation(
        call: .init(actionPath: path),
        context: .init(
            source: "fixture", sessionID: UUID().uuidString, inputID: UUID().uuidString),
        executionID: UUID().uuidString)
    #expect(try actions.definition(for: path).resources == function.resources)
    let call = NodeInvocation(id: UUID().uuidString, fixturePath: path.description)
    #expect(try await tools.resources(for: call) == function.resources)
    #expect(try await tools.timeout(for: call) == .seconds(2))
    #expect(try await FunctionExecutor(registry: actions).execute(invocation) == .value("canonical"))
    #expect(try await tools.execute(call, context: invocation.context)?.value == "canonical")
    #expect(await log.values == ["fixture", "fixture"])
}

@Test(.actionCatalog) func invocationFailurePreservesReportAndAllowsNextCall() async throws {
    let path = ActionIdentifier(domain: "Fixture", module: "Work", function: "run")
    let report = try ActionReport(entries: [
        .init(path: "step.motor1", status: .succeeded),
        .init(
            path: "step.motor2", status: .failed, code: .disconnected,
            details: ["failureDescription": "Motor feedback disconnected"]),
    ])
    let function = ActionFunction(
        path: path, displayName: "Work", kind: .finite, completion: "Return the measured outcome.",
        completing: { input in
            if input.call.parameters["mode"] == "fail" { throw ActionReportedError(report) }
            return .value("next completed")
        })
    let binding = ActionBinding(
        function: function, protocols: [.action, .tool],
        executionPolicy: .direct,
        directResultPolicy: .returning)
    let module = UnifiedFixtureModule(definitions: [binding])
    let permissions = try CapabilityRegistry(
        tools: [ToolRegistration(alias: "run", path: path.description, requiredParameters: ["mode"])])
    let agent = UnifiedReceiptAgent(capabilities: permissions)
    let manager = AgentManager()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(agent.descriptor.id)
    let scheduler = ChannelScheduler(registry: try ScheduledFixture(modules: [module.actions]))
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        tools: try DirectFixture(modules: [module.tools]), actions: scheduler, sink: { _ in })
    let failed = try await gateway.dispatch(
        .init(
            source: agent.descriptor.id,
            context: AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("failure")).context,
            output: .nodeRequest(
                .init(id: UUID().uuidString, fixturePath: path.description, arguments: ["mode": "fail"])),
            sequence: 1))
    #expect(failed?.isError == true && failed?.failureCode?.rawValue == "disconnected")
    guard case .report(let returned) = failed?.completion else {
        Issue.record("Structured producer report was lost")
        return
    }
    #expect(returned.entries == report.entries)
    #expect(returned.failureDescription == "Motor feedback disconnected")
    let next = try await gateway.dispatch(
        .init(
            source: agent.descriptor.id,
            context: AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("next")).context,
            output: .nodeRequest(
                .init(id: UUID().uuidString, fixturePath: path.description, arguments: ["mode": "next"])),
            sequence: 2))
    #expect(next?.completion == .value("next completed"))
    let receipts = await agent.receipts
    #expect(receipts.count == 2)
    guard case .report(let feedback) = receipts.first?.completion else {
        Issue.record("Structured feedback was lost")
        return
    }
    #expect(feedback.entries.map(\.path) == returned.entries.map(\.path))
    #expect(feedback.entries.map(\.details) == returned.entries.map(\.details))
    #expect(feedback.executionFailure?.rawValue == returned.executionFailure?.rawValue)
    #expect(feedback.failureDescription == returned.failureDescription)
    #expect(receipts.last?.completion == .value("next completed"))
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func cancelledDirectCallRetainsIndependentFailureInExecutionEvidence()
    async throws
{
    let path = ActionIdentifier(domain: "Fixture", module: "Cleanup", function: "run")
    let started = UnifiedGate()
    let function = ActionFunction(
        path: path, displayName: "Cleanup", kind: .finite, completion: "Joined.",
        completing: { _ in
            await started.open()
            do {
                try await Task.sleep(for: .seconds(30))
                return .completed
            } catch {
                return .report(
                    try ActionReport(entries: [
                        .init(path: "committed", status: .succeeded),
                        .init(path: "cleanup", status: .failed, code: .handlerFailed),
                    ]))
            }
        })
    let binding = ActionBinding(
        function: function, protocols: [.tool], executionPolicy: .direct, directResultPolicy: .returning)
    let module = UnifiedFixtureModule(definitions: [binding])
    let agent = UnifiedReceiptAgent(
        capabilities: try CapabilityRegistry(tools: [ToolRegistration(alias: "run", path: path.description)]))
    let manager = AgentManager()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(agent.descriptor.id)
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        tools: try DirectFixture(modules: [module.tools]),
        sink: { _ in })
    let input = AgentInput(id: UUID().uuidString, sessionID: session, payload: .event("fixture"))
    let execution = Task {
        try await gateway.execute(
            .init(
                source: agent.descriptor.id, context: input.context,
                output: .nodeRequest(.init(id: UUID().uuidString, fixturePath: path.description)), sequence: 1))
    }
    await started.wait()
    execution.cancel()
    await #expect(throws: CancellationError.self) { try await execution.value }
    let evidence = await gateway.executionResults(inputID: input.id)
    guard case .report(let report) = evidence.outputs.first?.tool?.completion else {
        Issue.record("Independent cleanup failure was discarded")
        await gateway.shutdown()
        await manager.stopAll()
        return
    }
    #expect(report.status == .partialFailure && evidence.outputs.first?.isError == true)
    #expect(await agent.receipts.isEmpty)
    await gateway.shutdown()
    await manager.stopAll()
}

@Test(.actionCatalog) func internalToolCompletionStaysWithCallerAndPreservesOrdinaryFeedback() async throws {
    let path = ActionIdentifier(domain: "Fixture", module: "Internal", function: "present")
    let log = UnifiedFixtureLog()
    let binding = ActionBinding(
        path: path, displayName: "Internal fixture", kind: .finite, completion: "Actual completion",
        protocols: [.tool], executionPolicy: .direct, directResultPolicy: .returning,
        completing: { invocation in
            await log.record(invocation.call.parameters["mode"] ?? "ok")
            if invocation.call.parameters["mode"] == "fail" { throw HarnessError.invalidTransition }
            return .value("accepted")
        })
    let agent = UnifiedReceiptAgent(
        capabilities: try .init(internalTools: [
            .init(path: path.description, optional: ["mode"])
        ]))
    let manager = AgentManager()
    let session = UUID().uuidString
    try await manager.register(agent, sessionID: session)
    try await manager.start(agent.descriptor.id)
    let gateway = await AgentOutputRouter(
        manager: manager, requests: AgentPeerTransport(manager: manager),
        tools: try DirectFixture(modules: [UnifiedFixtureModule(definitions: [binding]).tools]),
        actions: ChannelScheduler(registry: ScheduledFixture()), sink: { _ in })
    let consumer = try await gateway.bindOutput(for: agent)
    func envelope(_ mode: String = "ok", round: String? = nil, path value: String? = nil) -> OutputEnvelope {
        .init(
            source: agent.descriptor.id,
            context: .init(sessionID: session, source: "fixture"),
            output: .nodeRequest(
                .init(id: UUID().uuidString, fixturePath: value ?? path.description, arguments: ["mode": mode])),
            roundID: round)
    }
    let success = try await consumer.execution.call(envelope(), delivery: .internalCompletion)
    #expect(!success.isError && success.tool?.value == "accepted")
    let failure = try await consumer.execution.call(envelope("fail"), delivery: .internalCompletion)
    #expect(failure.isError && failure.tool?.isError == true)
    #expect(await agent.receipts.isEmpty)
    await #expect(throws: AgentExecutionPort.AdmissionError.internalCallRequired) {
        try await consumer.execution.call(envelope(round: UUID().uuidString), delivery: .internalCompletion)
    }
    await #expect(throws: AgentExecutionPort.AdmissionError.internalCallRequired) {
        try await consumer.execution.call(envelope(path: "Fixture.Other.run"), delivery: .internalCompletion)
    }
    #expect(await log.values.count == 2)
    await #expect(throws: AgentExecutionPort.AdmissionError.toolCallRequired) {
        try await consumer.execution.call(envelope().replacingOutput(.control("agent.finished")))
    }
    let ordinary = try await consumer.execution.execute(envelope())
    #expect(!ordinary.isError)
    #expect(await agent.receipts.count == 1)
    await gateway.shutdown()
    await manager.stopAll()
}
