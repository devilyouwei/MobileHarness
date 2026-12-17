import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import StorageCore
import Synchronization
import Testing

@testable import Actions
@testable import Agents

private actor ActionTestGate {
    private(set) var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private actor ActionTestLog {
    private(set) var values: [String] = []
    func append(_ value: String) { values.append(value) }
}

private let actionTestAgent = AgentID.assistant
private let sayPath = ActionIdentifier(domain: "Speech", module: "Playback", function: "speak")
private let printPath = ActionIdentifier(domain: "Avatar", module: "", function: "print")

private func actionInvocation(
    _ text: String, input: AgentInput, source: AgentID = actionTestAgent, path: ActionIdentifier = sayPath
) -> FunctionInvocation {
    let token = ActionCall(actionPath: path, parameters: ["text": text])
    return FunctionInvocation(source: source, input: input, call: token)
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func captionsFinishInOrderWhileAnExpressionIsRunning() async throws {
    let catalog = try fixtureAssistantRegistry()
    let smile = try catalog.resolveAction("Expression.express", parameters: ["emotion": "smile"])
    let begin = ActionCall(Avatar.beginReplyTurn())
    let printText = ActionCall(Avatar.print(text: "hello"))
    try #require(
        smile.actionPath.nodePath == "Expression" && begin.actionPath.nodePath == "Avatar"
            && printText.actionPath.nodePath == begin.actionPath.nodePath)
    #expect(
        try catalog.resolveAction("Expression.setExpression", parameters: ["emotion": "clear"]).actionPath.nodePath
            == smile.actionPath.nodePath
    )
    let started = ActionTestGate()
    let release = ActionTestGate()
    let printed = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            smile.actionPath: { _ in
                await log.append("expression started")
                await started.open()
                await release.wait()
                await log.append("expression finished")
            },
            begin.actionPath: { _ in await log.append("begin caption") },
            printText.actionPath: { _ in
                await log.append("print caption")
                await printed.open()
            },
        ]))
    let input = AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("hello"))
    try await scheduler.enqueue(invocation: FunctionInvocation(source: .assistant, input: input, call: smile))
    await started.wait()
    for call in [begin, printText] {
        try await scheduler.enqueue(invocation: FunctionInvocation(source: .assistant, input: input, call: call))
    }
    await printed.wait()
    #expect(await log.values == ["expression started", "begin caption", "print caption"])
    await release.open()
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
}

@Test(.actionCatalog) func actionsSerializeEachChannelAndAllowIndependentChannelsToProgress() async throws {
    let firstStarted = ActionTestGate()
    let releaseSpeech = ActionTestGate()
    let displayFinished = ActionTestGate()
    let log = ActionTestLog()
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let text = invocation.call.parameters["text"] ?? ""
                await log.append("\(text):start")
                if text == "first" {
                    await firstStarted.open()
                    await releaseSpeech.wait()
                }
                await log.append("\(text):end")
            },
            printPath: { _ in
                await log.append("print")
                await displayFinished.open()
            },
        ]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("question"))
    try await executor.enqueue(invocation: actionInvocation("first", input: input))
    await firstStarted.wait()
    try await executor.enqueue(invocation: actionInvocation("second", input: input))
    try await executor.enqueue(invocation: actionInvocation("first", input: input, path: printPath))
    await displayFinished.wait()
    #expect(await log.values == ["first:start", "print"])
    let finishing = Task { try await executor.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant")) }
    await releaseSpeech.open()
    try await finishing.value
    #expect(await log.values == ["first:start", "print", "first:end", "second:start", "second:end"])
}

@Test(.actionCatalog) func actionAdmissionBoundsIncludeRunningWorkAndRetainedScopes() async throws {
    let gate = ActionTestGate()
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [sayPath: { _ in await gate.wait() }, printPath: { _ in }]),
        capacityPerChannel: 1, maximumTrackedScopes: 1)
    let first = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("first"))
    let second = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("second"))
    try await executor.enqueue(invocation: actionInvocation("one", input: first))
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("Speech.Playback")) {
        try await executor.enqueue(invocation: actionInvocation("two", input: first))
    }
    await #expect(throws: ActionSchedulingError.inputCapacityExceeded) {
        try await executor.enqueue(invocation: actionInvocation("two", input: second, path: printPath))
    }
    await gate.open()
    try await executor.finish(scope: .input(first.id), source: AgentID(rawValue: "assistant"))
    try await executor.enqueue(invocation: actionInvocation("two", input: second, path: printPath))
    try await executor.finish(scope: .input(second.id), source: AgentID(rawValue: "assistant"))
    await #expect(
        throws: ActionExecutionError.missingHandler(
            ActionIdentifier(domain: "Device", module: "Control", function: "move"))
    ) {
        try await executor.enqueue(
            invocation: actionInvocation(
                "three", input: second, path: ActionIdentifier(domain: "Device", module: "Control", function: "move")))
    }
}

@Test(.actionCatalog) func actionSchedulingSeparatesRoundAndInputWithTheSameID() async throws {
    let gate = ActionTestGate()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [sayPath: { _ in await gate.wait() }]),
        maximumTrackedScopes: 1)
    let input = AgentInput(id: "shared", sessionID: "session", payload: .text("fixture"))
    let call = ActionCall(actionPath: sayPath, parameters: ["text": "fixture"])
    let round = try ScheduledAction(
        envelope: OutputEnvelope(
            source: .assistant, context: input.context, output: .actionCall(call), roundID: input.id))
    let independentInput = try ScheduledAction(
        envelope: OutputEnvelope(
            source: .assistant, context: input.context, output: .actionCall(call), callID: input.id))

    #expect(round.envelope.batchID == ExecutionScope.batchID(forRound: input.id))
    #expect(independentInput.envelope.batchID == nil)
    #expect(independentInput.envelope.callID == input.id)
    _ = try await scheduler.enqueueFixture(invocation: round)
    await #expect(throws: ActionSchedulingError.inputCapacityExceeded) {
        _ = try await scheduler.enqueueFixture(invocation: independentInput)
    }
    await gate.open()
    try await scheduler.finish(scope: round.envelope.schedulingScope, source: .assistant)
    _ = try await scheduler.enqueueFixture(invocation: independentInput)
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
}

private enum ActionTestFailure: Error, Equatable { case playback }

@Test(.actionCatalog) func duplicateActionFinishWaiterIsRejectedAndOriginalWaiterCompletes() async throws {
    let gate = ActionTestGate()
    let executor = ChannelScheduler(registry: try testActionRegistry(handlers: [sayPath: { _ in await gate.wait() }]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("first"))
    try await executor.enqueue(invocation: actionInvocation("first", input: input))
    await withTaskGroup(of: String.self) { group in
        for _ in 0..<2 {
            group.addTask {
                do {
                    try await executor.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
                    return "completed"
                } catch ActionSchedulingError.duplicateFinish {
                    return "duplicate"
                } catch {
                    return "unexpected error: \(error)"
                }
            }
        }
        #expect(await group.next() == "duplicate")
        await gate.open()
        #expect(await group.next() == "completed")
    }
}

@Test(.actionCatalog) func actionFailureRecordsErrorAndRunsFollowingActions() async throws {
    let started = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let text = invocation.call.parameters["text"] ?? ""
                await log.append(text)
                if text == "fail" {
                    await started.open()
                    await release.wait()
                    throw ActionTestFailure.playback
                }
            }
        ]))
    let failedInput = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("first"))
    let otherInput = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("second"))
    try await executor.enqueue(invocation: actionInvocation("fail", input: failedInput))
    await started.wait()
    try await executor.enqueue(invocation: actionInvocation("must not run", input: failedInput))
    try await executor.enqueue(invocation: actionInvocation("other input", input: otherInput))
    await release.open()
    try await executor.finish(scope: .input(failedInput.id), source: AgentID(rawValue: "assistant"))
    try await executor.finish(scope: .input(otherInput.id), source: AgentID(rawValue: "assistant"))
    let values = await log.values
    #expect(values.count == 3 && Set(values) == ["fail", "must not run", "other input"])
    #expect(values.first == "fail")
}

@Test(.actionCatalog) func cancellingFinishWaitsForHandlerCleanupAndSuppressesQueuedActions() async throws {
    let started = ActionTestGate()
    let sawCancellation = ActionTestGate()
    let releaseCleanup = ActionTestGate()
    let log = ActionTestLog()
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let text = invocation.call.parameters["text"] ?? ""
                await log.append("\(text):start")
                if text == "old" {
                    await started.open()
                    await withTaskCancellationHandler {
                        await releaseCleanup.wait()
                    } onCancel: {
                        Task { await sawCancellation.open() }
                    }
                }
                await log.append("\(text):end")
            }
        ]), capacityPerChannel: 2)
    let old = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("old"))
    let next = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("new"))
    try await executor.enqueue(invocation: actionInvocation("old", input: old))
    await started.wait()
    let discardedID = try await executor.enqueue(invocation: actionInvocation("discard", input: old))
    let finishing = Task {
        do {
            try await executor.finish(scope: .input(old.id), source: AgentID(rawValue: "assistant"))
        } catch {
            await log.append("finish:returned")
            throw error
        }
        await log.append("finish:returned")
    }
    finishing.cancel()
    await sawCancellation.wait()
    let before = await log.values
    #expect(!before.contains("old:end") && !before.contains("finish:returned") && !before.contains("discard:start"))
    try await executor.enqueue(invocation: actionInvocation("new", input: next, source: .writer))
    let afterAdmission = await log.values
    #expect(afterAdmission == ["old:start"])
    await releaseCleanup.open()
    await #expect(throws: CancellationError.self) { try await finishing.value }
    try await executor.finish(scope: .input(next.id), source: .writer)
    let discarded = await executor.diagnosticSnapshot().records.filter { $0.executionID == discardedID }
    #expect(discarded.map(\.phase) == [.admitted, .cancelled])
    #expect(discarded.last?.effect == .notStarted)
    let values = await log.values
    #expect(Set(values) == ["old:start", "old:end", "new:start", "new:end", "finish:returned"])
    let oldEnd = try #require(values.firstIndex(of: "old:end"))
    let finish = try #require(values.firstIndex(of: "finish:returned"))
    #expect(oldEnd < finish)
    #expect(try oldEnd < #require(values.firstIndex(of: "new:start")))
    #expect(try #require(values.firstIndex(of: "new:start")) < #require(values.firstIndex(of: "new:end")))
}

