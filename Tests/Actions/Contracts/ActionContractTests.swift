import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import StorageCore
import Testing

@testable import Actions
@testable import Agents

private actor ContractGate {
    private var open = false
    private var waiter: CheckedContinuation<Void, Never>?

    func wait() async {
        if open { return }
        await withCheckedContinuation { continuation in
            precondition(waiter == nil)
            waiter = continuation
        }
    }

    func release() {
        open = true
        waiter?.resume()
        waiter = nil
    }
}

private actor ContractState {
    var effects = 0
    var animationPending = false
    var lastExecutionID: String?

    func commit(id: String? = nil) {
        effects += 1
        lastExecutionID = id
    }
    func setExpression() {
        effects += 1
        animationPending = true
    }
}

private let contractPath = ActionPath(domain: "Fixture", module: "Control", function: "perform")

private func contractInvocation(path: ActionPath = contractPath) -> ActionInvocation {
    ActionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("contract")),
        call: ActionCall(actionPath: path))
}

private func contractDefinition(
    path: ActionPath = contractPath, kind: ActionBinding.Kind = .finite,
    handler: @escaping ActionHandler = { _ in }
) -> ActionBinding {
    ActionBinding(
        path: path, displayName: "测试动作", kind: kind, completion: "Fixture operation acknowledged.", handler: handler)
}

@Test(.actionCatalog) func actionDefinitionsRejectDuplicatesInvalidMetadataAndMissingGrants() throws {
    let definition = contractDefinition()
    #expect(throws: ActionExecutionError.duplicateDefinition(contractPath.executionIdentifier)) {
        try ActionRegistry(definitions: [definition, definition])
    }
    for completion in [" ", String(repeating: "x", count: 513)] {
        #expect(throws: ActionExecutionError.invalidDefinition(contractPath.executionIdentifier)) {
            try ActionRegistry(definitions: [
                ActionBinding(
                    path: contractPath, displayName: "测试动作", kind: .finite, completion: completion, handler: { _ in })
            ])
        }
    }
    for displayName in ["", " \n", String(repeating: "界", count: 86)] {
        #expect(throws: ActionExecutionError.invalidDefinition(contractPath.executionIdentifier)) {
            try ActionRegistry(definitions: [
                ActionBinding(
                    path: contractPath, displayName: displayName, kind: .finite,
                    completion: "Fixture acknowledged.", handler: { _ in })
            ])
        }
    }
    let malformed = ActionPath(domain: "bad module", module: "Control", function: "perform")
    #expect(throws: ActionExecutionError.invalidDefinition(malformed.executionIdentifier)) {
        try ActionRegistry(definitions: [contractDefinition(path: malformed)])
    }
    #expect(throws: ActionExecutionError.definitionCapacityExceeded) {
        try ActionRegistry(definitions: Array(repeating: definition, count: 257))
    }
    let registry = try ActionRegistry(definitions: [definition])
    let model = try CapabilityRegistry(actions: [
        ActionRegistration(alias: "run", path: contractPath)
    ])
    try registry.validate(capabilities: model)
    let missing = InternalAction(domain: "Fixture", module: "Control", function: "missing")
    #expect(throws: ActionExecutionError.missingHandler(missing.path.executionIdentifier)) {
        try registry.validate(capabilities: model.adding(internalActions: [missing]))
    }
    #expect(throws: ActionExecutionError.missingHandler(contractPath.executionIdentifier)) {
        try ActionRegistry().validate(capabilities: model)
    }
    #expect(try registry.definition(for: contractPath.executionIdentifier).kind == .finite)
}

@Test(.actionCatalog) func assembledAgentCatalogsIncludeInternalActionsForStartupValidation() throws {
    let assistant = try AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities)
    let speech = try SpeechPerceptionAgent.runtimeCapabilities()
    let vision = try VisionPerceptionAgent.runtimeCapabilities()
    let catalogs = [assistant, speech, vision]
    let paths = Set(catalogs.flatMap { $0.actions.map(\.path) + $0.internalActions.map(\.path) })
    #expect(paths.contains(ActionPath(domain: "Speech", module: "Playback", function: "speak")))
    #expect(!paths.contains(ActionPath(domain: "Avatar", module: "", function: "moveEyes")))
    let visualTools = Set(vision.internalTools.map(\.path))
    #expect(
        ["Avatar.moveEyes", "Camera.showPose", "Camera.performAlbum"].allSatisfy(
            visualTools.contains))
    #expect(visualTools.allSatisfy { !$0.hasPrefix("NexArm.") })
    let registry = try ActionRegistry(definitions: paths.map { contractDefinition(path: $0) })
    for catalog in catalogs { try registry.validate(capabilities: catalog) }
}

