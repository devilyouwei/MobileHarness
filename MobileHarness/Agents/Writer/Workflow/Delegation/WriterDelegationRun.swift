import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    func launchWorker(_ request: Request, input: AgentInput, scope: AgentTaskScope, userInitiated: Bool = false) {
        // A delegation outlives the addressed send that admitted it and starts its own Gateway request chain.
        workers[scope.id] = Task.detached {
            await self.run(request, input: input, scope: scope, userInitiated: userInitiated)
        }
    }

    private func run(_ request: Request, input: AgentInput, scope: AgentTaskScope, userInitiated: Bool = false) async {
        await AgentPrompts.$language.withValue(request.language) {
            await runInLanguage(request, input: input, scope: scope, userInitiated: userInitiated)
        }
    }

    /// The terminal subtitle for a delegation, chosen from how its run ended.
    private func finalSubtitle(
        _ id: String, failure: (any Error)?, result: String,
        backgroundExpired: Bool, copy: AppLanguage
    ) -> String {
        if let question = failure as? WriterNeedsInput {
            return copy.format("Waiting for input · %@", question.question)
        } else if failure == nil {
            return result
        } else if backgroundExpired {
            return "Background work was interrupted. The draft was kept."
        } else if suspending.contains(id) {
            return "Writing paused. The draft was kept."
        } else if cancellationReasons[id] != nil {
            return "Generation stopped. The draft was kept."
        } else {
            return "Writing failed. The draft was kept."
        }
    }

    /// Runs one delegation's control loop. `trace` records the stage and model so a failure can be classified.
    private func executeWorkflow(
        _ request: Request, input: AgentInput, scope: AgentTaskScope, background: WriterBackgroundExecution?,
        preview: WriterPreview, diagnostics: WriterDiagnosticCapture, trace: inout WriterRunTrace
    ) async throws -> String {
        let copy = AppLanguage(preferredLanguage: request.language)
        try Task.checkCancellation()
        let goal = request.goal
        if eventSequences[scope.id] == nil {
            await island.begin(delegateID: scope.id, goal: goal)
            try Task.checkCancellation()
            eventSequences[scope.id] = 0
        }
        trace.stage = "Model setup"
        await island.update(delegateID: scope.id, phase: .running, step: "Preparing the writing model.")
        let acquired: ChatModel
        if let held = heldModels[scope.id] {
            acquired = held
        } else {
            acquired = try await model()
            heldModels[scope.id] = acquired
        }
        trace.model = acquired.modelName
        let selected = acquired.capability
        guard await selected.supportsToolCalls else { throw WriterFailure.unsupportedModel }
        let tools = try makeLayerTools(input: input, preview: preview, supportsImages: await selected.supportsImages)
        trace.stage = "Writing"
        guard let delegation = delegations[scope.id] else { throw WriterFailure.unavailable }
        return try await WriterControlLoop(
            model: selected, parkedContexts: delegation.parkedContexts,
            history: history.map {
                WriterHistory(
                    store: $0, delegateID: scope.id,
                    goal: goal, modelName: acquired.modelName,
                    toolPaths: Dictionary(
                        uniqueKeysWithValues: descriptor.capabilities.tools.map { ($0.alias, $0.path) }))
            }, diagnostics: diagnostics,
            requestProgress: { fact in
                let text =
                    copy.format(
                        "Round %@ · %@", String(fact.number), copy.text(fact.phase))
                    + (fact.path.map { " · " + $0 } ?? "")
                    + (fact.attempt > 1 ? copy.format(" · Retry %@", String(fact.attempt)) : "")
                await self.updateSubtitle(
                    fact.path.map { copy.format("Writing · %@", $0) } ?? copy.text("Working on the project"),
                    input: input)
                await self.island.update(
                    delegateID: scope.id, phase: .running, step: text + copy.text(" · Processing"))
            },
            roundCompleted: { fact, summary in
                await background?.advance()
                await self.updateSubtitle(summary, input: input)
                let prefix = fact.map { copy.format("Through request %@ · ", String($0.number)) } ?? ""
                await self.updateProgress(prefix + summary, input: input, updateWindow: false)
            }
        ).run(
            goal: goal, followUps: request.followUps, scope: scope.id, tools: tools,
            progress: { text in await self.updateProgress(text, input: input) },
            revisions: { try await self.takeUpdates(scope.id) })
    }

    private func runInLanguage(_ request: Request, input: AgentInput, scope: AgentTaskScope, userInitiated: Bool) async
    {
        let background = userInitiated ? await beginBackground(for: scope.id) : nil
        let request = request
        var failure: (any Error)?
        var result = ""
        let copy = AppLanguage(preferredLanguage: request.language)
        let preview = WriterPreview(
            present: { try await self.previewSelectedWorkspace(input: input) },
            observed: { text in await self.updateProgress(copy.text(text), input: input) })
        previews[scope.id] = preview
        await preview.setSceneActive(sceneActive)
        let diagnosticCapture = WriterDiagnosticCapture()
        var trace = WriterRunTrace()
        do {
            result = try await executeWorkflow(
                request, input: input, scope: scope, background: background, preview: preview,
                diagnostics: diagnosticCapture, trace: &trace)
        } catch { failure = error }
        if let admission = cancellationAdmissions[scope.id] { _ = try? await admission.value }
        if cancellationReasons[scope.id] != nil {
            failure = failure ?? CancellationError()
        }
        backgroundRuns.removeValue(forKey: scope.id)
        let backgroundExpired = expiredBackgroundRuns.remove(scope.id) != nil
        let subtitle = finalSubtitle(
            scope.id, failure: failure, result: result,
            backgroundExpired: backgroundExpired, copy: copy)
        await Task { await self.updateSubtitle(self.presentationCopy.text(subtitle), input: input) }.value
        await preview.stop()
        previews.removeValue(forKey: scope.id)
        // The selected workspace stays in Actions; only this run's streams and operations are joined.
        do {
            try await Task { [streaming] in try await streaming.settle(editorID: AgentTaskScope.writerEditorID) }.value
        } catch {
            if failure == nil { trace.stage = "Workspace cleanup" }
            failure = failure.map { WriterCleanupFailure(primary: $0, cleanup: error) } ?? error
        }
        if suspending.remove(scope.id) != nil, finalizing[scope.id] == nil, cancellationReasons[scope.id] == nil,
            Task.isCancelled,
            !(failure is WriterCleanupFailure)
        {
            await background?.finish(false)
            workers.removeValue(forKey: scope.id)
            return
        }
        if let question = failure as? WriterNeedsInput, cancellationReasons[scope.id] == nil {
            let interaction = question.questionID
            waiting[scope.id] = interaction
            do {
                guard (pendingRevisions[scope.id] ?? []).isEmpty else {
                    waiting.removeValue(forKey: scope.id)
                    await background?.finish(true)
                    workers.removeValue(forKey: scope.id)
                    if let next = requests[scope.id] {
                        launchWorker(next, input: input, scope: scope, userInitiated: true)
                    }
                    return
                }
                lastSteps[scope.id] = question.question
                taskPhases[scope.id] = "waitingUser"
                await island.update(delegateID: scope.id, phase: .waitingUser, step: question.question)
                await background?.finish(true)
                if cancellationReasons[scope.id] != nil || lifecycle == .stopped { throw CancellationError() }
                workers.removeValue(forKey: scope.id)
                if waiting[scope.id] == nil, lifecycle == .running, let next = requests[scope.id] {
                    launchWorker(next, input: input, scope: scope, userInitiated: true)
                }
                return
            } catch { failure = error }
            if lifecycle == .paused, cancellationReasons[scope.id] == nil {
                await background?.finish(false)
                workers.removeValue(forKey: scope.id)
                return
            }
        }
        var backgroundSucceeded = false
        do {
            if let admission = cancellationAdmissions[scope.id] { _ = try? await admission.value }
            let expired = backgroundExpired && Task.isCancelled && failure is CancellationError
            let interrupted = (lifecycle == .stopped || expired) && cancellationReasons[scope.id] == nil
            let status: AgentTaskSignal.Status
            if cancellationReasons[scope.id] != nil, !(failure is WriterCleanupFailure) {
                status = .cancelled
            } else if failure != nil || interrupted {
                status = .failed
            } else if case .cancelled = finalizing[scope.id] {
                status = .cancelled
            } else {
                status = .succeeded
            }
            var details = ["delegateID": scope.id]
            details["workspaceID"] = delegations[scope.id]?.lastWorkspaceID
            details["model"] = trace.model
            let requestFailure = await diagnosticCapture.latest
            let diagnostic = failure.map {
                WriterDiagnostics.make($0, stage: trace.stage, details: details, request: requestFailure)
            }
            if let diagnostic, status == .failed, !interrupted, let executionPort {
                failures[scope.id] = diagnostic.message
                sequence += 1
                let output = OutputEnvelope(
                    source: .writer, context: input.context,
                    output: .control("agent.error: " + diagnostic.message), sequence: sequence,
                    taskScope: scope, failure: WriterDiagnostics.output(diagnostic))
                do { _ = try await executionPort.execute(output) } catch {
                    failures[scope.id] = "Failed to deliver diagnostic: " + String(describing: error)
                }
            }
            let finalText =
                status == .cancelled
                ? "Writing was cancelled. The draft was kept."
                : interrupted && expired
                    ? "The system ended Writer’s background execution. The draft was kept."
                    : interrupted
                        ? "Writing was interrupted. The draft was kept."
                        : diagnostic.map { _ in "Writer could not complete the project." } ?? result
            try await Task {
                try await self.report(
                    finalText, scope: scope, input: input, status: status,
                    failure: status == .failed ? diagnostic : nil,
                    persistedStatus: interrupted ? "interrupted" : nil)
            }.value
            backgroundSucceeded = status == .succeeded
        } catch {
            let description = String(String(describing: error).prefix(256))
            failures[scope.id] = "Task finalization failed: " + description
            // Even a persistence/encoding failure must produce a failed delivery rather than
            // leave a permanently busy creative slot with no event to retire it.
            do {
                try await report(
                    "Task finalization failed: " + description, scope: scope, input: input, status: .failed)
            } catch {
                failures[scope.id] =
                    "Task failed and report preparation failed: " + String(String(describing: error).prefix(256))
                await island.update(delegateID: scope.id, phase: .failed, step: failures[scope.id])
                forget(scope.id)
            }
        }
        await background?.finish(backgroundSucceeded)
        workers.removeValue(forKey: scope.id)
        if failures.count > 16, let key = failures.keys.sorted().first { failures.removeValue(forKey: key) }
        // Completion persistence and delivery never own the creative slot.
    }
    func forget(_ id: String) {
        finalizing[id] = nil
        delegations.removeValue(forKey: id)
        workers.removeValue(forKey: id)
        requests.removeValue(forKey: id)
        deliveryFailures.removeValue(forKey: id)
        inputs.removeValue(forKey: id)
        pendingRevisions.removeValue(forKey: id)
        heldModels.removeValue(forKey: id)
        waiting.removeValue(forKey: id)
        taskPhases.removeValue(forKey: id)
        lastSteps.removeValue(forKey: id)
        eventSequences.removeValue(forKey: id)
        suspending.remove(id)
        cancellationReasons[id] = nil
    }
    private func takeUpdates(_ id: String) throws -> [String] {
        let value = pendingRevisions[id] ?? []
        for text in value {
            requests[id]?.followUps.append(
                try AgentPrompts.text("Writer/Prompts", "additionalRequirement", ["text": text]))
        }
        pendingRevisions[id] = []
        return value
    }
}

/// Where a delegation's run was when it ended, for failure classification.
struct WriterRunTrace {
    var stage = "Workspace preparation"
    var model: String?
}