@Test(.actionCatalog) func sessionCancellationCleansAllChannelLanesAndAllowsNextSession() async throws {
    let release = ActionTestGate()
    let speechStarted = ActionTestGate()
    let displayStarted = ActionTestGate()
    let speechCancelled = ActionTestGate()
    let displayCancelled = ActionTestGate()
    let log = ActionTestLog()
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { _ in
                await speechStarted.open()
                await withTaskCancellationHandler {
                    await release.wait()
                } onCancel: {
                    Task { await speechCancelled.open() }
                }
                try Task.checkCancellation()
                await log.append("speech")
            },
            printPath: { _ in
                await displayStarted.open()
                await withTaskCancellationHandler {
                    await release.wait()
                } onCancel: {
                    Task { await displayCancelled.open() }
                }
                try Task.checkCancellation()
                await log.append("display")
            },
        ]))
    let first = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("first"))
    let second = AgentInput(id: UUID().uuidString, sessionID: first.sessionID, payload: .text("second"))
    try await executor.enqueue(invocation: actionInvocation("first", input: first))
    try await executor.enqueue(invocation: actionInvocation("second", input: second, path: printPath))
    await speechStarted.wait()
    await displayStarted.wait()
    let cancellation = Task { await executor.cancel(sessionID: first.sessionID) }
    // A second cancellation waits on the same completion tasks instead of registering unbounded waiters.
    let alsoCancel = Task { await executor.cancel(scope: .input(first.id), source: AgentID(rawValue: "assistant")) }
    await speechCancelled.wait()
    await displayCancelled.wait()
    await release.open()
    await cancellation.value
    await alsoCancel.value
    let next = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("next"))
    try await executor.enqueue(invocation: actionInvocation("next", input: next, path: printPath))
    try await executor.finish(scope: .input(next.id), source: AgentID(rawValue: "assistant"))
    #expect(await log.values == ["display"])
    await executor.shutdown()
    await #expect(throws: ActionSchedulingError.shutdown) {
        try await executor.enqueue(invocation: actionInvocation("stop", input: next))
    }
}

@Test(.actionCatalog) func sharedInputFinishDoesNotSealAnotherAgentsActions() async throws {
    let release = ActionTestGate()
    let started = ActionTestGate()
    let log = ActionTestLog()
    let secondAgent = AgentID(rawValue: "second")
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            printPath: { _ in await log.append("first agent") },
            sayPath: { invocation in
                await started.open()
                await release.wait()
                await log.append(invocation.call.parameters["text"] ?? "")
            },
        ]), fixedHostSources: ["assistant", "second"])
    let shared = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fan out"))
    try await executor.enqueue(invocation: actionInvocation("first", input: shared, path: printPath))
    try await executor.enqueue(invocation: actionInvocation("second:one", input: shared, source: secondAgent))
    await started.wait()
    // This must finish while the other agent's handler is still blocked.
    try await executor.finish(scope: .input(shared.id), source: AgentID(rawValue: "assistant"))
    try await executor.enqueue(invocation: actionInvocation("second:two", input: shared, source: secondAgent))
    await release.open()
    try await executor.finish(scope: .input(shared.id), source: secondAgent)
    #expect(await log.values == ["first agent", "second:one", "second:two"])
}

@Test(.actionCatalog) func sharedInputFailureDoesNotCancelEitherAgent() async throws {
    let started = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let secondAgent = AgentID(rawValue: "second")
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let text = invocation.call.parameters["text"] ?? ""
                await log.append(text)
                if text == "fail" {
                    await started.open()
                    await release.wait()
                    throw ActionTestFailure.playback
                }
            }
        ]), fixedHostSources: ["assistant", "second"])
    let shared = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fan out"))
    try await executor.enqueue(invocation: actionInvocation("fail", input: shared))
    await started.wait()
    try await executor.enqueue(invocation: actionInvocation("must not run", input: shared))
    try await executor.enqueue(invocation: actionInvocation("other agent", input: shared, source: secondAgent))
    await release.open()
    try await executor.finish(scope: .input(shared.id), source: AgentID(rawValue: "assistant"))
    try await executor.finish(scope: .input(shared.id), source: secondAgent)
    let values = await log.values
    #expect(values.count == 3 && Set(values) == ["fail", "must not run", "other agent"])
    #expect(values.first == "fail")
}

@Test(.actionCatalog) func channelCountBoundRejectsNewLaneWithoutDroppingExistingWork() async throws {
    let release = ActionTestGate()
    let executor = ChannelScheduler(
        registry: try testActionRegistry(handlers: [sayPath: { _ in await release.wait() }, printPath: { _ in }]),
        maximumChannels: 2)  // Speech and Speech.Playback occupy two prefix nodes.
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("test"))
    try await executor.enqueue(invocation: actionInvocation("one", input: input))
    await #expect(throws: ActionSchedulingError.channelCountExceeded) {
        try await executor.enqueue(invocation: actionInvocation("two", input: input, path: printPath))
    }
    await release.open()
    try await executor.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    try await executor.enqueue(invocation: actionInvocation("three", input: input, path: printPath))
    try await executor.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func assistantSameChannelAcrossInputsWaitsForEarlierExecution()
    async throws
{
    let started = ActionTestGate()
    let release = ActionTestGate()
    let secondFinished = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let text = invocation.call.parameters["text"] ?? ""
                await log.append(text)
                if text == "first" {
                    await started.open()
                    await release.wait()
                } else {
                    await secondFinished.open()
                }
            }
        ]))
    let session = UUID().uuidString
    let first = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("first"))
    let second = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("second"))
    try await scheduler.enqueue(invocation: actionInvocation("first", input: first))
    await started.wait()
    try await scheduler.enqueue(invocation: actionInvocation("second", input: second))
    #expect(await log.values == ["first"])
    await release.open()
    await secondFinished.wait()
    try await scheduler.finish(scope: .input(first.id), source: .assistant)
    try await scheduler.finish(scope: .input(second.id), source: .assistant)
    #expect(await log.values == ["first", "second"])
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: [false, true])
func resourceConflictFailsWithoutWaitingAndAdvancesItsChannel(sharedWriterGroup: Bool) async throws {
    let started = ActionTestGate()
    let release = ActionTestGate()
    let followingFinished = ActionTestGate()
    let log = ActionTestLog()
    let firstResource = ResourceID(rawValue: "fixture.first")
    let secondResource = sharedWriterGroup ? ResourceID(rawValue: "fixture.second") : firstResource
    let resourceIDs: Set<ResourceID> = [firstResource, secondResource]
    let coordinator = try ResourceCoordinator(
        definitions: resourceIDs.map {
            ResourceDefinition(
                id: $0, allowedOwners: [.assistant],
                executionGroup: sharedWriterGroup ? ResourceID(rawValue: "fixture.writer") : nil
            ) {}
        })
    let firstPath = ActionIdentifier(domain: "Fixture", module: "First", function: "first")
    let secondPath = ActionIdentifier(domain: "Fixture", module: "Work", function: "second")
    let followingPath = ActionIdentifier(domain: "Fixture", module: "Work", function: "following")
    let registry = try ScheduledFixture(definitions: [
        ActionBinding(
            path: firstPath, displayName: "First", kind: .finite, completion: "Joined", resources: [firstResource]
        ) { _ async throws -> Void in
            await log.append("first:start")
            await started.open()
            await release.wait()
            await log.append("first:end")
        },
        ActionBinding(
            path: secondPath, displayName: "Second", kind: .finite, completion: "Joined", resources: [secondResource]
        ) { _ async throws -> Void in
            await log.append("conflicting handler must not run")
        },
        ActionBinding(path: followingPath, displayName: "Following", kind: .finite, completion: "Joined") {
            _ async throws -> Void in
            await log.append("following")
            await followingFinished.open()
        },
    ])
    let scheduler = ChannelScheduler(registry: registry, resources: coordinator)
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("resource conflict"))
    try await scheduler.enqueue(invocation: actionInvocation("first", input: input, path: firstPath))
    await started.wait()
    try await scheduler.enqueue(invocation: actionInvocation("second", input: input, path: secondPath))
    try await scheduler.enqueue(
        invocation: actionInvocation("following", input: input, path: followingPath))
    await followingFinished.wait()
    #expect(await log.values == ["first:start", "following"])
    let snapshot = await scheduler.executionSnapshot()
    let failed = try #require(snapshot.records.first { $0.path == secondPath })
    #expect(failed.phase == .failed && failed.failure == .resourceUnavailable)
    #expect(failed.failureDescription?.contains("busy") == true)
    #expect(await coordinator.snapshot()[firstResource] != .unlocked)
    await release.open()
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
    #expect(await log.values == ["first:start", "following", "first:end"])
    #expect(await coordinator.snapshot()[firstResource] == .unlocked)
}