@Test(.actionCatalog) func invocationRejectsNonActionsAndDerivesCallFromEnvelope() throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("contract"))
    #expect(throws: ActionExecutionError.invalidInvocation) {
        try ActionInvocation(
            envelope: OutputEnvelope(
                source: .assistant, context: input.context, output: .control("finish"), taskScope: input.taskScope))
    }
    let call = ActionCall(actionPath: contractPath, parameters: ["count": "2"])
    let invocation = try ActionInvocation(
        envelope: OutputEnvelope(
            source: .assistant, context: input.context, output: .actionCall(call), sequence: 7,
            taskScope: input.taskScope))
    #expect(invocation.call == call.executionRequest.functionRequest)
    #expect(invocation.channel == "Fixture.Control")
    #expect(invocation.testEnvelope.inputID == input.id && invocation.testEnvelope.sequence == 7)
}

@Test(.actionCatalog) func argumentReadersRejectMalformedValuesAndPreserveText() throws {
    let arguments = ActionArguments(["count": "3", "x": "-1", "text": " 你好 ", "emotion": "smile"])
    try arguments.validateAllowedKeys(["count", "x", "text", "emotion"])
    #expect(try arguments.requiredInt("count", range: 1...3) == 3)
    #expect(try arguments.requiredFiniteDouble("x", range: -1...1) == -1)
    #expect(try arguments.requiredString("text", maximumUTF8Bytes: 8) == " 你好 ")
    #expect(try arguments.requiredEnum("emotion", as: UIActions.Emotion.self) == .smile)
    #expect(throws: ActionArguments.ValidationError.invalidKeys) { try arguments.validateAllowedKeys(["count"]) }
    #expect(throws: ActionArguments.ValidationError.missing("missing")) {
        try arguments.requiredString("missing", maximumUTF8Bytes: 1)
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("text")) {
        try arguments.requiredString("text", maximumUTF8Bytes: 7)
    }
    for raw in ["nan", "inf", "-inf", "1e400", "1.01", "junk"] {
        #expect(throws: ActionArguments.ValidationError.invalidValue("x")) {
            try ActionArguments(["x": raw]).requiredFiniteDouble("x", range: -1...1)
        }
    }
    for raw in ["4", "1.5", String(repeating: "9", count: 100)] {
        #expect(throws: ActionArguments.ValidationError.invalidValue("count")) {
            try ActionArguments(["count": raw]).requiredInt("count", range: 1...3)
        }
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("emotion")) {
        try ActionArguments(["emotion": "SMILE"]).requiredEnum("emotion", as: UIActions.Emotion.self)
    }
}

