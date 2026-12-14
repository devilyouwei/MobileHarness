import Foundation
import FunctionContracts
import Synchronization
import Testing

@testable import Agents

@MainActor private final class TriggerStateFixture {
    let enabledPath = ActionIdentifier(domain: "Example", module: "", function: "enabled")
    let readyPath = ActionIdentifier(domain: "Example", module: "", function: "ready")
    let enabledChanges = ActionStateChanges()
    let readyChanges = ActionStateChanges()
    let registry = ActionStateObservationRegistry()
    var ready = true
    var enabled = false
    var readCount = 0
    var beforeRead: (@MainActor () async -> Void)?

    func read(_ path: ActionIdentifier) async throws -> MultimodalContextSnapshot {
        readCount += 1
        await beforeRead?()
        return try ActionStateProjection.snapshot(path == enabledPath ? enabled : ready)
    }

    func observe(_ paths: Set<ActionIdentifier>) throws -> ActionStateObservation {
        let states = [(enabledPath, enabledChanges), (readyPath, readyChanges)].map { path, source in
            BoundAppState(
                translations: [:], declaration: .init(path: path, doc: "", schema: .boolean),
                read: { try await self.read(path) }, changeSource: source)
        }
        let app = try ActionCapabilityNode(path: "Example", summary: "", states: states)
        let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "", children: [app]))
        return try registry.observe(paths, in: directory)
    }

    func rule(window: (@Sendable (Date) -> DateInterval?)? = nil, work: @escaping AgentTriggerWork)
        -> AgentTriggerRule
    {
        let enabled = enabledPath
        let ready = readyPath
        return .init(
            id: "record", observedPaths: [enabled, ready], maximumWait: 2, window: window,
            matches: { sample in
                try sample.value(Bool.self, at: enabled) && sample.value(Bool.self, at: ready)
            }, run: work)
    }
}

private actor ManualTriggerClock {
    private nonisolated let value = Mutex(Date(timeIntervalSince1970: 1_000))
    private var waiters: [UUID: (Date, CheckedContinuation<Void, any Error>)] = [:]
    nonisolated var date: Date { value.withLock { $0 } }
    nonisolated var clock: AgentTriggerClock {
        .init(now: { self.date }, sleepUntil: { try await self.sleep(until: $0) })
    }

    func advance(_ seconds: TimeInterval) {
        let now = value.withLock { time in
            time.addTimeInterval(seconds)
            return time
        }
        for (id, waiter) in Array(waiters) where waiter.0 <= now {
            waiters[id] = nil
            waiter.1.resume()
        }
    }

    private func sleep(until date: Date) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if self.date >= date {
                    continuation.resume()
                } else {
                    waiters[id] = (date, continuation)
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) { waiters.removeValue(forKey: id)?.1.resume(throwing: CancellationError()) }
}

private actor TriggerAdmissions {
    private var unavailable = true
    private(set) var attempts: [UUID] = []
    private(set) var completed: [UUID] = []
    func allow() { unavailable = false }
    func record(_ id: UUID) { completed.append(id) }
    func admit(_ invocation: AgentTriggerInvocation, work: AgentTriggerWork) async throws -> AgentTriggerAdmission {
        attempts.append(invocation.occurrenceID)
        guard !unavailable, invocation.canStart() else { return .busy }
        try await work(invocation)
        return .accepted
    }
}

@MainActor private func awaitTrigger(_ condition: @MainActor () async -> Bool) async throws {
    for _ in 0..<250 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(4))
    }
    throw TriggerTestFailure.timeout
}

private enum TriggerTestFailure: Error { case timeout }