extension ChannelScheduler {
    fileprivate func enqueueWait(
        _ phase: CallScope? = nil, time: String? = nil, envelope: ExecutionEnvelope, owner: ExecutionOwner? = nil
    )
        async throws
    {
        let invocation = try ScheduledAction(
            envelope: envelope,
            call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: time.map { ["time": $0] } ?? [:]),
            owner: owner, scope: phase)
        try await enqueueFixture(invocation: invocation)
    }
}

private func timedScheduler(
    _ actions: [ActionBinding], sleep: @escaping @Sendable (Duration) async throws -> Void
) -> ChannelScheduler {
    let node = SystemActions(sleep: sleep)
    let functions = node.nodeFunctions.filter { $0.path == SystemActions.waitDeclaration.path }
    return ChannelScheduler(
        fixedHostSources: ["assistant", "writer", "fixture"],
        executor: fixtureExecutionPort(actions: actions + functions.map { ActionBinding(function: $0) }))
}

private func boundary(_ input: AgentInput) -> ExecutionEnvelope {
    OutputEnvelope(
        source: .assistant, context: input.context, output: .control("scheduler.fixture"), taskScope: input.taskScope
    ).schedulingEnvelope
}

@Test(.actionCatalog) func waitGroupsJoinBeforeAndAfterWithoutBlockingIndependentTasks() async throws {
    let beforeStarted = ActionTestGate()
    let releaseBefore = ActionTestGate()
    let insideStarted = ActionTestGate()
    let releaseInside = ActionTestGate()
    let displayStarted = ActionTestGate()
    let releaseDisplay = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let value = invocation.call.parameters["text"]!
                await log.append(value + ":start")
                if value == "before" {
                    await beforeStarted.open()
                    await releaseBefore.wait()
                }
                if value == "inside" {
                    await insideStarted.open()
                    await releaseInside.wait()
                }
                await log.append(value + ":end")
            },
            printPath: { invocation in
                let value = invocation.call.parameters["text"]!
                await log.append(value + ":start")
                if value == "display" {
                    await displayStarted.open()
                    await releaseDisplay.wait()
                }
                await log.append(value + ":end")
            },
        ]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("wait"))
    let other = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("independent"))
    try await scheduler.enqueue(invocation: actionInvocation("before", input: input))
    await beforeStarted.wait()
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("inside", input: input))
    try await scheduler.enqueue(invocation: actionInvocation("display", input: input, path: printPath))
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("after", input: input, path: printPath))
    // Writer releases to UI while the Assistant opening is waiting for "before".
    try await scheduler.enqueue(
        invocation: actionInvocation("later", input: other, source: .writer, path: printPath))
    try await scheduler.finish(scope: .input(other.id), source: .writer)
    #expect(await log.values == ["before:start", "later:start", "later:end"])
    await releaseBefore.open()
    await insideStarted.wait()
    await displayStarted.wait()
    #expect(!(await log.values).contains("after:start"))
    await releaseInside.open()
    await releaseDisplay.open()
    try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    let values = await log.values
    #expect(try #require(values.firstIndex(of: "later:end")) < #require(values.firstIndex(of: "display:start")))
    #expect(values.firstIndex(of: "after:start")! > values.firstIndex(of: "inside:end")!)
    #expect(values.firstIndex(of: "after:start")! > values.firstIndex(of: "display:end")!)
}

@Test(.actionCatalog) func nestedWaitIsStreamingButUnclosedGroupCannotReleaseParentContinuation() async throws {
    let ran = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                let value = invocation.call.parameters["text"]!
                await log.append(value)
                if value == "B" {
                    await ran.open()
                    await release.wait()
                }
            }
        ]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("nested"))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("A", input: input))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("B", input: input))
    await ran.wait()  // Executes even before the inner group has closed.
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("C", input: input))
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("D", input: input))
    #expect(await log.values == ["A", "B"])
    await release.open()
    try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    #expect(await log.values == ["A", "B", "C", "D"])
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func spokenWaitBurstQueuesBehindSlowPlayback() async throws {
    let gate = ActionTestGate()
    let log = ActionTestLog()
    let expression = ActionIdentifier(domain: "Expression", module: "", function: "express")
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { _ in
                await gate.wait()
                await log.append("spoken")
            },
            printPath: { _ in },
            expression: { _ in await log.append("expression") },
        ]))
    let input = AgentInput(id: "burst", sessionID: "session", payload: .text("count"))
    for index in 0..<60 {
        try await scheduler.enqueueWait(.start, envelope: boundary(input))
        for path in [sayPath, printPath] {
            try await scheduler.enqueue(invocation: actionInvocation(String(index), input: input, path: path))
        }
        try await scheduler.enqueueWait(.end, envelope: boundary(input))
        try await scheduler.enqueue(invocation: actionInvocation("smile", input: input, path: expression))
    }
    #expect(await log.values.isEmpty)
    await gate.open()
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
    #expect(await log.values == Array(repeating: ["spoken", "expression"], count: 60).flatMap { $0 })
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func fullBusinessChannelWakesOrCancelsRoundAdmission() async throws {
    let release = ActionTestGate()
    let registry = try testActionRegistry(handlers: [sayPath: { _ in await release.wait() }])
    let engine = try ActionExecutionCoordinator(
        executor: fixtureExecutionPort(actions: registry.bindings), resources: [])
    engine.open()
    let owners = OwnerRegistry()
    let shell = ActionShell(engine: engine, revision: UUID(), owners: owners)
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "worker", sessionID: "session")
    let channel = try await shell.register(credential: owners.issue(for: owner))
    let first = try await channel.start(roundID: "full")
    let next = try await channel.start(roundID: "next")
    @Sendable func push(_ round: Round) async throws {
        let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: round.inputID)
        try await round.push(
            ScheduledAction(
                envelope: .init(schedulingScope: .batch(round.batchID), callID: UUID().uuidString, context: context),
                call: .init(actionPath: sayPath, parameters: ["text": "test"]), owner: owner))
    }
    for _ in 0..<ExecutionLimits.businessChannelCapacity { try await push(first) }
    let blockedAt = ContinuousClock.now
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("Speech.Playback")) {
        try await push(next)
    }
    #expect(blockedAt.duration(to: .now) >= .seconds(5))
    for cancel in [true, false] {
        let task = Task { try await push(next) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while try await engine.scheduler.stateSnapshot().runtime["capacityWaiters"] != .count(1),
            ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(try await engine.scheduler.stateSnapshot().runtime["capacityWaiters"] == .count(1))
        if cancel {
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        } else {
            await release.open()
            try await task.value
        }
        #expect(try await engine.scheduler.stateSnapshot().runtime["capacityWaiters"] == .count(0))
    }
    try await first.end().wait()
    let results = try await next.end().results()
    #expect(results.executions.count == 1)
    try await engine.shutdown()
}

@Test(.actionCatalog) func malformedSchedulesAndGroupCapacityFailAndCleanup() async throws {
    let scheduler = ChannelScheduler(registry: try testActionRegistry(handlers: [:]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("limits"))
    await #expect(throws: ActionSchedulingError.invalidSchedule) {
        try await scheduler.enqueueWait(.end, envelope: boundary(input))
    }
    for _ in 0..<ActionCallLimits.pairedGroupsPerScope {
        try await scheduler.enqueueWait(.start, envelope: boundary(input))
        try await scheduler.enqueueWait(.end, envelope: boundary(input))
    }
    await #expect(throws: ActionSchedulingError.groupLimitExceeded) {
        try await scheduler.enqueueWait(.start, envelope: boundary(input))
    }
    try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    await #expect(throws: ActionSchedulingError.invalidSchedule) {
        try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    }
    for _ in 0..<8 { try await scheduler.enqueueWait(.start, envelope: boundary(input)) }
    await #expect(throws: ActionSchedulingError.groupLimitExceeded) {
        try await scheduler.enqueueWait(.start, envelope: boundary(input))
    }
    await scheduler.cancel(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
}

@Test(.actionCatalog) func waitFailureReleasesDormantGroupsAndAllowsLateAdmission() async throws {
    let started = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                if invocation.call.parameters["text"] == "probe" { return }
                await started.open()
                await release.wait()
                throw ActionTestFailure.playback
            },
            printPath: { _ in await log.append("unexpected") },
        ]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("failure"))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("fail", input: input))
    await started.wait()
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("dormant", input: input, path: printPath))
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    await release.open()
    // An independent task can finish; late same-task work still follows the wait tree.
    let probe = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("probe"))
    try await scheduler.enqueue(invocation: actionInvocation("probe", input: probe))
    try await scheduler.finish(scope: .input(probe.id), source: AgentID(rawValue: "assistant"))
    try await scheduler.enqueue(invocation: actionInvocation("late", input: input, path: printPath))
    try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
    #expect(await log.values == ["unexpected", "unexpected"])
}

@Test(.actionCatalog) func nestedWaitCancellationJoinsRunningCleanupAndDropsFuturePhases() async throws {
    let started = ActionTestGate()
    let cancelling = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { _ in
                await started.open()
                await withTaskCancellationHandler {
                    await release.wait()
                } onCancel: {
                    Task { await cancelling.open() }
                }
                await log.append("cleaned")
            },
            printPath: { invocation in await log.append(invocation.call.parameters["text"]!) },
        ]))
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("cancel"))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueueWait(.start, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("active", input: input))
    await started.wait()
    try await scheduler.enqueueWait(.end, envelope: boundary(input))
    try await scheduler.enqueue(invocation: actionInvocation("must not run", input: input, path: printPath))
    let cancellation = Task {
        await scheduler.cancel(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
        await log.append("cancel returned")
    }
    await cancelling.wait()
    #expect(await log.values.isEmpty)
    let other = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("other"))
    try await scheduler.enqueue(invocation: actionInvocation("other", input: other, path: printPath))
    try await scheduler.finish(scope: .input(other.id), source: AgentID(rawValue: "assistant"))
    #expect(await log.values == ["other"])
    await release.open()
    await cancellation.value
    #expect(await log.values == ["other", "cleaned", "cancel returned"])
}