@Test(.actionCatalog) func presentationRejectsInvalidEmotionBeforeEffects() async throws {
    let invocation = ActionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("contract")),
        call: ActionCall(
            actionPath: .init(domain: "Expression", module: "", function: "express"),
            parameters: ["emotion": "shut", "unexpected": "value"]))
    await #expect(throws: UIActions.ExpressionError.invalidEmotion) {
        try await ExpressionActionApp(
            presentation: ClosureExpressionPort(onSet: { _, _ in Issue.record("Unexpected effect") })
        ).setExpression(invocation: invocation)
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func finiteCompletionHoldsLaneButStateCommitDoesNotJoinAnimation()
    async throws
{
    let started = ContractGate()
    let release = ContractGate()
    let state = ContractState()
    let finitePath = ActionPath(domain: "Expression", module: "", function: "express")
    let setPath = ActionPath(domain: "Expression", module: "", function: "setExpression")
    let registry = try ActionRegistry(definitions: [
        contractDefinition(path: finitePath) { _ in
            await started.release()
            await release.wait()
        },
        contractDefinition(path: setPath, kind: .state) { invocation in
            try await ExpressionActionApp(
                presentation: ClosureExpressionPort(onSet: { _, _ in await state.setExpression() })
            ).setExpression(invocation: invocation)
        },
    ])
    let scheduler = ChannelScheduler(registry: registry)
    let first = contractInvocation(path: finitePath)
    let second = try ActionInvocation(
        envelope: OutputEnvelope(
            source: .assistant,
            context: (AgentInput(
                id: first.testEnvelope.inputID, sessionID: first.testEnvelope.sessionID,
                payload: .event("contract"))).context,
            output: .actionCall(ActionCall(actionPath: setPath, parameters: ["emotion": "smile"]))))
    let firstID = try await scheduler.enqueue(invocation: first)
    await started.wait()
    let secondID = try await scheduler.enqueue(invocation: second)
    let before = await scheduler.diagnosticSnapshot()
    #expect(before.records.filter { $0.executionID == secondID }.map(\.phase) == [.admitted])
    #expect(await state.effects == 0)
    await release.release()
    try await scheduler.finish(scope: .input(first.testEnvelope.inputID), source: AgentID(rawValue: "assistant"))
    #expect(await state.effects == 1)
    #expect(await state.animationPending)
    let after = await scheduler.diagnosticSnapshot()
    for id in [firstID, secondID] {
        #expect(after.records.filter { $0.executionID == id }.map(\.phase) == [.admitted, .started, .succeeded])
    }
    #expect(after.records.last?.kind == .state && after.records.last?.effect == .contractCompleted)
}

@Test(.actionCatalog) func diagnosticEvictionNeverDiscardsActionsAndEachAdmissionGetsAnID() async throws {
    let state = ContractState()
    let scheduler = ChannelScheduler(
        registry: try ActionRegistry(definitions: [
            contractDefinition { invocation in await state.commit(id: invocation.executionID) }
        ]),
        diagnosticCapacity: 2)
    let invocation = contractInvocation()
    let first = try await scheduler.enqueue(invocation: invocation)
    let second = try await scheduler.enqueue(invocation: invocation)
    #expect(first != second)
    try await scheduler.finish(scope: .input(invocation.testEnvelope.inputID), source: AgentID(rawValue: "assistant"))
    #expect(await state.effects == 2)
    #expect(await state.lastExecutionID == second)
    let snapshot = await scheduler.diagnosticSnapshot()
    #expect(snapshot.records.count == 2 && snapshot.evictedCount == 4)
    #expect(snapshot.records.last?.phase == .succeeded)
    let missing = contractInvocation(path: .init(domain: "Missing", module: "Control", function: "handler"))
    await #expect(throws: ActionExecutionError.missingHandler(missing.call.actionPath)) {
        try await scheduler.enqueue(invocation: missing)
    }
    #expect(await scheduler.diagnosticSnapshot().evictedCount == 4)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func cancellationDistinguishesQueuedFromPossiblyCommittedEffects()
    async throws
{
    let committed = ContractGate()
    let cancelled = ContractGate()
    let cleanup = ContractGate()
    let state = ContractState()
    let registry = try ActionRegistry(definitions: [
        contractDefinition { _ in
            await state.commit()
            await committed.release()
            await withTaskCancellationHandler {
                await cleanup.wait()
            } onCancel: {
                Task { await cancelled.release() }
            }
            try Task.checkCancellation()
        }
    ])
    let scheduler = ChannelScheduler(registry: registry)
    let invocation = contractInvocation()
    let running = try await scheduler.enqueue(invocation: invocation)
    await committed.wait()
    let queued = try await scheduler.enqueue(invocation: invocation)
    let updates = try await scheduler.observeExecutions()
    let cancellation = Task {
        await scheduler.cancel(scope: .input(invocation.testEnvelope.inputID), source: AgentID(rawValue: "assistant"))
    }
    await cancelled.wait()
    for await snapshot in updates {
        if snapshot.records.contains(where: { $0.id == queued && $0.phase == .cancelled }) { break }
    }
    let during = await scheduler.diagnosticSnapshot()
    #expect(during.records.last?.executionID == queued)
    #expect(during.records.last?.phase == .cancelled && during.records.last?.effect == .notStarted)
    #expect(!during.records.contains { $0.executionID == running && $0.phase == .cancelled })
    await cleanup.release()
    await cancellation.value
    #expect(await state.effects == 1)
    let after = await scheduler.diagnosticSnapshot()
    #expect(after.records.last?.executionID == running)
    #expect(after.records.last?.phase == .cancelled && after.records.last?.effect == .unknown)
}

