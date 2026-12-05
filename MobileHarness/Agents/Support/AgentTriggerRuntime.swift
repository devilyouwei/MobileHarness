import Foundation
import FunctionContracts
import Synchronization

enum AgentTriggerAdmission: Equatable, Sendable {
    case accepted
    case busy
}

struct AgentTriggerSample: Sendable {
    let time: Date
    let states: [ActionIdentifier: MultimodalContextSnapshot]

    func value<Value: Decodable>(_ type: Value.Type, at path: ActionIdentifier) throws -> Value {
        guard let snapshot = states[path] else { throw ActionStateObservationError.unknownState(path) }
        return try JSONDecoder().decode(type, from: snapshot.facts)
    }
}

struct AgentTriggerInvocation: Sendable {
    let ruleID: String
    let occurrenceID: UUID
    let sample: AgentTriggerSample
    let canStart: @Sendable () -> Bool
}

typealias AgentTriggerWork = @Sendable (AgentTriggerInvocation) async throws -> Void
typealias AgentTriggerAdmit = @Sendable (AgentTriggerInvocation, AgentTriggerWork) async throws -> AgentTriggerAdmission

struct AgentTriggerRule: Sendable {
    let id: String
    let observedPaths: Set<ActionIdentifier>
    var readPaths: Set<ActionIdentifier> = []
    var maximumWait: TimeInterval = 15
    /// Returns the current or next half-open window for the supplied wall clock.
    var window: (@Sendable (Date) -> DateInterval?)?
    let matches: @Sendable (AgentTriggerSample) throws -> Bool
    let run: AgentTriggerWork
}

struct AgentTriggerClock: Sendable {
    var now: @Sendable () -> Date = { Date() }
    var sleepUntil: @Sendable (Date) async throws -> Void = { deadline in
        try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
    }
}

/// Owns the subscription, timer and pending match for each foreground rule.
@MainActor final class AgentTriggerRuntime {
    enum Failure: Error, Equatable {
        case invalidRules
        case invalidWindow(String)
    }

    private struct Candidate {
        let id = UUID()
        let deadline: Date
        var nextAttempt: Date
    }

    private struct Evaluation {
        var previousMatch: Bool?
        var pending: Candidate?
    }

    private let rules: [AgentTriggerRule]
    private let read: @MainActor @Sendable (ActionIdentifier) async throws -> MultimodalContextSnapshot
    private let observe: @MainActor @Sendable (Set<ActionIdentifier>) throws -> ActionStateObservation
    private let clock: AgentTriggerClock
    private let admit: AgentTriggerAdmit
    private let report: @MainActor @Sendable (String, any Error) -> Void
    private nonisolated let foreground = Mutex<UUID?>(nil)
    private var request: UUID?
    private var workers: [UUID: Task<Void, Never>] = [:]
    private var observations: [ActionStateObservation] = []
    private var offeredWindows: [String: Date] = [:]

    init(
        rules: [AgentTriggerRule],
        read: @escaping @MainActor @Sendable (ActionIdentifier) async throws -> MultimodalContextSnapshot,
        observe: @escaping @MainActor @Sendable (Set<ActionIdentifier>) throws -> ActionStateObservation,
        clock: AgentTriggerClock = .init(),
        admit: @escaping AgentTriggerAdmit,
        report: @escaping @MainActor @Sendable (String, any Error) -> Void = { _, _ in }
    ) throws {
        guard rules.count <= 32, Set(rules.map(\.id)).count == rules.count,
            rules.allSatisfy({
                ActionIdentifier.validName($0.id, allowDots: false)
                    && $0.maximumWait.isFinite && $0.maximumWait > 0
                    && $0.observedPaths.union($0.readPaths).count <= 64
                    && (!$0.observedPaths.isEmpty || $0.window != nil)
            })
        else { throw Failure.invalidRules }
        self.rules = rules
        self.read = read
        self.observe = observe
        self.clock = clock
        self.admit = admit
        self.report = report
    }

    func start() async throws {
        guard request == nil, !rules.isEmpty else { return }
        let generation = UUID()
        request = generation
        await joinWorkers()
        guard request == generation else { return }
        do {
            try Task.checkCancellation()
            var bindings: [(AgentTriggerRule, ActionStateObservation?)] = []
            for rule in rules {
                let observation = try rule.observedPaths.isEmpty ? nil : observe(rule.observedPaths)
                if let observation { observations.append(observation) }
                bindings.append((rule, observation))
            }
            foreground.withLock { $0 = generation }
            for (rule, observation) in bindings {
                workers[UUID()] = Task { await self.run(rule, observation: observation, generation: generation) }
            }
        } catch {
            invalidate()
            throw error
        }
    }