@Test(.actionCatalog) func dormantActionsCountTowardGlobalChannelAndScopeBounds() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("bounds"))
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [sayPath: { _ in }]),
        capacityPerChannel: ActionCallLimits.callsPerScope + 1)
    for _ in 0..<ActionCallLimits.callsPerScope {
        try await scheduler.enqueue(invocation: actionInvocation("text", input: input))
    }
    await #expect(throws: ActionSchedulingError.scopeActionLimitExceeded) {
        try await scheduler.enqueue(invocation: actionInvocation("excess", input: input))
    }
    try await scheduler.finish(scope: .input(input.id), source: AgentID(rawValue: "assistant"))

    let release = ActionTestGate()
    let bounded = ChannelScheduler(
        registry: try testActionRegistry(handlers: [sayPath: { _ in await release.wait() }, printPath: { _ in }]),
        capacityPerChannel: 1)
    try await bounded.enqueue(invocation: actionInvocation("before", input: input))
    try await bounded.enqueueWait(.start, envelope: boundary(input))
    // The opening remains queued at the root until the forwarded speech finishes.
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("assistant")) {
        try await bounded.enqueue(invocation: actionInvocation("dormant", input: input, path: printPath))
    }
    // A different root still shares the occupied business destination.
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("Speech.Playback")) {
        try await bounded.enqueue(invocation: actionInvocation("overflow", input: input, source: .writer))
    }
    await release.open()
    await bounded.cancel(scope: .input(input.id), source: AgentID(rawValue: "assistant"))
}

@Test(.actionCatalog) func schedulingCompletionRequiresTheActualCustomAgentSource() async throws {
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [printPath: { _ in await log.append("custom") }]),
        fixedHostSources: ["customAgent"])
    let source = AgentID(rawValue: "customAgent")
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("test"))
    try await scheduler.enqueue(
        invocation: actionInvocation("test", input: input, source: source, path: printPath))
    try await scheduler.finish(scope: .input(input.id), source: source)
    #expect(await log.values == ["custom"])
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func sameChannelSerializesActionsAcrossOwnersSessionsAndRounds()
    async throws
{
    let started = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            sayPath: { invocation in
                await log.append("\(invocation.context.source):start")
                if invocation.context.source == "assistant" {
                    await started.open()
                    await release.wait()
                    try Task.checkCancellation()
                }
                await log.append("\(invocation.context.source):end")
            }
        ]), fixedHostSources: ["assistant", "visionPerception"])
    let parent = AgentInput(id: "input-a", sessionID: "session-a", payload: .text("parent"))
    let child = AgentInput(id: "input-b", sessionID: "session-b", payload: .text("child"))
    let call = ActionCall(actionPath: sayPath, parameters: ["text": "fixture"])
    let first = OutputEnvelope(source: .assistant, context: parent.context, output: .actionCall(call), roundID: "r1")
    let second = OutputEnvelope(
        source: .visionPerception, context: child.context, output: .actionCall(call), roundID: "r2")
    try await scheduler.enqueueFixture(invocation: ScheduledAction(envelope: first))
    await started.wait()
    try await scheduler.enqueueFixture(invocation: ScheduledAction(envelope: second))
    #expect(await log.values == ["assistant:start"])
    await release.open()
    try await scheduler.finish(scope: first.schedulingScope, source: .assistant)
    try await scheduler.finish(scope: second.schedulingScope, source: .visionPerception)
    #expect(await log.values == ["assistant:start", "assistant:end", "visionPerception:start", "visionPerception:end"])
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func timedPauseStallsOnlyLaterDispatchAndNeverWaitsForStartedActions()
    async throws
{
    let started = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let handler: ActionHandler = { invocation in
        let value = invocation.call.parameters["text"]!
        await log.append(value + ":start")
        if value == "before" {
            await started.open()
            await release.wait()
        }
        await log.append(value + ":end")
    }
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [sayPath: handler, printPath: handler]))
    let input = AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("pause"))
    try await scheduler.enqueue(invocation: actionInvocation("before", input: input))
    await started.wait()
    let gate = boundary(input)
    let start = ContinuousClock.now
    try await scheduler.enqueueWait(time: "0.2", envelope: gate)
    _ = try await scheduler.enqueue(invocation: actionInvocation("after", input: input, path: printPath))
    #expect(await log.values == ["before:start"])
    // A still owns its Channel when B finishes on a different Channel.
    while !(await log.values.contains("after:end")) { try await Task.sleep(for: .milliseconds(2)) }
    #expect(start.duration(to: .now) >= .milliseconds(200))
    await release.open()
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
    await scheduler.shutdown()
}

