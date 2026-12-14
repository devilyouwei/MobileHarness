import Actions
import AgentCore
import Foundation
import Gateway
import PlatformKit
import StorageCore
import Testing

@testable import Agents

private actor OutputRecord {
    var accepted: [UInt64] = []
    var rejected: [UInt64] = []
    func accept(_ sequence: UInt64) { accepted.append(sequence) }
    func reject(_ sequence: UInt64) { rejected.append(sequence) }
}
private enum TrackingUnavailable: Error { case offline }

@Test func unavailableTrackingDoesNotStopIndependentOutputConsumption() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fixture"))
    let stream = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(2))
    for sequence: UInt64 in [1, 2] {
        stream.continuation.yield(
            OutputEnvelope(
                source: .visionPerception, context: input.context,
                output: .nodeRequest(
                    NodeInvocation(
                        id: UUID().uuidString,
                        request: .init(actionPath: .init(domain: "NexArm", module: "", function: "aim")))),
                sequence: sequence, taskScope: input.taskScope))
    }
    stream.continuation.finish()
    let record = OutputRecord()
    try await IndependentOutputWorkflow.consumeOutputs(stream.stream) { envelope in
        // An ordinary Tool rejection is a reported outcome, not a transport failure.
        if envelope.sequence == 1 {
            await record.reject(envelope.sequence)
        } else {
            await record.accept(envelope.sequence)
        }
    }
    #expect(await record.accepted == [2])
    #expect(await record.rejected == [1])
}

@Test func trackingCancellationPropagatesWithoutReportingOrdinaryFailure() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("fixture"))
    let stream = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(1))
    stream.continuation.yield(
        OutputEnvelope(
            source: .visionPerception, context: input.context,
            output: .nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "NexArm", module: "", function: "aim")))),
            taskScope: input.taskScope))
    stream.continuation.finish()
    await #expect(throws: CancellationError.self) {
        try await IndependentOutputWorkflow.consumeOutputs(stream.stream) { _ in throw CancellationError() }
    }
}

@Test func failedGenerationJoinsNativeWorkAndAcceptsNextInputAcrossRoundSeals() async throws {
    let session = UUID().uuidString
    let failedInput = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("failed reply"))
    let nextInput = AgentInput(id: UUID().uuidString, sessionID: session, payload: .text("retry"))
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(8))
    let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let record = OutputRecord()
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: failedInput.context,
            output: .nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
            sequence: 1, roundID: UUID().uuidString, taskScope: failedInput.taskScope))
    let consumer = Task {
        try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
            if case .actionsSubmitted = envelope.output { return }
            if envelope.sequence == 1 {
                await record.accept(1)
                started.continuation.yield(())
                do { try await Task.sleep(for: .seconds(3)) } catch {
                    await record.reject(1)
                    throw error
                }
            } else {
                try Task.checkCancellation()
                if envelope.sequence == 2 { #expect(await record.rejected == [1]) }
                await record.accept(envelope.sequence)
            }
        }
    }
    var startup = started.stream.makeAsyncIterator()
    _ = await startup.next()
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: failedInput.context, output: .control("agent.error:fixture"), sequence: 2,
            taskScope: failedInput.taskScope))
    for (callSequence, sealSequence) in [(UInt64(3), UInt64(4)), (5, 6)] {
        let round = UUID().uuidString
        outputs.continuation.yield(
            OutputEnvelope(
                source: .assistant, context: nextInput.context,
                output: .nodeRequest(
                    NodeInvocation(
                        id: UUID().uuidString,
                        request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
                sequence: callSequence, roundID: round, taskScope: nextInput.taskScope))
        outputs.continuation.yield(
            OutputEnvelope(
                source: .assistant, context: nextInput.context, output: .roundFinished(round),
                sequence: sealSequence, roundID: round, taskScope: nextInput.taskScope))
    }
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: nextInput.context, output: .control("agent.finished"), sequence: 7,
            taskScope: nextInput.taskScope))
    outputs.continuation.finish()
    try await consumer.value
    let accepted = await record.accepted
    #expect(accepted.prefix(2) == [1, 2])
    #expect(accepted.sorted() == [1, 2, 3, 4, 5, 6, 7])
    for (call, seal) in [(UInt64(3), UInt64(4)), (5, 6)] {
        #expect(accepted.filter { $0 == call || $0 == seal } == [call, seal])
    }
    #expect(await record.rejected == [1])
}