    func invalidate() {
        request = nil
        foreground.withLock { $0 = nil }
        for observation in observations { observation.cancel() }
        observations.removeAll()
        for worker in workers.values { worker.cancel() }
    }

    func stop() async {
        invalidate()
        await joinWorkers()
    }

    private func joinWorkers() async {
        let previous = workers
        for (id, worker) in previous {
            await worker.value
            workers[id] = nil
        }
    }

    private func run(_ rule: AgentTriggerRule, observation: ActionStateObservation?, generation: UUID) async {
        let wake = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let listener = observation.map { observation in
            Task { @MainActor in
                for await _ in observation.changes { wake.continuation.yield() }
                wake.continuation.finish()
            }
        }
        wake.continuation.yield()
        var evaluation = Evaluation()
        var timer: Task<Void, Never>?
        var scheduled: Date?
        for await _ in wake.stream {
            guard !Task.isCancelled, request == generation else { break }
            let deadline = await evaluate(rule, observation: observation, generation: generation, state: &evaluation)
            guard !Task.isCancelled, request == generation else { break }
            if scheduled != deadline || deadline.map({ $0 <= clock.now() }) == true {
                timer?.cancel()
                await timer?.value
                scheduled = deadline
                timer = deadline.map { deadline in
                    Task { [clock, report] in
                        do {
                            while clock.now() < deadline {
                                try await clock.sleepUntil(deadline)
                                try Task.checkCancellation()
                            }
                            try Task.checkCancellation()
                            wake.continuation.yield()
                        } catch is CancellationError {
                        } catch {
                            report(rule.id, error)
                            wake.continuation.finish()
                        }
                    }
                }
            }
        }
        wake.continuation.finish()
        observation?.cancel()
        listener?.cancel()
        timer?.cancel()
        await listener?.value
        await timer?.value
    }

    private func evaluate(
        _ rule: AgentTriggerRule, observation: ActionStateObservation?, generation: UUID, state: inout Evaluation
    ) async -> Date? {
        let start = clock.now()
        let window = rule.window?(start)
        if rule.window != nil {
            guard let window else { return nil }
            guard window.duration > 0, window.end > start else {
                report(rule.id, Failure.invalidWindow(rule.id))
                return nil
            }
            if window.start > start {
                state.pending = nil
                return window.start
            }
        }
        let observedRevision = observation?.revision
        var nextWake = window?.end
        do {
            var snapshots: [ActionIdentifier: MultimodalContextSnapshot] = [:]
            for path in rule.observedPaths.union(rule.readPaths).sorted(by: { $0.description < $1.description }) {
                try Task.checkCancellation()
                snapshots[path] = try await read(path)
            }
            try Task.checkCancellation()
            guard request == generation, observation?.isCancelled != true,
                observedRevision == observation?.revision
            else { return nextWake }
            let now = clock.now()
            if let window, now >= window.end { return nextWake }
            let sample = AgentTriggerSample(time: now, states: snapshots)
            let matches = try rule.matches(sample)
            let firstMatch: Bool
            if let window {
                firstMatch = matches && offeredWindows[rule.id].map { $0 < window.start } != false
                if firstMatch { offeredWindows[rule.id] = window.start }
            } else {
                firstMatch = matches && state.previousMatch == false
                state.previousMatch = matches
            }
            if firstMatch {
                let expiry = now.addingTimeInterval(rule.maximumWait)
                state.pending = Candidate(deadline: window.map { min($0.end, expiry) } ?? expiry, nextAttempt: now)
            }
            guard matches, var candidate = state.pending, now < candidate.deadline else {
                state.pending = nil
                return nextWake
            }
            if now < candidate.nextAttempt { return candidate.nextAttempt }
            let deadline = candidate.deadline
            let isCurrent: @Sendable () -> Bool = { [weak self, clock] in
                self?.foreground.withLock { $0 == generation } == true && clock.now() < deadline
                    && observation?.isCancelled != true && observation?.revision == observedRevision
            }
            let result = try await admit(
                .init(ruleID: rule.id, occurrenceID: candidate.id, sample: sample, canStart: isCurrent), rule.run)
            if result == .busy {
                candidate.nextAttempt = min(deadline, clock.now().addingTimeInterval(0.25))
                state.pending = candidate
                nextWake = candidate.nextAttempt
            } else {
                state.pending = nil
            }
        } catch is CancellationError {
            return nil
        } catch {
            state.pending = nil
            report(rule.id, error)
        }
        return nextWake
    }
}