private enum ContractFailure: Error, Equatable { case failed }

@Test(.actionCatalog) func handlerFailureKeepsOriginalErrorAndRecordsUnknownEffects() async throws {
    let scheduler = ChannelScheduler(
        registry: try ActionRegistry(definitions: [
            contractDefinition { _ in
                throw ContractFailure.failed
            }
        ]))
    let invocation = contractInvocation()
    try await scheduler.enqueue(invocation: invocation)
    try await scheduler.finish(scope: .input(invocation.testEnvelope.inputID), source: AgentID(rawValue: "assistant"))
    let snapshot = await scheduler.diagnosticSnapshot()
    #expect(snapshot.records.map(\.phase) == [.admitted, .started, .failed])
    #expect(snapshot.records.last?.effect == .unknown)
}

@Test(.actionCatalog) func finiteExpressionRetainsChannelUntilPerformanceAndRestorationFinish() async throws {
    let entered = ContractGate()
    let animation = ContractGate()
    let restoring = ContractGate()
    let restored = ContractGate()
    let state = ContractState()
    let expression = ExpressionActionApp(
        presentation: ClosureExpressionPort(
            onPresent: { _, _ in
                await entered.release()
                await animation.wait()
            },
            onRestore: { _ in
                await restoring.release()
                await restored.wait()
            }))
    let definition = ActionBinding(
        function: try #require(
            expression.definitions.first {
                $0.path == ExpressionActionApp.expressDeclaration.path
            }))
    let setter = ActionBinding(
        function: ExpressionActionApp.setExpressionDefinition(handler: { invocation in
            try await ExpressionActionApp(
                presentation: ClosureExpressionPort(onSet: { _, _ in await state.setExpression() })
            ).setExpression(invocation: invocation)
        }))
    let scheduler = ChannelScheduler(registry: try ActionRegistry(definitions: [definition, setter]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("expression"))
    let perform = ActionInvocation(
        source: .assistant, input: input,
        call: ActionCall(
            actionPath: .init(domain: "Expression", module: "", function: "express"),
            parameters: ["emotion": "smile"]))
    let set = ActionInvocation(
        source: .assistant, input: input,
        call: ActionCall(
            actionPath: .init(domain: "Expression", module: "", function: "setExpression"),
            parameters: ["emotion": "thinking"]))
    _ = try await scheduler.enqueue(invocation: perform)
    await entered.wait()
    _ = try await scheduler.enqueue(invocation: set)
    #expect(await state.effects == 0)
    await animation.release()
    await restoring.wait()
    #expect(await state.effects == 0)
    await restored.release()
    try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    #expect(await state.effects == 1)
    #expect(definition.kind == .finite && setter.kind == .state)
}

@Test(.actionCatalog) func finiteExpressionCancellationAwaitsCleanupAndPreservesCancellation() async throws {
    let cleanupEntered = ContractGate()
    let cleanupFinished = ContractGate()
    let state = ContractState()
    let invocation = ActionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("expression")),
        call: ActionCall(
            actionPath: .init(domain: "Expression", module: "", function: "express"),
            parameters: ["emotion": "smile"]))
    let task = Task {
        try await ExpressionActionApp(
            presentation: ClosureExpressionPort(
                onPresent: { _, _ in
                    throw CancellationError()
                },
                onRestore: { _ in
                    await cleanupEntered.release()
                    await cleanupFinished.wait()
                    await state.setExpression()
                })
        ).express(invocation: invocation)
    }
    await cleanupEntered.wait()
    #expect(await state.effects == 0)
    await cleanupFinished.release()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await state.effects == 1)
}

