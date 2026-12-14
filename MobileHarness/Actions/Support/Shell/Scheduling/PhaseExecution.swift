import Foundation
import FunctionContracts

/// Running, settling and discarding phases, plus instance controls and passive execution observation.
extension ChannelScheduler {
    // MARK: Running

    func run(_ phase: ScheduledPhase) {
        guard let state = scopes[phase.route.scope] else { preconditionFailure("Phase outlived its scope") }
        let id = phase.id
        let invocation = phase.invocation
        let boundary = phase.boundary
        let kind = phase.route.kind
        let resources = phase.route.resources
        let capabilities = invocation.prepared?.descriptor.controlCapabilities ?? []
        let controlRuntime = invocation.owner.flatMap { owner in
            capabilities.isEmpty
                ? nil
                : ActionControlRuntime(
                    owner: owner, envelope: invocation.envelope, capabilities: capabilities,
                    deliver: deliverControl, cancelExecution: { [weak self] in await self?.cancelExecution(id) })
        }
        controlRuntimes[invocation.executionID] = controlRuntime
        let needsPauseRegistration =
            capabilities.contains(ActionControl.Command.pause.rawValue)
            || capabilities.contains(ActionControl.Command.resume.rawValue)
        let prefix = state.lifetime.uuidString + "/"
        let tag = ActionTagRuntime(
            boundary: boundary, owner: prefix + invocation.executionID,
            ancestors: phase.route.tagAncestors.map { prefix + $0 })
        let task = Task {
            var outcome: PhaseOutcome
            var started = false
            do {
                try Task.checkCancellation()
                guard let ticket = invocation.prepared else { throw ActionExecutionError.invalidInvocation }
                try invocation.execution.checkDependencies(ticket.dependencies)
                started = true
                self.executionTransition(invocation.executionID, to: .running)
                if boundary != .end {
                    self.diagnostics.record(invocation, kind: kind, phase: .started, effect: .unknown)
                    if !needsPauseRegistration || controlRuntime == nil {
                        self.resultLedger.started(invocation)
                        self.startResultDelivery()
                    }
                }
                let executor = self.executor
                let coordinator = self.resources
                let registration: (@Sendable (any ActionPauseControl) async throws -> Void)? =
                    if needsPauseRegistration, let controlRuntime {
                        { try await self.registerControl($0, runtime: controlRuntime, invocation: invocation) }
                    } else {
                        nil
                    }
                let completion = try await ActionTagRuntime.$current.withValue(tag) {
                    try await ActionControlRegistration.$register.withValue(registration) {
                        if !resources.isEmpty, let coordinator {
                            return try await coordinator.run(
                                resources: resources, owner: invocation.owner, lease: invocation.lease,
                                scheduled: true
                            ) { try await executor.execute(ticket) }
                        }
                        return try await executor.execute(ticket)
                    }
                }
                if !completion.hasExecutionFailure { try Task.checkCancellation() }
                outcome = .success(completion)
            } catch {
                if let reported = error as? any ActionReportProviding {
                    outcome = .success(.report(reported.actionReport))
                } else {
                    outcome = .failure(error)
                }
            }
            outcome = await Self.mergingStoredReport(of: invocation, into: outcome)
            if let ticket = invocation.prepared { await self.executor.discard(ticket) }
            if let controlRuntime { await self.finishControl(controlRuntime, executionID: invocation.executionID) }
            self.phaseFinished(id, outcome: outcome, started: started)
        }
        executions[id] = Execution(phase: phase, task: task)
    }

    /// Child entries recorded by the handler complete a thrown or reported outcome.
    private static func mergingStoredReport(of invocation: ScheduledAction, into outcome: PhaseOutcome) async
        -> PhaseOutcome
    {
        guard let report = await invocation.results.snapshot() else { return outcome }
        switch outcome {
        case .failure(let error):
            return .success(.report(report.recordingFailure(error)))
        case .success(.report):
            // The executor already merged stored children with the terminal error/deadline.
            // Re-reading the older store must not erase terminal entries or its captured cause.
            return outcome
        case .success(.value) where !report.hasFailures && !report.isCancelled:
            return outcome  // Successful child evidence must not replace the final business receipt.
        case .success:
            return .success(.report(report))
        }
    }