private actor ProtocolDispatchGate {
    private var suspended: [AsyncStream<Void>.Continuation] = []
    private(set) var active = 0
    private(set) var maximum = 0
    private(set) var accepted: [UInt64] = []
    let events = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingOldest(32))

    func dispatch(_ sequence: UInt64, hold: Bool) async throws {
        accepted.append(sequence)
        if !hold {
            events.continuation.yield(sequence)
            return
        }
        let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
        suspended.append(release.continuation)
        active += 1
        maximum = max(maximum, active)
        events.continuation.yield(sequence)
        defer { active -= 1 }
        await withTaskCancellationHandler {
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        } onCancel: {
            release.continuation.finish()
        }
        try Task.checkCancellation()
    }

    func release() {
        for continuation in suspended {
            continuation.yield(())
            continuation.finish()
        }
        suspended.removeAll()
    }
}

@Test(.timeLimit(.minutes(1))) func busyToolRequestsDoNotBlockActionOrWaitAdmission() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString,
        payload: .text("independent protocols"))
    let round = UUID().uuidString
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(16))
    let gate = ProtocolDispatchGate()
    for sequence in UInt64(1)...5 {
        let path = sequence == 5 ? "Fixture.IO.operation1" : "Fixture.IO.operation\(sequence)"
        outputs.continuation.yield(
            OutputEnvelope(
                source: .assistant, context: input.context,
                output: .nodeRequest(
                    NodeInvocation(
                        id: UUID().uuidString, request: .init(actionPath: try #require(ActionIdentifier(path: path))))),
                sequence: sequence, roundID: round, taskScope: input.taskScope))
    }
    for (sequence, output) in [
        (
            UInt64(6),
            AgentOutput.actionCall(
                .init(actionPath: .init(domain: "System", module: "", function: "wait"), scope: .start))
        ),
        (
            7,
            .actionCall(
                ActionCall(
                    actionPath: .init(domain: "Expression", module: "", function: "express"))
            )
        ),
        (8, .actionCall(.init(actionPath: .init(domain: "System", module: "", function: "wait"), scope: .end))),
        (9, .roundFinished(round)),
        (10, .control("agent.finished")),
    ] {
        outputs.continuation.yield(
            OutputEnvelope(
                source: .assistant, context: input.context, output: output, sequence: sequence, roundID: round,
                taskScope: input.taskScope))
    }
    outputs.continuation.finish()
    let consumer = Task {
        try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
            if case .actionsSubmitted = envelope.output { return }
            try await gate.dispatch(envelope.sequence, hold: envelope.sequence <= 4)
        }
    }
    var events = gate.events.stream.makeAsyncIterator()
    var seen: Set<UInt64> = []
    while seen.intersection([1, 2, 3, 4, 5, 6, 7, 8]).count < 8 {
        seen.insert(try #require(await events.next()))
    }
    #expect(await gate.active == 4)
    #expect(!(await gate.accepted).contains(9))
    #expect((await gate.accepted).filter { (6...8).contains($0) } == [6, 7, 8])
    await gate.release()
    try await consumer.value
    #expect(await gate.maximum == 4)
    #expect((await gate.accepted).filter { $0 >= 9 }.sorted() == [9, 10])
}

@Test(.timeLimit(.minutes(1))) func suspendedActionAdmissionDoesNotBlockToolsAndSealJoinsBoth() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString,
        payload: .text("slow action admission"))
    let round = UUID().uuidString
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(4))
    let gate = ProtocolDispatchGate()
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .actionCall(
                ActionCall(
                    actionPath: .init(domain: "Expression", module: "", function: "express"))
            ),
            sequence: 1, roundID: round, taskScope: input.taskScope))
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
            sequence: 2, roundID: round, taskScope: input.taskScope))
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .roundFinished(round), sequence: 3, roundID: round,
            taskScope: input.taskScope))
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .control("agent.finished"), sequence: 4,
            taskScope: input.taskScope))
    outputs.continuation.finish()
    let consumer = Task {
        try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
            if case .actionsSubmitted = envelope.output { return }
            try await gate.dispatch(envelope.sequence, hold: envelope.sequence == 1)
        }
    }
    var events = gate.events.stream.makeAsyncIterator()
    var seen: Set<UInt64> = []
    while seen.count < 2 { seen.insert(try #require(await events.next())) }
    #expect(seen == [1, 2])
    #expect(!(await gate.accepted).contains(3))
    await gate.release()
    try await consumer.value
    #expect((await gate.accepted).suffix(2).sorted() == [3, 4])
}

@Test(.timeLimit(.minutes(1))) func independentConsumersCancelAndJoinBothBranches() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString,
        payload: .text("cancel independent branches"))
    let round = UUID().uuidString
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(2))
    let gate = ProtocolDispatchGate()
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .actionCall(
                ActionCall(
                    actionPath: .init(domain: "Expression", module: "", function: "express"))
            ),
            sequence: 1, roundID: round, taskScope: input.taskScope))
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
            sequence: 2, roundID: round, taskScope: input.taskScope))
    let consumer = Task {
        try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
            if case .actionsSubmitted = envelope.output { return }
            try await gate.dispatch(envelope.sequence, hold: true)
        }
    }
    var events = gate.events.stream.makeAsyncIterator()
    _ = await events.next()
    _ = await events.next()
    consumer.cancel()
    await #expect(throws: CancellationError.self) { try await consumer.value }
    #expect(await gate.active == 0)
    outputs.continuation.finish()
}