@Test(.actionCatalog) func waitUsesOrdinaryAdmissionAndJoinsCancellation() async throws {
    let scheduler = ChannelScheduler(registry: try testActionRegistry(handlers: [:]))
    let input = AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("cancel"))
    let envelope = boundary(input)
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "first", sessionID: input.sessionID)
    for _ in 0..<3 { try await scheduler.enqueueWait(time: "60", envelope: envelope, owner: owner) }
    #expect(try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(3))
    let open = try ScheduledAction(
        envelope: envelope, call: .init(actionPath: SystemActions.waitDeclaration.path), owner: owner,
        scope: .start)
    _ = try await scheduler.enqueueFixture(invocation: open)
    _ = try await scheduler.enqueueFixture(invocation: open)
    try await scheduler.enqueueWait(.end, envelope: envelope, owner: owner)
    #expect(
        await scheduler.cancel(endpoint: owner.endpoint, incarnation: owner.incarnation, sessionID: owner.sessionID))
    await #expect(throws: CancellationError.self) {
        try await scheduler.finish(scope: .input(input.id), source: .endpoint(owner))
    }
    #expect(try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(0))
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func openingGatesConsecutiveTimersAndTrailingTimerJoinsSettlement()
    async throws
{
    let started = ActionTestGate()
    let release = ActionTestGate()
    let firstTimer = ActionTestGate()
    let secondTimer = ActionTestGate()
    let thirdTimer = ActionTestGate()
    let wakes = ActionTestLog()
    let effects = ActionTestLog()
    let handler: ActionHandler = { invocation in
        let name = invocation.call.parameters["text"]!
        await effects.append(name)
        if name == "A" {
            await started.open()
            await release.wait()
        }
    }
    let registry = try testActionRegistry(handlers: [sayPath: handler, printPath: handler])
    let scheduler = timedScheduler(
        registry.bindings,
        sleep: { _ in
            await wakes.append("armed")
            switch await wakes.values.count {
            case 1: await firstTimer.wait()
            case 2: await secondTimer.wait()
            default: await thirdTimer.wait()
            }
        })
    let input = AgentInput(id: "original", sessionID: "s", payload: .text("original"))
    let other = AgentInput(id: "other", sessionID: "t", payload: .text("other"))
    let envelope = boundary(input)
    _ = try await scheduler.enqueue(invocation: actionInvocation("A", input: input))
    await started.wait()
    try await scheduler.enqueueWait(.start, envelope: envelope)
    for _ in 0..<2 { try await scheduler.enqueueWait(time: "0.001", envelope: envelope) }
    _ = try await scheduler.enqueue(invocation: actionInvocation("B", input: input, path: printPath))
    try await scheduler.enqueueWait(.end, envelope: envelope)
    try await scheduler.enqueueWait(time: "0.001", envelope: envelope)
    _ = try await scheduler.enqueue(invocation: actionInvocation("C", input: other, path: printPath))
    _ = try await scheduler.enqueue(
        invocation: actionInvocation("D", input: other, source: .writer, path: printPath))
    try await scheduler.finish(scope: .input(other.id), source: .writer)
    #expect(await wakes.values.isEmpty)
    #expect(await effects.values == ["A", "D"])
    await release.open()
    while await wakes.values.count < 1 { await Task.yield() }
    await firstTimer.open()
    while await wakes.values.count < 2 { await Task.yield() }
    #expect(await effects.values == ["A", "D"])
    await secondTimer.open()
    while await wakes.values.count < 3 { await Task.yield() }
    #expect(await effects.values == ["A", "D", "B"])
    let finished = ActionTestLog()
    let ending = Task {
        try await scheduler.finish(scope: .input(input.id), source: .assistant)
        await finished.append("settled")
    }
    #expect(await finished.values.isEmpty)
    await thirdTimer.open()
    try await ending.value
    try await scheduler.finish(scope: .input(other.id), source: .assistant)
    #expect(await effects.values == ["A", "D", "B", "C"])
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func registeredMainIsSharedAcrossItsInputsAndIsolatedFromReplacementIncarnations() async throws {
    let effects = ActionTestLog()
    let replacementEntered = ActionTestGate()
    let releaseCamera = ActionTestGate()
    let registry = try testActionRegistry(handlers: [
        sayPath: { invocation in
            let name = invocation.call.parameters["text"]!
            await effects.append(name)
            if name == "replacement" {
                await replacementEntered.open()
                await releaseCamera.wait()
            }
        }
    ])
    let scheduler = ChannelScheduler(
        fixedHostSources: ["assistant", "writer", "fixture"], executor: fixtureExecutionPort(actions: registry.bindings)
    )
    func envelope(_ id: String) -> ExecutionEnvelope {
        boundary(AgentInput(id: id, sessionID: "session", payload: .text(id)))
    }
    func owner(_ incarnation: String) -> ExecutionOwner {
        ExecutionOwner(endpoint: "assistant", incarnation: incarnation, sessionID: "session")
    }
    func job(_ name: String, incarnation: String) throws -> ScheduledAction {
        try ScheduledAction(
            envelope: envelope(name), call: .init(actionPath: sayPath, parameters: ["text": name]),
            owner: owner(incarnation))
    }
    let wait = try ScheduledAction(
        envelope: envelope("timed"),
        call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": "60"]),
        owner: owner("original"))
    try await scheduler.enqueueFixture(invocation: wait)
    try await scheduler.enqueueFixture(invocation: job("buffered", incarnation: "original"))
    try await scheduler.enqueueFixture(invocation: job("replacement", incarnation: "replacement"))
    await replacementEntered.wait()
    #expect(await effects.values == ["replacement"])
    await scheduler.cancel(scope: .input("timed"), source: .endpoint(owner("original")))
    #expect(try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(0))
    #expect(await effects.values == ["replacement"])
    await releaseCamera.open()
    try await scheduler.finish(scope: .input("replacement"), source: .endpoint(owner("replacement")))
    try await scheduler.finish(scope: .input("buffered"), source: .endpoint(owner("original")))
    #expect(await effects.values == ["replacement", "buffered"])
    await scheduler.shutdown()
}

private enum WaitTiming: CaseIterable, Sendable {
    case groupAroundA, bareTimer, timerInsideGroup, timedOpening, bareTimerSameChannel
}

@Test(.actionCatalog, .timeLimit(.minutes(1)), arguments: WaitTiming.allCases)
private func threeSecondWaitWithFiveSecondAction(_ order: WaitTiming) async throws {
    let origin = ContinuousClock.now
    let clock = Mutex(origin)
    let timerArmed = ActionTestGate()
    let timerElapsed = ActionTestGate()
    let startedA = ActionTestGate()
    let finishA = ActionTestGate()
    let startedB = ActionTestGate()
    let observed = Mutex<ContinuousClock.Instant?>(nil)
    let handler: ActionHandler = { invocation in
        if invocation.call.parameters["text"] == "A" {
            await startedA.open()
            await finishA.wait()
        } else {
            observed.withLock { $0 = clock.withLock { $0 } }
            await startedB.open()
        }
    }
    let registry = try testActionRegistry(handlers: [sayPath: handler, printPath: handler])
    let joinsA = order == .groupAroundA || order == .timerInsideGroup || order == .timedOpening
    let scheduler = timedScheduler(
        registry.bindings,
        sleep: { duration in
            let deadline = clock.withLock { $0 }.advanced(by: duration)
            #expect(origin.duration(to: deadline) == .seconds(joinsA ? 8 : 3))
            await timerArmed.open()
            await timerElapsed.wait()
        })
    let input = AgentInput(id: "clock", sessionID: "s", payload: .text("timing"))
    let envelope = boundary(input)
    if order == .groupAroundA { try await scheduler.enqueueWait(.start, envelope: envelope) }
    try await scheduler.enqueue(invocation: actionInvocation("A", input: input))
    await startedA.wait()
    if order == .groupAroundA { try await scheduler.enqueueWait(.end, envelope: envelope) }
    if order == .timerInsideGroup { try await scheduler.enqueueWait(.start, envelope: envelope) }
    if order == .timedOpening {
        let opening = try ScheduledAction(
            envelope: envelope, call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": "3"]),
            scope: .start)
        try await scheduler.enqueueFixture(invocation: opening)
        try await scheduler.enqueueFixture(invocation: opening)  // Retry of the same receipt.
    } else {
        try await scheduler.enqueueWait(time: "3", envelope: envelope)
    }
    let path = order == .bareTimerSameChannel ? sayPath : printPath
    try await scheduler.enqueue(invocation: actionInvocation("B", input: input, path: path))
    if order == .timerInsideGroup || order == .timedOpening {
        try await scheduler.enqueueWait(.end, envelope: envelope)
    }

    if joinsA {
        #expect(await !timerArmed.isOpen)
        clock.withLock { $0 = origin.advanced(by: .seconds(5)) }
        await finishA.open()
    }
    await timerArmed.wait()
    clock.withLock { $0 = origin.advanced(by: .seconds(joinsA ? 8 : 3)) }
    await timerElapsed.open()
    if order == .bareTimerSameChannel {
        while try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(1) {
            await Task.yield()
        }
        #expect(observed.withLock { $0 } == nil)
        clock.withLock { $0 = origin.advanced(by: .seconds(5)) }
        await finishA.open()
    }
    await startedB.wait()
    let expected: Duration = .seconds(joinsA ? 8 : (order == .bareTimerSameChannel ? 5 : 3))
    #expect(try origin.duration(to: #require(observed.withLock { $0 })) == expected)
    if order == .bareTimer {
        clock.withLock { $0 = origin.advanced(by: .seconds(5)) }
        await finishA.open()
    }
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
    await scheduler.shutdown()
}

@Test(.actionCatalog) func directWaitSleepsWithoutAScheduler() async throws {
    let binding = ActionBinding(
        function: try #require(SystemActionApp.functions.first), protocols: [.tool], executionPolicy: .direct)
    let port = fixtureExecutionPort(actions: [], tools: [binding])
    let input = AgentInput(id: "direct", sessionID: "session", payload: .text("fixture"))
    let invocation = FunctionInvocation(
        tool: .init(id: "direct-wait", fixturePath: binding.path.description, arguments: ["time": "0.005"]),
        context: boundary(input).context)
    let ticket = try await port.prepare(invocation, .tool)
    let started = ContinuousClock.now
    let result = try await port.execute(ticket)
    await port.discard(ticket)
    #expect(result == .completed)
    #expect(started.duration(to: .now) >= .milliseconds(5))
}

@Test(.actionCatalog) func waitsCountTowardTheOrdinaryScopeActionLimit() async throws {
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [:]), capacityPerChannel: ActionCallLimits.callsPerScope + 1)
    let input = AgentInput(id: "limit", sessionID: "session", payload: .text("fixture"))
    for _ in 0..<ActionCallLimits.callsPerScope {
        try await scheduler.enqueueWait(time: "60", envelope: boundary(input))
    }
    await #expect(throws: ActionSchedulingError.scopeActionLimitExceeded) {
        try await scheduler.enqueueWait(time: "0.001", envelope: boundary(input))
    }
    await scheduler.shutdown()
}

@Test(.actionCatalog) func invalidTimedOpeningReportsFailureAndSettlesItsFrame() async throws {
    let scheduler = ChannelScheduler(registry: try testActionRegistry(handlers: [:]))
    let input = AgentInput(id: "limit", sessionID: "session", payload: .text("fixture"))
    let envelope = boundary(input)
    let opening = try ScheduledAction(
        envelope: envelope, call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": "61"]),
        scope: .start)
    let executionID = try await scheduler.enqueueFixture(invocation: opening)
    try await scheduler.enqueueWait(.end, envelope: envelope)
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
    let result = await scheduler.executionSnapshot().records.first { $0.id == executionID }
    #expect(result?.phase == .failed)
    #expect(try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(0))
    await scheduler.shutdown()
}

@Test(arguments: ["0", "-1", "60.001", "1e1", ".5", "0.0001", "bad"])
func waitValidatesTimeBeforeSleeping(_ time: String) async {
    let system = SystemActions(sleep: { _ in Issue.record("Invalid wait reached the timer") })
    let input = FunctionInvocation(
        call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": time]),
        context: .init(source: "assistant", sessionID: "session", inputID: "wait"),
        executionID: "wait", results: ActionReportStore())
    await #expect(throws: ActionArguments.ValidationError.invalidValue("time")) { try await system.wait(input) }
}