@Test(.actionCatalog) func expressionCleanupFailureRetainsBothErrors() async throws {
    let invocation = ActionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("expression")),
        call: ActionCall(
            actionPath: .init(domain: "Expression", module: "", function: "express"),
            parameters: ["emotion": "smile"]))
    do {
        try await ExpressionActionApp(
            presentation: ClosureExpressionPort(
                onPresent: { _, _ in
                    throw CancellationError()
                }, onRestore: { _ in throw UIActions.ExpressionError.rendererUnavailable })
        ).express(invocation: invocation)
        Issue.record("Expected cleanup failure")
    } catch let failure as UIActions.ExpressionCleanupFailure {
        #expect(failure.primary is CancellationError)
        #expect(failure.cleanup as? UIActions.ExpressionError == .rendererUnavailable)
    }
}

@Test(.actionCatalog, arguments: [false, true])
func actionStoredResultsRetainSubsequentHandlerFailure(_ reported: Bool) async throws {
    let invocation = contractInvocation()
    let definition = contractDefinition { invocation in
        try await invocation.results.record(ActionReport(entries: [.init(path: "first", status: .succeeded)]))
        if reported { throw ActionReportedError(.failure(.disconnected)) }
        throw HarnessError.notRunning
    }
    let executor = ActionExecutor(registry: try ActionRegistry(definitions: [definition]))
    let completion = try await executor.execute(invocation)
    guard case .report(let report) = completion else {
        Issue.record("Expected report")
        return
    }
    #expect(report.entries.count == 1)
    #expect(report.executionFailure == (reported ? .disconnected : .handlerFailed))
    #expect(report.status == .partialFailure)
}

@Test(.actionCatalog) func schedulerStoredReportDoesNotMaskCancellationOrHandlerFailure() async throws {
    let definition = contractDefinition { invocation in
        try await invocation.results.record(ActionReport(entries: [.init(path: "first", status: .succeeded)]))
        throw CancellationError()
    }
    let scheduler = ChannelScheduler(registry: try ActionRegistry(definitions: [definition]))
    let invocation = contractInvocation()
    try await scheduler.enqueue(invocation: invocation)
    try await scheduler.finish(scope: .input(invocation.context.inputID), source: AgentID(rawValue: "assistant"))
    let record = try #require(await scheduler.executionSnapshot().records.first)
    #expect(record.phase == .cancelled)
    guard case .report(let report)? = record.completion else {
        Issue.record("Expected report")
        return
    }
    #expect(report.entries.count == 1)
    #expect(report.executionFailure == .cancelled)
}

@Test(.actionCatalog) func actionDefinitionBudgetOverridesRuntimeDefault() async throws {
    let definition = ActionBinding(
        path: contractPath.executionIdentifier, displayName: "Timeout fixture",
        kind: .finite, completion: "Joined cleanup",
        dynamicTimeout: { _ in
            try ActionExecutionBudget(expected: .zero, timeout: .milliseconds(10))
        }, handler: { _ in try await Task.sleep(for: .seconds(60)) })
    let executor = ActionExecutor(registry: try ActionRegistry(definitions: [definition]))
    let completion = try await executor.execute(contractInvocation())
    guard case .report(let report) = completion else {
        Issue.record("Expected timeout report")
        return
    }
    #expect(report.executionFailure == .timedOut)
    #expect(report.failureDescription == "Action execution timed out")
}

@Test(.actionCatalog) func actionDeadlinePreservesChildCauseWithoutBorrowingItsRootMessage() async throws {
    let definition = ActionBinding(
        path: contractPath.executionIdentifier, displayName: "Timeout cause fixture",
        kind: .finite, completion: "Joined cleanup",
        dynamicTimeout: { _ in try ActionExecutionBudget(expected: .zero, timeout: .milliseconds(20)) },
        handler: { invocation in
            try await invocation.results.record(
                ActionReport(entries: [
                    .init(
                        path: "first", status: .failed, code: .handlerFailed,
                        details: ["failureDescription": "Earlier child failure"])
                ]))
            do { try await Task.sleep(for: .seconds(60)) } catch {
                throw ActionReportedError(
                    try ActionReport(entries: [
                        .init(
                            path: "cleanup", status: .cancelled, code: .cancelled,
                            details: ["failureDescription": "Cleanup cancellation"])
                    ]))
            }
        })
    let executor = ActionExecutor(registry: try ActionRegistry(definitions: [definition]))
    guard case .report(let report) = try await executor.execute(contractInvocation()) else {
        Issue.record("Expected timeout report")
        return
    }
    #expect(report.executionFailure == .timedOut)
    #expect(report.failureDescription == "Action execution timed out")
    #expect(report.entries.first?.details["failureDescription"] == "Earlier child failure")
    #expect(report.entries.first?.code == .handlerFailed)
}