    // MARK: Settlement

    func phaseFinished(_ id: UUID, outcome: PhaseOutcome, started: Bool) {
        guard let phase = executions.removeValue(forKey: id)?.phase else { return }
        tree.finish(phase)
        let key = phase.route.scope
        guard let state = scopes[key] else {
            schedule()
            return
        }
        if phase.isBoundaryPhase { state.boundaryPhases -= 1 }
        switch (phase.boundary, phase.frame) {
        case (.start, let frame?):
            // A cancelled start may already have installed its effect. End owns idempotent cleanup.
            frame.opening = outcome.failed ? .failed(outcome) : .succeeded
            if outcome.failed {
                releaseClose(of: frame, in: state)
                discardDoomedPhases(in: state, key: key)
            }
        case (.end, let frame?):
            tree.releaseDestination(of: phase)
            state.frames.removeAll { $0 === frame }
            retire(
                phase, terminal: PhaseTerminal(pairOutcome(frame, close: outcome, state: state), started: started),
                in: state)
        default:
            tree.releaseDestination(of: phase)
            retire(phase, terminal: PhaseTerminal(outcome, started: started), in: state)
        }
        afterSettlement(of: key, state: state)
    }

    /// The pair reports once: a failed close marks cleanup unconfirmed and keeps the opening failure primary.
    private func pairOutcome(_ frame: PairFrame, close outcome: PhaseOutcome, state: ScopeState) -> PhaseOutcome {
        let openingFailure: PhaseOutcome? = if case .failed(let failure) = frame.opening { failure } else { nil }
        if outcome.failed {
            let cleanup = outcome.report
            let primary = openingFailure?.report
            let description = [primary?.failureDescription, cleanup.failureDescription].compactMap { $0 }
                .joined(separator: " / ")
            return .success(
                .report((primary ?? cleanup).withExecutionFailure(.cleanupUnconfirmed, description: description)))
        }
        if let openingFailure { return openingFailure }
        if state.failure != nil { return .failure(CancellationError()) }
        return outcome
    }

    /// Settles one logical call: projects its terminal and returns its body unit to the enclosing pair.
    private func retire(_ phase: ScheduledPhase, terminal: PhaseTerminal, in state: ScopeState) {
        let invocation = phase.invocation
        if let error = terminal.cleanupError { state.cleanupErrors.append(error) }
        executionTransition(
            invocation.executionID, to: terminal.executionPhase, completion: terminal.completion,
            failure: terminal.executionFailure, failureDescription: terminal.failureDescription)
        (invocation.results as? NodeOutput)?.finish(
            status: terminal.status, completion: terminal.completion, failure: terminal.failureDescription)
        resultLedger.complete(
            invocation, status: terminal.status, effect: terminal.effect, completion: terminal.completion,
            failure: terminal.resultFailure)
        diagnostics.record(
            invocation, kind: phase.route.kind, phase: terminal.diagnosticPhase, effect: terminal.diagnosticEffect)
        notifyBatchWaiters()
        phase.enclosing?.openBody -= 1
        state.unsettled -= 1
    }

    private func afterSettlement(of key: SchedulingKey, state: ScopeState) {
        if state.failure != nil { unwind(state, key: key) }
        schedule()
        finalizeIfReady(key)
        startResultDelivery()
    }