@Test(.actionCatalog) func fullMainTrackStillAcceptsCloseAndJoinsWaitOnlyInterruption() async throws {
    let budget = 2048
    let scheduler = ChannelScheduler(registry: try testActionRegistry(handlers: [:]), capacityPerChannel: budget)
    let input = AgentInput(id: "full", sessionID: "session", payload: .text("fixture"))
    let envelope = boundary(input)
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "first", sessionID: input.sessionID)
    let timer = try ScheduledAction(
        envelope: envelope, call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": "60"]),
        owner: owner)
    _ = try await scheduler.enqueueFixture(invocation: timer)
    _ = try await scheduler.enqueueFixture(invocation: timer)
    // Fill the global phase budget across scopes, keeping the same source main blocked.
    for index in 0..<(budget - 3) {
        let sibling = AgentInput(id: "buffer-\(index / 100)", sessionID: input.sessionID, payload: .text("buffer"))
        let job = try ScheduledAction(
            envelope: boundary(sibling),
            call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": "0.001"]),
            owner: owner)
        try await scheduler.enqueueFixture(invocation: job)
    }
    let timedOpening = try ScheduledAction(
        envelope: envelope, call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: ["time": "1"]),
        owner: owner, scope: .start)
    try await scheduler.enqueueFixture(invocation: timedOpening)
    await #expect(throws: ActionSchedulingError.inputCapacityExceeded) {
        try await scheduler.enqueueWait(time: "0.001", envelope: envelope, owner: owner)
    }
    try await scheduler.enqueueWait(.end, envelope: envelope, owner: owner)
    #expect(try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(budget))
    #expect(await scheduler.cancel(endpoint: owner.endpoint, incarnation: owner.incarnation))
    #expect(try await scheduler.stateSnapshot().runtime["inputs"] == .count(0))
    await #expect(throws: CancellationError.self) { _ = try await scheduler.enqueueFixture(invocation: timer) }
    #expect(try await scheduler.stateSnapshot().runtime["pendingBoundaryPhases"] == .count(0))
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func interruptionFencesLateAdmissionWhilePreparationJoins() async throws
{
    let preparing = ActionTestGate()
    let cancelled = ActionTestGate()
    let release = ActionTestGate()
    let effects = ActionTestLog()
    let registry = try testActionRegistry(handlers: [sayPath: { _ in await effects.append("effect") }])
    let backing = fixtureExecutionPort(actions: registry.bindings)
    let scheduler = ChannelScheduler(
        fixedHostSources: ["assistant", "writer", "fixture"],
        executor: .init(
            catalog: backing.catalog,
            prepare: { input, callProtocol in
                let ticket = try await backing.prepare(input, callProtocol)
                await preparing.open()
                await withTaskCancellationHandler {
                    await release.wait()
                } onCancel: {
                    Task { await cancelled.open() }
                }
                return ticket
            }, execute: backing.execute, discard: backing.discard))
    let input = AgentInput(id: "in-flight", sessionID: "s", payload: .text("fixture"))
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "current", sessionID: input.sessionID)
    let call = ActionCall(actionPath: sayPath, parameters: ["text": "fixture"])
    let envelope = OutputEnvelope(source: .assistant, context: input.context, output: .actionCall(call))
    let token = try scheduler.acquireRootChannel(for: owner)
    let first = try ScheduledAction(envelope: envelope, owner: owner).usingRootChannel(token)
    let later = try ScheduledAction(envelope: envelope, owner: owner).usingRootChannel(token)
    let admitting = Task { try await scheduler.enqueue(invocation: first) }
    await preparing.wait()
    let interrupt = Task { await scheduler.cancel(endpoint: owner.endpoint, incarnation: owner.incarnation) }
    await cancelled.wait()
    await #expect(throws: ActionSchedulingError.rootChannelUnavailable) {
        _ = try await scheduler.enqueue(invocation: later)
    }
    await release.open()
    await #expect(throws: CancellationError.self) { _ = try await admitting.value }
    #expect(await interrupt.value)
    for stale in [first, later] {
        await #expect(throws: ActionSchedulingError.rootChannelUnavailable) {
            _ = try await scheduler.enqueue(invocation: stale)
        }
    }
    #expect(try await scheduler.stateSnapshot().runtime["inputs"] == .count(0))
    #expect(await effects.values.isEmpty)
    await scheduler.shutdown()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) func lateTimerWakeCannotReleaseAReplacementScope() async throws {
    let armed = ActionTestGate()
    let cancelling = ActionTestGate()
    let wake = ActionTestGate()
    let effects = ActionTestLog()
    let registry = try testActionRegistry(handlers: [
        sayPath: { invocation in
            await effects.append(invocation.call.parameters["text"]!)
        }
    ])
    let scheduler = timedScheduler(
        registry.bindings,
        sleep: { _ in
            await armed.open()
            await withTaskCancellationHandler {
                await wake.wait()
            } onCancel: {
                Task { await cancelling.open() }
            }
        })
    let input = AgentInput(id: "same-id", sessionID: "session", payload: .text("first"))
    let envelope = boundary(input)
    try await scheduler.enqueueWait(time: "0.05", envelope: envelope)
    _ = try await scheduler.enqueue(invocation: actionInvocation("held", input: input))
    await armed.wait()
    let interrupt = Task { await scheduler.cancel(scope: .input(input.id), source: .assistant) }
    await cancelling.wait()
    await #expect(throws: CancellationError.self) {
        try await scheduler.enqueueWait(time: "0.001", envelope: envelope)
    }
    let other = AgentInput(id: "other", sessionID: "session", payload: .text("independent"))
    _ = try await scheduler.enqueue(invocation: actionInvocation("other", input: other))
    #expect(await effects.values.isEmpty)
    await wake.open()
    await interrupt.value
    try await scheduler.finish(scope: .input(other.id), source: .assistant)
    #expect(await effects.values == ["other"])
    _ = try await scheduler.enqueue(invocation: actionInvocation("replacement", input: input))
    try await scheduler.finish(scope: .input(input.id), source: .assistant)
    #expect(await effects.values == ["other", "replacement"])
    await scheduler.shutdown()
}

private struct ScopedFixture {
    static let path = ActionIdentifier(domain: "Fixture", module: "Scopes", function: "effect")
    let scheduler: ChannelScheduler
    let input = AgentInput(id: "input", sessionID: "s", payload: .text("scope"))
    init(
        function supplied: ActionFunction? = nil,
        phases: ActionTagPhases? = nil, handler: @escaping ActionHandler,
        deliver: @escaping @Sendable (ExecutionResult) async -> ActionResultDelivery = { _ in .accepted }
    ) {
        let functions =
            supplied.map { [$0] }
            ?? [
                "Expression", "Expression.Overlay", "Speech", "Speech.Playback", "Speech.Playback.Stream", "Caption",
                "",
            ].map { node in
                let path = Self.path(for: node)
                return ActionFunction(
                    path: path, declaration: .init(path: path, doc: "Scoped fixture.", tagForm: .both),
                    displayName: "Effect", kind: .finite, completion: "Effect reached its phase.", phases: phases,
                    handler: handler)
            }
        scheduler = ChannelScheduler(
            fixedHostSources: ["assistant", "writer", "fixture"],
            executor: fixtureExecutionPort(actions: functions.map { .init(function: $0) }), deliverResult: deliver)
    }
    static func path(for node: String) -> ActionIdentifier {
        node == "Scene" ? path : ActionIdentifier(path: node.isEmpty ? "effect" : node + ".effect")!
    }
    var owner: ExecutionOwner { .init(endpoint: "assistant", incarnation: "test", sessionID: input.sessionID) }
    func request(_ label: String, _ channel: String, _ phase: CallScope? = nil) throws -> ScheduledAction {
        try ScheduledAction(
            envelope: boundary(input),
            call: .init(
                actionPath: Self.path(for: channel),
                parameters: phase == .end ? [:] : ["label": label]),
            owner: owner,
            feedback: .terminal, scope: phase)
    }
    func send(_ label: String, _ channel: String, _ phase: CallScope? = nil) async throws {
        try await scheduler.enqueueFixture(invocation: request(label, channel, phase))
    }
    func finish() async throws {
        try await scheduler.finish(scope: .input(input.id), source: .endpoint(owner))
        await scheduler.finishResultDelivery()
    }
}

/// Business values belong to the Node instance, not to the shared tag runtime.
@Node(path: "Fixture.Scopes", doc: "System")
private final class NestedScopeOwner: Sendable {
    private let values = Mutex<[String: String]>([:])
    let log = ActionTestLog()

    @Action(name: "effect", start: Self.start, end: Self.end)
    func run(_ input: any FunctionInput) async throws {
        await log.append(currentValue() ?? "outside")
    }

    private func start(_ input: any FunctionInput) async throws {
        let id = try #require(ActionTagRuntime.current.owner)
        let value = try #require(input.call.parameters["label"])
        try values.withLock { values in
            guard values.count < 64, values[id] == nil else { throw ActionExecutionError.invalidInvocation }
            values[id] = value
        }
    }

    private func end(_ input: any FunctionInput) async throws {
        let id = try #require(ActionTagRuntime.current.owner)
        let value = try #require(values.withLock { $0.removeValue(forKey: id) })
        await log.append("end " + value)
    }

    private func currentValue() -> String? {
        let context = ActionTagRuntime.current
        return values.withLock { values in
            ([context.owner].compactMap { $0 } + context.ancestors.reversed())
                .compactMap { values[$0] }.first
        }
    }

    var isEmpty: Bool { values.withLock { $0.isEmpty } }
}

@Test(.timeLimit(.minutes(1))) func sameNameClosingsRestoreTheEnclosingValue() async throws {
    let owner = NestedScopeOwner()
    let function = try #require(owner.nodeFunctions.first)
    #expect(function.declaration?.tagForm == .both)
    let fixture = ScopedFixture(function: function, handler: { _ in })
    try await fixture.send("outer", "Scene", .start)
    try await fixture.send("inner", "Scene", .start)
    try await fixture.send("inspect", "Scene")
    try await fixture.send("", "Scene", .end)
    try await fixture.send("inspect", "Scene")
    try await fixture.send("", "Scene", .end)
    try await fixture.send("inspect", "Scene")
    try await fixture.finish()
    #expect(await owner.log.values == ["inner", "end inner", "outer", "end outer", "outside"])
    #expect(owner.isEmpty)
}