@Test(.actionCatalog) func schedulerPreservesTerminalChildFailureInsteadOfEarlierSuccessfulReport() async throws {
    let definition = ActionBinding(
        path: contractPath.executionIdentifier, displayName: "Terminal fixture", kind: .finite,
        completion: "Terminal report",
        completing: { invocation in
            try await invocation.results.record(ActionReport(entries: [.init(path: "motor", status: .succeeded)]))
            return .report(
                try ActionReport(entries: [
                    .init(
                        path: "motor", status: .failed, code: .handlerFailed,
                        details: ["failureDescription": "Native write was not executed"])
                ]))
        })
    let scheduler = ChannelScheduler(registry: try ActionRegistry(definitions: [definition]))
    let invocation = contractInvocation()
    try await scheduler.enqueue(invocation: invocation)
    try await scheduler.finish(scope: .input(invocation.context.inputID), source: AgentID(rawValue: "assistant"))
    let record = try #require(await scheduler.executionSnapshot().records.first)
    #expect(record.phase == .failed)
    #expect(record.failureDescription == "Native write was not executed")
    guard case .report(let report)? = record.completion else {
        Issue.record("Expected terminal report")
        return
    }
    #expect(report.entries.first?.status == .failed)
}

@Test(.actionCatalog) func schedulerPreservesOriginalTerminalErrorDescriptionAfterStoredChildReport() async throws {
    struct WriteFailure: LocalizedError { var errorDescription: String? { "Native fixture write failed" } }
    let definition = contractDefinition { invocation in
        try await invocation.results.record(ActionReport(entries: [.init(path: "first", status: .succeeded)]))
        throw WriteFailure()
    }
    let scheduler = ChannelScheduler(registry: try ActionRegistry(definitions: [definition]))
    let invocation = contractInvocation()
    try await scheduler.enqueue(invocation: invocation)
    try await scheduler.finish(scope: .input(invocation.context.inputID), source: AgentID(rawValue: "assistant"))
    let record = try #require(await scheduler.executionSnapshot().records.first)
    #expect(record.phase == .failed)
    #expect(record.failureDescription == "Native fixture write failed")
    guard case .report(let report)? = record.completion else {
        Issue.record("Expected terminal report")
        return
    }
    #expect(report.executionFailure == .handlerFailed)
    #expect(report.failureDescription == "Native fixture write failed")
}

@Test(.actionCatalog) func closedEyeExpressionUsesRealFiniteAndPersistentActions() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("close eyes"))
    func invocation(_ function: String, emotion: String = "closed") -> ActionInvocation {
        .init(
            source: .assistant, input: input,
            call: .init(
                actionPath: .init(domain: "Expression", module: "", function: function),
                parameters: ["emotion": emotion]))
    }
    let state = ContractState()
    try await ExpressionActionApp(
        presentation: ClosureExpressionPort(
            onPresent: { emotion, _ in
                #expect(emotion == .closed)
                await state.setExpression()
            }, onRestore: { _ in await state.setExpression() })
    ).express(invocation: invocation("express"))
    #expect(await state.effects == 2)
    try await ExpressionActionApp(
        presentation: ClosureExpressionPort(onSet: { emotion, _ in
            #expect(emotion == .closed)
            await state.setExpression()
        })
    ).setExpression(invocation: invocation("setExpression"))
    #expect(await state.effects == 3)
    #expect(ExpressionActionApp.expressDeclaration.parameters.first?.constraints.contains("closed") == true)
    #expect(ExpressionActionApp.setExpressionDeclaration.parameters.first?.constraints.contains("closed") == true)
    for emotion in ["clear", "shut"] {
        await #expect(throws: UIActions.ExpressionError.invalidEmotion) {
            try await ExpressionActionApp(
                presentation: ClosureExpressionPort(
                    onPresent: { _, _ in Issue.record("Invalid emotion reached renderer") }, onRestore: { _ in })
            ).express(invocation: invocation("express", emotion: emotion))
        }
    }
}