private actor TriggerReadBarrier {
    private var continuation: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { continuation != nil }

    func suspend() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

@Test @MainActor func busyTriggerRereadsBothStatesAndAdmitsOnce() async throws {
    let fixture = TriggerStateFixture()
    let clock = ManualTriggerClock()
    let admissions = TriggerAdmissions()
    let rule = fixture.rule { await admissions.record($0.occurrenceID) }
    let runtime = try AgentTriggerRuntime(
        rules: [rule], read: fixture.read, observe: fixture.observe, clock: clock.clock, admit: admissions.admit)
    try await runtime.start()
    defer { runtime.invalidate() }
    try await awaitTrigger { fixture.readCount == 2 }

    fixture.enabled = true
    fixture.enabledChanges.publish()
    try await awaitTrigger { await admissions.attempts.count == 1 }
    let reads = fixture.readCount
    await admissions.allow()
    await clock.advance(0.5)
    try await awaitTrigger { await admissions.completed.count == 1 }
    let attempts = await admissions.attempts
    #expect(attempts.count == 2 && Set(attempts).count == 1)
    #expect(fixture.readCount == reads + 2)
    fixture.readyChanges.publish()
    try await awaitTrigger { fixture.readCount == reads + 4 }
    #expect(await admissions.completed.count == 1)
    await runtime.stop()
}

@Test @MainActor func scheduledTriggerWakesWithoutStateChangesAndDropsExpiredCandidate() async throws {
    let fixture = TriggerStateFixture()
    fixture.enabled = true
    let clock = ManualTriggerClock()
    let admissions = TriggerAdmissions()
    let start = clock.date.addingTimeInterval(5)
    let window = DateInterval(start: start, duration: 3)
    let rule = fixture.rule(
        window: { $0 < window.end ? window : nil },
        work: { await admissions.record($0.occurrenceID) })
    let runtime = try AgentTriggerRuntime(
        rules: [rule], read: fixture.read, observe: fixture.observe, clock: clock.clock, admit: admissions.admit)
    try await runtime.start()
    defer { runtime.invalidate() }
    await clock.advance(5)
    try await awaitTrigger { await admissions.attempts.count == 1 }
    await clock.advance(2.5)
    let reads = fixture.readCount
    fixture.readyChanges.publish()
    try await awaitTrigger { fixture.readCount > reads }
    await admissions.allow()
    await runtime.stop()
    let beforeResume = fixture.readCount
    try await runtime.start()
    try await awaitTrigger { fixture.readCount >= beforeResume + 2 }
    await runtime.stop()
    #expect(await admissions.attempts.count == 1)
    #expect(await admissions.completed.isEmpty)
}

@Test @MainActor func triggerWaitAbandonsMatchWhenLatestStateIsFalse() async throws {
    let fixture = TriggerStateFixture()
    let clock = ManualTriggerClock()
    let admissions = TriggerAdmissions()
    let rule = fixture.rule { await admissions.record($0.occurrenceID) }
    let runtime = try AgentTriggerRuntime(
        rules: [rule], read: fixture.read, observe: fixture.observe, clock: clock.clock, admit: admissions.admit)
    try await runtime.start()
    defer { runtime.invalidate() }
    try await awaitTrigger { fixture.readCount == 2 }
    fixture.enabled = true
    fixture.enabledChanges.publish()
    try await awaitTrigger { await admissions.attempts.count == 1 }
    fixture.ready = false
    let reads = fixture.readCount
    fixture.readyChanges.publish()
    await clock.advance(0.5)
    try await awaitTrigger { fixture.readCount >= reads + 2 }
    await admissions.allow()
    #expect(await admissions.completed.isEmpty)
    await runtime.stop()
}

@Test @MainActor func foregroundLossFencesAStateReadThatCompletesLate() async throws {
    let fixture = TriggerStateFixture()
    let clock = ManualTriggerClock()
    let admissions = TriggerAdmissions()
    await admissions.allow()
    let rule = fixture.rule { await admissions.record($0.occurrenceID) }
    let runtime = try AgentTriggerRuntime(
        rules: [rule], read: fixture.read, observe: fixture.observe, clock: clock.clock, admit: admissions.admit)
    try await runtime.start()
    defer { runtime.invalidate() }
    try await awaitTrigger { fixture.readCount == 2 }

    let barrier = TriggerReadBarrier()
    fixture.beforeRead = {
        fixture.beforeRead = nil
        await barrier.suspend()
    }
    fixture.enabled = true
    fixture.enabledChanges.publish()
    try await awaitTrigger { await barrier.isWaiting }
    runtime.invalidate()
    await barrier.release()
    await runtime.stop()
    #expect(await admissions.attempts.isEmpty)

    let beforeResume = fixture.readCount
    try await runtime.start()
    try await awaitTrigger { fixture.readCount >= beforeResume + 2 }
    await runtime.stop()
    #expect(await admissions.attempts.isEmpty)
}