    /// Disposes a phase that never ran. A discarded opening takes its reserved close with it.
    func discard(_ phase: ScheduledPhase, in state: ScopeState) {
        guard phase.boundary != .end, disposals[phase.id] == nil else { return }
        var tickets = [phase.invocation.prepared].compactMap { $0 }
        if let frame = phase.frame {
            frame.opening = .discarded
            if frame.closeReleased {
                _ = tree.remove { $0.id == frame.closeID }
                frame.closeReleased = false
                state.boundaryPhases -= 1
            }
            if let close = frame.close.prepared { tickets.append(close) }
        }
        let key = phase.route.scope
        if phase.frame != nil { discardDoomedPhases(in: state, key: key) }
        disposals[phase.id] = Task {
            for ticket in tickets { await executor.discard(ticket) }
            disposals[phase.id] = nil
            if phase.isBoundaryPhase { state.boundaryPhases -= 1 }
            if let frame = phase.frame { state.frames.removeAll { $0 === frame } }
            retire(phase, terminal: .discarded, in: state)
            afterSettlement(of: key, state: state)
        }
    }

    // MARK: Instance control

    public func control(_ control: ActionControl, owner: ExecutionOwner) async -> ActionControlReceipt? {
        if let runtime = controlRuntimes[control.executionID], runtime.owner == owner {
            if closingControls[control.executionID] != nil { return .init(control, status: .alreadyFinished) }
            return await runtime.submit(control)
        }
        if finishedControlOwners.contains(where: { $0.executionID == control.executionID && $0.owner == owner }) {
            return .init(control, status: .alreadyFinished)
        }
        let running = executions.values.contains {
            $0.phase.executionID == control.executionID && $0.phase.invocation.owner == owner
        }
        return .init(control, status: running ? .unsupported : .unavailable)
    }

    private func registerControl(
        _ pauseControl: any ActionPauseControl, runtime: ActionControlRuntime, invocation: ScheduledAction
    ) async throws {
        try await runtime.register(pauseControl)
        try Task.checkCancellation()
        resultLedger.started(invocation)
        startResultDelivery()
    }

    private func finishControl(_ runtime: ActionControlRuntime, executionID: String) async {
        await closingControls[executionID]?.value
        await runtime.finish()
        closingControls[executionID] = nil
        controlRuntimes[executionID] = nil
        if finishedControlOwners.count == ExecutionLimits.Scheduling.finishedControlOwners {
            finishedControlOwners.removeFirst()
        }
        finishedControlOwners.append((executionID, runtime.owner))
    }

    private func cancelExecution(_ id: UUID) {
        guard let execution = executions[id] else { return }
        executionTransition(execution.phase.executionID, to: .cancelling)
        execution.task.cancel()
    }

    // MARK: Passive observation

    /// Full snapshots coalesce safely: a slow observer never blocks execution or needs delta replay.
    public func observeExecutions() throws -> AsyncStream<ActionExecutionSnapshot> {
        guard executionObservers.count < ExecutionLimits.Observation.executionObservers else {
            throw ObservationError.capacityExceeded
        }
        let id = UUID().uuidString
        let pair = AsyncStream<ActionExecutionSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.yield(executionLedger.snapshot())
        if isShutdown {
            pair.continuation.finish()
        } else {
            executionObservers[id] = pair.continuation
            pair.continuation.onTermination = { [weak self] _ in
                Task { await self?.removeExecutionObserver(id) }
            }
        }
        return pair.stream
    }

    public func executionSnapshot() -> ActionExecutionSnapshot { executionLedger.snapshot() }

    private func removeExecutionObserver(_ id: String) { executionObservers.removeValue(forKey: id) }

    func publishExecutions() {
        guard onExecutionSnapshot != nil || !executionObservers.isEmpty else { return }
        let snapshot = executionLedger.snapshot()
        onExecutionSnapshot?(snapshot)
        for observer in executionObservers.values { observer.yield(snapshot) }
    }

    func executionTransition(
        _ id: String, to phase: ActionExecutionRecord.Phase,
        completion: ActionCompletion? = nil, failure: ActionExecutionRecord.Failure? = nil,
        failureDescription: String? = nil
    ) {
        if executionLedger.transition(
            id, to: phase, completion: completion, failure: failure, failureDescription: failureDescription)
        {
            publishExecutions()
        }
    }
}