@Test(.actionCatalog) func deviceControlDeclarationSeparatesConnectionsFromArmAndPageOperations() throws {
    let connection = try #require(SettingsBluetooth.controlDeclaration.parameters.first { $0.name == "operation" })
    let manual = try #require(NexArmActionApp.controlDeclaration.parameters.first { $0.name == "operation" })
    for op in ["scan", "stopScan", "disconnect", "forget"] {
        #expect(connection.values.contains(op))
    }
    for op in ["refresh", "preset", "motorVelocity", "openPage", "closePage", "openSystemSettings"] {
        #expect(!connection.values.contains(op))
    }
    #expect(manual.values.contains("stopMotorControl"))
    #expect(!manual.values.contains("openPage"))
}

@Test func actionContractDoesNotImposeASourceParameterByteLimit() throws {
    let path = ActionIdentifier(domain: "Fixture", module: "Control", function: "perform")
    let definition = ActionFunction(
        path: path, displayName: "Patch", kind: .finite, completion: "Saved", handler: { _ in })
    try definition.validateInput(
        FunctionRequest(
            actionPath: path, parameters: ["newText": String(repeating: "source", count: 20000)]))
}

@Test func functionValueCompletionDoesNotImposeAnObservationByteLimit() throws {
    let value = String(repeating: "result", count: 20000)
    try FunctionExecutor.validate(completion: .value(value), kind: .finite)
}

@Test func expressionNodePairedHandlersRestoreNearestAncestorAndReleaseTheirValues() async throws {
    let effects = ContractState()
    let node = ExpressionActionApp(
        presentation: ClosureExpressionPort(
            onPresent: { _, _ in await effects.setExpression() },
            onRestore: { _ in await effects.setExpression() }))
    let function = try #require(node.definitions.first { $0.path == ExpressionActionApp.expressDeclaration.path })
    func input(_ emotion: String) -> FunctionInvocation {
        .init(
            call: .init(actionPath: function.path, parameters: ["emotion": emotion]),
            context: .init(source: "fixture", sessionID: "expression-tree", inputID: "nested"),
            executionID: UUID().uuidString, results: ActionReportStore())
    }
    try await ActionTagRuntime.$current.withValue(.init(boundary: .start, owner: "outer")) {
        _ = try await function.handler(input("smile"))
        #expect(node.heldExpression == .smile)
    }
    try await ActionTagRuntime.$current.withValue(.init(boundary: .start, owner: "inner", ancestors: ["outer"])) {
        _ = try await function.handler(input("happy"))
        #expect(node.heldExpression == .happy)
    }
    try await ActionTagRuntime.$current.withValue(.init(boundary: .end, owner: "inner", ancestors: ["outer"])) {
        // End uses the captured opening identity; it needs no emotion parameter.
        _ = try await function.handler(input("unused"))
        #expect(node.heldExpression == .smile)
    }
    try await ActionTagRuntime.$current.withValue(.init(boundary: .end, owner: "outer")) {
        _ = try await function.handler(input("unused"))
        #expect(node.heldExpression == nil)
    }
    #expect(await effects.effects == 4)
}

@Test func failedExpressionOpeningReleasesItsOwnerBeforeRetry() async throws {
    let node = ExpressionActionApp(
        presentation: ClosureExpressionPort(
            onPresent: { _, _ in throw UIActions.ExpressionError.rendererUnavailable }, onRestore: { _ in }))
    let function = try #require(node.definitions.first { $0.path == ExpressionActionApp.expressDeclaration.path })
    let invocation = FunctionInvocation(
        call: .init(actionPath: function.path, parameters: ["emotion": "smile"]),
        context: .init(source: "fixture", sessionID: "expression-tree", inputID: "retry"),
        executionID: "retry", results: ActionReportStore())
    try await ActionTagRuntime.$current.withValue(.init(boundary: .start, owner: "same-owner")) {
        for _ in 0..<2 {
            await #expect(throws: UIActions.ExpressionError.rendererUnavailable) {
                _ = try await function.handler(invocation)
            }
            #expect(node.heldExpression == nil)
        }
    }
}