@Test func nativeBurstBeyondSixteenJoinsEveryCallBeforeDispatchingRoundSeal() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("native overflow"))
    let round = UUID().uuidString
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(18))
    for sequence in UInt64(1)...17 {
        outputs.continuation.yield(
            OutputEnvelope(
                source: .assistant, context: input.context,
                output: .nodeRequest(
                    NodeInvocation(
                        id: UUID().uuidString,
                        request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
                sequence: sequence, roundID: round, taskScope: input.taskScope))
    }
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .roundFinished(round), sequence: 18, roundID: round,
            taskScope: input.taskScope))
    outputs.continuation.finish()
    let record = OutputRecord()
    try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
        if case .actionsSubmitted = envelope.output { return }
        await record.accept(envelope.sequence)
    }
    let accepted = await record.accepted
    #expect(Set(accepted) == Set(UInt64(1)...18))
    #expect(accepted.last == 18)

}

@Test(.timeLimit(.minutes(1))) func protocolDispatchFailureCancelsSiblingWithoutWaitingForMoreModelOutput()
    async throws
{
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString,
        payload: .text("failed protocol dispatch"))
    let round = UUID().uuidString
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(2))
    let gate = ProtocolDispatchGate()
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .actionCall(
                ActionCall(
                    actionPath: .init(domain: "Expression", module: "", function: "express"))
            ),
            sequence: 1, roundID: round, taskScope: input.taskScope))
    let consumer = Task {
        try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
            if case .actionsSubmitted = envelope.output { return }
            if envelope.sequence == 2 { throw TrackingUnavailable.offline }
            try await gate.dispatch(envelope.sequence, hold: true)
        }
    }
    var events = gate.events.stream.makeAsyncIterator()
    _ = await events.next()
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context,
            output: .nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
            sequence: 2, roundID: round, taskScope: input.taskScope))
    // Keep the producer open: the failing consumer must wake the owner on its own.
    await #expect(throws: TrackingUnavailable.offline) { try await consumer.value }
    #expect(await gate.active == 0)
    outputs.continuation.finish()
}

@Test(.timeLimit(.minutes(1))) func hostCancellationJoinsHeldProtocolsBeforeNextRound() async throws {
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("cancel reply"))
    let next = AgentInput(id: UUID().uuidString, sessionID: input.sessionID, payload: .text("next reply"))
    let round = UUID().uuidString
    let outputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(8))
    let gate = ProtocolDispatchGate()
    for (sequence, output) in [
        (
            UInt64(1),
            AgentOutput.nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read"))))
        ),
        (
            2,
            .actionCall(
                ActionCall(
                    actionPath: .init(domain: "Expression", module: "", function: "express"))
            )
        ),
    ] {
        outputs.continuation.yield(
            OutputEnvelope(
                source: .assistant, context: input.context, output: output, sequence: sequence, roundID: round,
                taskScope: input.taskScope))
    }
    let consumer = Task {
        try await AssistantGenerationTransport.consume(outputs.stream) { envelope in
            if case .actionsSubmitted = envelope.output { return }
            if envelope.sequence == 3 { #expect(await gate.active == 0) }
            try await gate.dispatch(envelope.sequence, hold: envelope.sequence <= 2)
        }
    }
    var events = gate.events.stream.makeAsyncIterator()
    _ = await events.next()
    _ = await events.next()
    #expect(await gate.active == 2)
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: input.context, output: .control("agent.cancelled"), sequence: 3,
            roundID: round, taskScope: input.taskScope))
    let nextRound = UUID().uuidString
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: next.context,
            output: .nodeRequest(
                NodeInvocation(
                    id: UUID().uuidString,
                    request: .init(actionPath: .init(domain: "Fixture", module: "", function: "read")))),
            sequence: 4, roundID: nextRound, taskScope: next.taskScope))
    outputs.continuation.yield(
        OutputEnvelope(
            source: .assistant, context: next.context, output: .control("agent.finished"), sequence: 5,
            roundID: nextRound, taskScope: next.taskScope))
    outputs.continuation.finish()
    try await consumer.value
    #expect(await gate.active == 0)
    #expect((await gate.accepted).suffix(3).first == 3)
    #expect((await gate.accepted).suffix(2).sorted() == [4, 5])
}