@Test(.timeLimit(.minutes(1))) func pairedBusinessEndJoinsItsBodyWithoutReservingTheLane() async throws {
    let log = ActionTestLog()
    let results = ActionTestLog()
    let body = ActionTestGate()
    let outside = ActionTestGate()
    let fixture = ScopedFixture { input in
        let label = input.call.parameters["label"] ?? ""
        await log.append(label + "." + (ActionTagRuntime.current.boundary?.rawValue ?? "single"))
        if label == "body" { await body.wait() }
        if label == "outside" { await outside.open() }
    } deliver: { result in
        await results.append(result.executionID)
        return .accepted
    }
    let open = try fixture.request("outer", "Expression", .start)
    try await fixture.scheduler.enqueueFixture(invocation: open)
    try await fixture.scheduler.enqueueFixture(invocation: open)
    try await fixture.send("inner", "Expression", .start)
    try await fixture.send("body", "Speech")
    try await fixture.send("", "Expression", .end)
    let close = try fixture.request("", "Expression", .end)
    try await fixture.scheduler.enqueueFixture(invocation: close)
    try await fixture.scheduler.enqueueFixture(invocation: close)
    try await fixture.send("same", "Expression.Overlay")
    try await fixture.send("outside", "Caption")
    await outside.wait()
    let peer = OutputEnvelope(
        source: .writer, context: fixture.input.context,
        output: .actionCall(
            .init(
                actionPath: .init(domain: "Expression", module: "", function: "effect"),
                parameters: ["label": "peer"])), sequence: 1)
    try await fixture.scheduler.enqueueFixture(invocation: ScheduledAction(envelope: peer))
    try await fixture.scheduler.finish(scope: .input(fixture.input.id), source: .writer)
    #expect((await log.values).contains("peer.single"))
    #expect(!(await log.values).contains("outer.end"))
    #expect(!(await log.values).contains("same.single"))
    await body.open()
    try await fixture.finish()
    #expect(
        await log.values.filter { $0 != "outside.single" && $0 != "peer.single" } == [
            "outer.start", "inner.start", "body.single", "inner.end", "outer.end", "same.single",
        ])
    let terminals = await results.values
    #expect(terminals.count == 5 && Set(terminals).count == 5)
    #expect(terminals.contains(open.executionID) && !terminals.contains(close.executionID))
}

@Test(.timeLimit(.minutes(1))) func missingCloseUnwindsNestedInstancesInReverseOrder() async throws {
    let log = ActionTestLog()
    let entered = ActionTestGate()
    let fixture = ScopedFixture { input in
        let phase = ActionTagRuntime.current.boundary?.rawValue ?? "single"
        let label = input.call.parameters["label"] ?? ""
        await log.append(label + "." + phase)
        if label == "probe" { await entered.open() }
    }
    try await fixture.send("outer", "Expression", .start)
    try await fixture.send("inner", "Expression", .start)
    try await fixture.send("probe", "Caption")
    await entered.wait()
    await #expect(throws: ActionSchedulingError.invalidSchedule) { try await fixture.finish() }
    #expect(await log.values == ["outer.start", "inner.start", "probe.single", "inner.end", "outer.end"])
    #expect(try await fixture.scheduler.stateSnapshot().runtime["inputs"] == .count(0))
}

@Test(.timeLimit(.minutes(1))) func failedOpeningSkipsOnlyItsBodyAndReportsOneTerminal() async throws {
    let effects = ActionTestLog()
    let outcomes = ActionTestLog()
    let fixture = ScopedFixture { input in
        let label = input.call.parameters["label"] ?? ""
        await effects.append(label)
        if ActionTagRuntime.current.boundary == .start { throw ActionExecutionError.invalidInvocation }
    } deliver: { result in
        await outcomes.append(result.status.rawValue)
        return .accepted
    }
    try await fixture.send("fail", "Expression", .start)
    try await fixture.send("skipped", "Caption")
    try await fixture.send("", "Expression", .end)
    try await fixture.send("survivor", "Expression")
    try await fixture.finish()
    #expect(!(await effects.values).contains("skipped"))
    #expect((await effects.values).contains("survivor"))
    #expect(await outcomes.values.sorted() == ["cancelled", "failed", "succeeded"])
}

@Test(.timeLimit(.minutes(1))) func nestedMainOpeningDoesNotAwaitItsActiveBusinessAncestor() async throws {
    let log = ActionTestLog()
    let fixture = ScopedFixture { input in
        await log.append(
            (input.call.parameters["label"] ?? "") + "." + (ActionTagRuntime.current.boundary?.rawValue ?? "single"))
    }
    try await fixture.send("outer", "Expression", .start)
    try await fixture.send("main", "", .start)
    try await fixture.send("body", "Expression")
    try await fixture.send("", "", .end)
    try await fixture.send("", "Expression", .end)
    try await fixture.finish()
    #expect(await log.values == ["outer.start", "main.start", "body.single", "main.end", "outer.end"])
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func sharedParentStartJoinsForwardedPeerPhaseWhileOrdinaryParentCanOverlap() async throws {
    let running = ActionTestGate()
    let release = ActionTestGate()
    let ordinary = ActionTestGate()
    let independent = ActionTestGate()
    let log = ActionTestLog()
    let fixture = ScopedFixture { input in
        let label = input.call.parameters["label"] ?? ""
        await log.append(label + "." + (ActionTagRuntime.current.boundary?.rawValue ?? "single"))
        switch label {
        case "peer":
            await running.open()
            await release.wait()
        case "ordinary": await ordinary.open()
        case "independent": await independent.open()
        default: break
        }
    }
    let writer = OutputEnvelope(
        source: .writer, context: fixture.input.context,
        output: .actionCall(
            .init(
                actionPath: .init(domain: "Speech", module: "Playback.Stream", function: "effect"),
                parameters: ["label": "peer"])),
        sequence: 1)
    try await fixture.scheduler.enqueueFixture(invocation: ScheduledAction(envelope: writer))
    await running.wait()
    try await fixture.send("ordinary", "Speech")
    await ordinary.wait()
    try await fixture.send("group", "Speech", .start)
    try await fixture.send("body", "Expression")
    try await fixture.send("", "Speech", .end)
    try await fixture.send("after", "Speech.Playback")
    try await fixture.send("independent", "Caption")
    await independent.wait()
    #expect(await log.values == ["peer.single", "ordinary.single", "independent.single"])
    await release.open()
    try await fixture.finish()
    try await fixture.scheduler.finish(scope: .input(fixture.input.id), source: .writer)
    #expect(await log.values.suffix(4) == ["group.start", "body.single", "group.end", "after.single"])
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func cancellingTransitAtParentReturnsPrefixCapacityAndNeverRunsTheLeaf() async throws {
    let parent = ActionIdentifier(domain: "Speech", module: "", function: "hold")
    let running = ActionTestGate()
    let release = ActionTestGate()
    let log = ActionTestLog()
    let scheduler = ChannelScheduler(
        registry: try testActionRegistry(handlers: [
            parent: { _ in
                await running.open()
                await release.wait()
            },
            sayPath: { input in await log.append(input.call.parameters["text"]!) },
        ]), capacityPerChannel: 2)
    let holder = AgentInput(id: "holder", sessionID: "tree", payload: .text("parent"))
    let queued = AgentInput(id: "queued", sessionID: "tree", payload: .text("leaf"))
    let next = AgentInput(id: "next", sessionID: "tree", payload: .text("retry"))
    try await scheduler.enqueue(invocation: actionInvocation("hold", input: holder, path: parent))
    await running.wait()
    try await scheduler.enqueue(invocation: actionInvocation("cancelled", input: queued, source: .writer))
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("Speech")) {
        try await scheduler.enqueue(invocation: actionInvocation("overflow", input: next))
    }
    await scheduler.cancel(scope: .input(queued.id), source: AgentID.writer)
    try await scheduler.enqueue(invocation: actionInvocation("replacement", input: next))
    await release.open()
    try await scheduler.finish(scope: .input(holder.id), source: AgentID.assistant)
    try await scheduler.finish(scope: .input(next.id), source: AgentID.assistant)
    #expect(await log.values == ["replacement"])
    #expect(try await scheduler.stateSnapshot().runtime["channels"] == .count(0))
}

@Test(.actionCatalog, .timeLimit(.minutes(1)))
func parentStartCanRunInsideAnOpenDescendantGroup() async throws {
    let log = ActionTestLog()
    let fixture = ScopedFixture { input in
        await log.append(
            (input.call.parameters["label"] ?? "") + "." + (ActionTagRuntime.current.boundary?.rawValue ?? "single"))
    }
    try await fixture.send("child", "Speech.Playback", .start)
    try await fixture.send("parent", "Speech", .start)
    try await fixture.send("", "Speech", .end)
    try await fixture.send("", "Speech.Playback", .end)
    try await fixture.finish()
    #expect(await log.values == ["child.start", "parent.start", "parent.end", "child.end"])
}

@Test(.timeLimit(.minutes(1))) func closeDoesNotWaitForALaterCallOnAnAncestorChannel() async throws {
    let log = ActionTestLog()
    let later = ActionTestGate()
    let laterRunning = ActionTestGate()
    let closed = ActionTestGate()
    let fixture = ScopedFixture { input in
        let label = input.call.parameters["label"] ?? ""
        let phase = ActionTagRuntime.current.boundary?.rawValue ?? "single"
        await log.append(label + "." + phase)
        if label == "later" {
            await laterRunning.open()
            await later.wait()
        }
        if label == "group" && phase == "end" { await closed.open() }
    }
    try await fixture.send("group", "Speech.Playback", .start)
    try await fixture.send("body", "Caption")
    try await fixture.send("", "Speech.Playback", .end)
    try await fixture.send("later", "Speech")
    await laterRunning.wait()
    // The close joins only its body; the later parent call is not part of it.
    await closed.wait()
    #expect(await log.values.contains("body.single"))
    await later.open()
    try await fixture.finish()
}

@Test(.timeLimit(.minutes(1))) func parentOpeningWaitsForAnEarlierDescendantHeldByItsPair() async throws {
    let log = ActionTestLog()
    let opening = ActionTestGate()
    let fixture = ScopedFixture { input in
        let label = input.call.parameters["label"] ?? ""
        let phase = ActionTagRuntime.current.boundary?.rawValue ?? "single"
        if label == "outer" && phase == "start" { await opening.wait() }
        await log.append(label + "." + phase)
    }
    try await fixture.send("outer", "Caption", .start)
    try await fixture.send("held", "Speech.Playback")
    try await fixture.send("", "Caption", .end)
    try await fixture.send("parent", "Speech", .start)
    try await fixture.send("", "Speech", .end)
    try await Task.sleep(for: .milliseconds(50))
    // The held descendant passed Speech first, so the Speech opening cannot overtake it.
    #expect(await log.values.isEmpty)
    await opening.open()
    try await fixture.finish()
    let values = await log.values
    let held = try #require(values.firstIndex(of: "held.single"))
    let parent = try #require(values.firstIndex(of: "parent.start"))
    #expect(held < parent)
    #expect(values.firstIndex(of: "outer.end")! > held)
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

/// Random nested schedules from two sources must settle and keep every Channel Tree ordering guarantee.
@Test(.timeLimit(.minutes(1)), arguments: 0..<64)
func randomizedTreeSchedulesSettleAndKeepTheirOrdering(_ seed: Int) async throws {
    struct Emission {
        let source: Int
        let label: String
        let boundary: String
        let channel: String
        let index: Int
        let enclosing: [String]
        var key: String { label + "|" + boundary }
        var lane: String { channel.isEmpty ? "#\(source)" : channel }
    }
    var generator = SeededGenerator(seed: UInt64(seed) + 1)
    let channels = [
        "Expression", "Expression.Overlay", "Speech", "Speech.Playback", "Speech.Playback.Stream", "Caption", "",
    ]
    let events = Mutex<[(key: String, begins: Bool)]>([])
    let fixture = ScopedFixture { input in
        let key =
            (input.call.parameters["label"] ?? "") + "|" + (ActionTagRuntime.current.boundary?.rawValue ?? "single")
        events.withLock { $0.append((key, true)) }
        try await Task.sleep(for: .microseconds(Int.random(in: 0...300)))
        events.withLock { $0.append((key, false)) }
    }
    let owners = ["a", "b"].map {
        ExecutionOwner(endpoint: "assistant", incarnation: $0, sessionID: fixture.input.sessionID)
    }
    func request(_ label: String, _ channel: String, _ phase: CallScope?, source: Int) throws -> ScheduledAction {
        try ScheduledAction(
            envelope: boundary(fixture.input),
            call: .init(
                actionPath: ScopedFixture.path(for: channel), parameters: phase == .end ? [:] : ["label": label]),
            owner: owners[source], feedback: .terminal, scope: phase)
    }
    var emissions: [Emission] = []
    var scripts: [[ScheduledAction]] = [[], []]
    for source in 0..<2 {
        var stack: [(label: String, channel: String)] = []
        let calls = Int.random(in: 6...18, using: &generator)
        var emitted = 0
        var pairs = 0
        var index = 0
        while emitted < calls || !stack.isEmpty {
            index += 1
            let roll = Int.random(in: 0..<10, using: &generator)
            if let top = stack.last, emitted >= calls || roll < 3 {
                stack.removeLast()
                emissions.append(
                    .init(
                        source: source, label: top.label, boundary: "end", channel: top.channel, index: index,
                        enclosing: stack.map(\.label)))
                scripts[source].append(try request(top.label, top.channel, .end, source: source))
                continue
            }
            let channel = channels.randomElement(using: &generator)!
            let label = "\(source)-\(index)"
            let opens = roll < 6 && stack.count < 3 && pairs < 6
            emissions.append(
                .init(
                    source: source, label: label, boundary: opens ? "start" : "single", channel: channel, index: index,
                    enclosing: stack.map(\.label)))
            scripts[source].append(try request(label, channel, opens ? .start : nil, source: source))
            if opens {
                stack.append((label, channel))
                pairs += 1
            }
            emitted += 1
        }
    }
    while !scripts[0].isEmpty || !scripts[1].isEmpty {
        let source = scripts[0].isEmpty ? 1 : (scripts[1].isEmpty ? 0 : Int.random(in: 0...1, using: &generator))
        try await fixture.scheduler.enqueueFixture(invocation: scripts[source].removeFirst())
    }
    for owner in owners {
        try await fixture.scheduler.finish(scope: .input(fixture.input.id), source: .endpoint(owner))
    }

    var begin: [String: Int] = [:]
    var end: [String: Int] = [:]
    for (position, event) in events.withLock({ $0 }).enumerated() {
        if event.begins { begin[event.key] = position } else { end[event.key] = position }
    }
    try #require(emissions.allSatisfy { begin[$0.key] != nil && end[$0.key] != nil })
    for lane in Dictionary(grouping: emissions, by: \.lane).values {
        let started = lane.sorted { begin[$0.key]! < begin[$1.key]! }
        for (first, second) in zip(started, started.dropFirst()) { #expect(end[first.key]! < begin[second.key]!) }
        for source in Dictionary(grouping: lane, by: \.source).values {
            #expect(
                source.sorted { $0.index < $1.index }.map(\.key)
                    == source.sorted { begin[$0.key]! < begin[$1.key]! }.map(\.key))
        }
    }
    for opening in emissions where opening.boundary == "start" {
        let close = opening.label + "|end"
        #expect(end[opening.key]! < begin[close]!)
        for phase in emissions where phase.source == opening.source && phase.enclosing.contains(opening.label) {
            #expect(end[opening.key]! < begin[phase.key]! && end[phase.key]! < begin[close]!)
        }
        for earlier in emissions
        where earlier.source == opening.source && earlier.index < opening.index
            && (opening.channel.isEmpty ? !earlier.channel.isEmpty : earlier.channel.hasPrefix(opening.channel + "."))
        {
            #expect(end[earlier.key]! < begin[opening.key]!, "\(opening.key) overtook \(earlier.key)")
        }
    }
}

@Test(.actionCatalog) func rootChannelRequiresRegistrationAndFencesReusedSlots() async throws {
    let started = ActionTestGate()
    let node = SystemActions(sleep: { duration in
        await started.open()
        try await Task.sleep(for: duration)
    })
    let waits = node.nodeFunctions.filter { $0.path == SystemActions.waitDeclaration.path }
    let scheduler = ChannelScheduler(
        fixedHostSources: ["native"], maximumRootLeases: 2,
        executor: fixtureExecutionPort(actions: waits.map { ActionBinding(function: $0) }), capacityPerChannel: 1)
    func request(_ source: String, owner: ExecutionOwner? = nil, time: String? = nil) throws -> ScheduledAction {
        let context = ActionExecutionContext(
            source: source, sessionID: owner?.sessionID ?? "host", inputID: UUID().uuidString)
        return try ScheduledAction(
            envelope: .init(schedulingScope: .input(context.inputID), context: context),
            call: .init(actionPath: SystemActions.waitDeclaration.path, parameters: time.map { ["time": $0] } ?? [:]),
            owner: owner)
    }
    let host = try request("native")
    _ = try await scheduler.enqueue(invocation: host)
    try await scheduler.finish(scope: host.envelope.schedulingScope, source: .host("native"))
    await #expect(throws: ActionSchedulingError.rootChannelUnavailable) {
        try await scheduler.enqueue(invocation: request("unregistered"))
    }
    let first = ExecutionOwner(endpoint: "worker", incarnation: "one", sessionID: "a")
    let peer = ExecutionOwner(endpoint: "worker", incarnation: "one", sessionID: "b")
    let replacement = ExecutionOwner(endpoint: "worker", incarnation: "two", sessionID: "a")
    let firstID = try scheduler.acquireRootChannel(for: first)
    let peerID = try scheduler.acquireRootChannel(for: peer)
    #expect(try scheduler.acquireRootChannel(for: first) == firstID)
    #expect(peerID != firstID)
    #expect(throws: ActionSchedulingError.rootChannelCapacityExceeded) {
        try scheduler.acquireRootChannel(for: replacement)
    }
    let stale = try request("worker", owner: first).usingRootChannel(firstID)
    let timer = try request("worker", owner: first, time: "60").usingRootChannel(firstID)
    _ = try await scheduler.enqueue(invocation: timer)
    await started.wait()
    _ = try await scheduler.enqueue(invocation: stale)
    await #expect(throws: ActionSchedulingError.channelCapacityExceeded("worker")) {
        try await scheduler.enqueue(invocation: request("worker", owner: first).usingRootChannel(firstID))
    }
    let independent = try request("worker", owner: peer).usingRootChannel(peerID)
    _ = try await scheduler.enqueue(invocation: independent)
    try await scheduler.finish(scope: independent.envelope.schedulingScope, source: .endpoint(peer))
    await scheduler.cancel(sessionID: first.sessionID)
    let replacementID = try scheduler.acquireRootChannel(for: replacement)
    await #expect(throws: ActionSchedulingError.rootChannelUnavailable) {
        try await scheduler.enqueue(invocation: stale)
    }
    await #expect(throws: ActionSchedulingError.rootChannelUnavailable) {
        try await scheduler.enqueue(invocation: request("worker", owner: replacement).usingRootChannel(firstID))
    }
    for (owner, token) in [(peer, peerID), (replacement, replacementID)] {
        let live = try request("worker", owner: owner).usingRootChannel(token)
        _ = try await scheduler.enqueue(invocation: live)
        try await scheduler.finish(scope: live.envelope.schedulingScope, source: .endpoint(owner))
    }
    await scheduler.shutdown()
    #expect(throws: ActionSchedulingError.shutdown) { try scheduler.acquireRootChannel(for: first) }
}
