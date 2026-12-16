import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import UI

/// A private native-tool loop. Each request samples the Actions workspace State, which selects catalog management,
/// task declaration or editing. Source generation has no tools and bypasses every XML parser.
public struct WriterControlLoop: Sendable {
    let model: any ChatCapability
    private let parkedContexts: WriterParkedContexts?
    let history: WriterHistory?
    let diagnostics: WriterDiagnosticCapture?
    let requestCounter = WriterRequestCounter()
    let requestProgress: @Sendable (WriterRequestProgress) async -> Void
    private let roundCompleted: @Sendable (WriterRequestProgress?, String) async -> Void
    init(
        model: any ChatCapability, parkedContexts: WriterParkedContexts? = nil,
        history: WriterHistory? = nil, diagnostics: WriterDiagnosticCapture? = nil,
        requestProgress: @escaping @Sendable (WriterRequestProgress) async -> Void = { _ in },
        roundCompleted: @escaping @Sendable (WriterRequestProgress?, String) async -> Void = { _, _ in }
    ) {
        self.requestProgress = requestProgress
        self.roundCompleted = roundCompleted
        self.model = model
        self.parkedContexts = parkedContexts
        self.history = history
        self.diagnostics = diagnostics
    }

    /// Runs until the task ends or the model yields after a question. `followUps` are accepted revisions and answers in arrival order, already
    /// formatted as requirement messages.
    public func run(
        goal: String, followUps: [String] = [], scope: String, tools: WriterTools,
        progress: @escaping @Sendable (String) async -> Void = { _ in },
        revisions: @escaping @Sendable () async throws -> [String] = { [] }
    ) async throws -> String {
        guard await model.supportsToolCalls else { throw WriterFailure.unsupportedModel }
        var assignment = try WriterAssignment(goal: goal, revisions: followUps)
        var observation = try await tools.observe?()
        var layer = observation?.layer ?? .editing(workspaceID: nil)
        var guidance = try layer.guidance(using: tools)
        var runtime = WriterRuntimeState()
        var context = try await makeContext(
            layer: layer, domain: observation?.domain, assignment: assignment, tools: tools, runtime: &runtime)
        var sentText: String?
        var managedWorkspace = false
        var failedCalls: [String: any Error] = [:]
        // At most one entry per failure in the bounded tool correction episode.
        var rejectedVimCommands: [String: WriterVimRejection] = [:]
        var vimScope: [String] = []
        var recoveryFailures = 0
        var previousSignature: String?
        var repetitions = 0
        var stalledRounds = 0
        /// Editing states already seen in this delegation. Returning to one, for example by switching back and forth
        /// between two workspaces, is not progress.
        var seenProgress: Set<String> = []
        var cycles = WriterEditCycles()
        var pendingEdit: WriterEditCycles.Attempt?
        /// Workspace transitions in order. A layer change rebuilds the context, so this is how the model remembers them.
        var transitions: [String] = []
        let parked = parkedContexts ?? WriterParkedContexts()
        var transitionFailure: String?
        func absorb(_ revisions: [String]) throws {
            if !revisions.isEmpty {
                sentText = nil
                managedWorkspace = false

                rejectedVimCommands.removeAll()
                cycles = .init()
                pendingEdit = nil
            }
            for text in revisions {
                guard text.utf8.count <= WriterBudget.revision else { throw WriterFailure.capacity }
                let requirement = try AgentPrompts.text("Writer/Prompts", "additionalRequirement", ["text": text])
                try assignment.append(requirement)
                context.appendRequirement(requirement)
            }
        }
        controlLoop: while true {
            try Task.checkCancellation()
            try absorb(try await revisions())
            if let sampled = try await tools.observe?() {
                if sampled.layer != layer {
                    if let observation, !observation.layer.isAmending {
                        try await parked.park(
                            context, observation: observation, requirements: assignment.revisions.count)
                    }
                    layer = sampled.layer
                    runtime.clearLayerScoped()

                    rejectedVimCommands.removeAll()
                    cycles = .init()
                    pendingEdit = nil
                    guidance = try layer.guidance(using: tools)
                    if let saved = await parked.take(sampled, requirements: assignment.revisions) {
                        context = saved
                    } else {
                        context = try await makeContext(
                            layer: layer, domain: sampled.domain, assignment: assignment, tools: tools,
                            runtime: &runtime, restore: observation?.layer.isAmending == true)
                    }
                    if let transitionFailure { runtime.set(.transitionFailure, transitionFailure) }
                    // The first transition is the one that entered this layer and needs no recap.
                    if transitions.count > 1 {
                        runtime.set(
                            .transitions,
                            try AgentPrompts.text(
                                "Writer/Prompts", "workspaceTransitions",
                                ["list": transitions.suffix(WriterBudget.transitionNotes).joined(separator: "; ")]))
                    }
                    failedCalls.removeAll()
                    recoveryFailures = 0
                    previousSignature = nil
                    repetitions = 0
                }
                observation = sampled
                if let pendingEdit, let fingerprint = sampled.fingerprint,
                    let evidence = cycles.record(pendingEdit, after: fingerprint)
                {
                    runtime.set(.editCycle, evidence)
                }
                pendingEdit = nil
                // Asking or finishing ends the run, so consecutive samples here only follow working rounds.
                if case .editing = layer, let progress = sampled.progress, !seenProgress.insert(progress).inserted {
                    stalledRounds += 1
                } else {
                    stalledRounds = 0
                }
                if stalledRounds >= WriterBudget.stalledRounds {
                    throw WriterRecoveryFailure(
                        phase: "Editing progress", attempts: stalledRounds, underlying: WriterFailure.stalled)
                }
                if WriterBudget.stallAdvisories.contains(stalledRounds) {
                    runtime.set(
                        .stalled,
                        try AgentPrompts.text(
                            "Writer/Prompts", "stalledRounds",
                            ["count": String(stalledRounds), "limit": String(WriterBudget.stalledRounds)]))
                }
            }
            transitionFailure = nil
            var dynamic = [guidance]
            var editFocus = ""
            var vimReference: String?
            if case .editing = layer, let sample = tools.editingObservation {
                let view = try await Self.editorObservation(sample)
                (editFocus, vimReference) = WriterEditCycles.editorTarget(view)
                dynamic.append("Vim.context\n" + view)
            }
            let currentScope = [observation?.domain ?? "", observation?.fingerprint ?? "", editFocus]
            if currentScope != vimScope || vimReference == nil {

                rejectedVimCommands.removeAll()
                vimScope = currentScope
            }
            if let observation { dynamic.append(observation.message) }
            let response = try await control(
                context: &context, assignment: assignment, dynamic: dynamic, runtime: runtime,
                domain: observation?.domain, scope: scope, definitions: tools.definitions(for: layer),
                progress: progress)
            runtime.consume()
            context.append(.init(role: .assistant, content: response.text, toolCalls: response.calls))
            let terminalCandidate =
                response.calls.isEmpty
                || response.calls.contains { WriterToolGroup.boundaries.contains($0.name) }
            let late = terminalCandidate ? try await revisions() : []
            if !late.isEmpty {
                for call in response.calls {
                    let notice = try AgentPrompts.text("Writer/Prompts", "lateRequirement")
                    try await history?.toolOutcome(call.id, output: notice)
                    context.append(.init(role: .tool, content: notice, toolCallID: call.id))
                }
                try absorb(late)
                await completeRound(
                    Self.copy.text("New instructions received. The previous actions were skipped."), tools: tools)
                continue
            }
            guard !response.calls.isEmpty else {
                if let sentText {
                    if layer.canEndWithoutTask, response.text.trimmingCharacters(in: .whitespacesAndNewlines) != "WAIT"
                    {
                        return sentText
                    }
                    throw WriterNeedsInput(question: sentText, questionID: UUID().uuidString)
                }
                if layer.canEndWithoutTask, managedWorkspace { return response.text }
                recoveryFailures += 1
                if recoveryFailures >= WriterRecovery.attempts {
                    throw WriterRecoveryFailure(
                        phase: "Assignment completion", attempts: recoveryFailures, underlying: WriterFailure.incomplete
                    )
                }
                if !layer.isAmending {
                    runtime.set(
                        .finishRequired,
                        try AgentPrompts.text(
                            "Writer/Prompts", layer.isEditing ? "finishRequired" : "managementRequired"))
                }
                await completeRound(Self.copy.text("Waiting for the model to finish the assignment."), tools: tools)
                continue
            }
            var pending = Set(response.calls.map(\.id))
            var latestImage: ChatImage?
            var executing: String?
            var steps: [String] = []
            do {
                if response.calls.count > 1,
                    response.calls.contains(where: { WriterToolGroup.boundaries.contains($0.name) })
                {
                    managedWorkspace = false
                    sentText = nil
                    recoveryFailures += 1
                    for call in response.calls {
                        try await history?.toolOutcome(call.id, output: nil, error: WriterFailure.invalidOutput)
                        pending.remove(call.id)
                        context.append(
                            .init(
                                role: .tool, content: try AgentPrompts.text("Writer/Prompts", "separateRound"),
                                toolCallID: call.id))
                    }
                    if recoveryFailures >= WriterRecovery.attempts {
                        throw WriterRecoveryFailure(
                            phase: "Tool batch correction", attempts: recoveryFailures,
                            underlying: WriterFailure.invalidOutput)
                    }
                    await completeRound(
                        Self.copy.text("The tools did not run. Preparing corrected arguments."), tools: tools)
                    continue
                }
                let edits = response.calls.filter {
                    WriterToolGroup.historyEdits.contains($0.name) || $0.name == "applyEdits"
                }
                // Read-only calls cannot change the editing target or make replay of a refused mutation effective.
                let sequence = response.calls.filter {
                    !["read", "list", "diff", "inspect", "listBuffers", "listLayout"].contains($0.name)
                }
                .map { Self.signature($0, ignoring: ["reference", "treeRevision"]) }
                let key = WriterEditCycles.key(sequence, focus: editFocus)
                let before = observation?.fingerprint
                let blocked = edits.isEmpty ? nil : before.flatMap { cycles.blocked(before: $0, key: key) }
                for call in response.calls {
                    executing = call.id
                    let signature = Self.signature(call)
                    let vimCommand = Self.signature(call, ignoring: ["reference"])
                    var vimOutput: String?
                    var replayedVimError = false
                    let outcome: WriterToolOutcome
                    do {
                        if case .ready = layer, !tools.readyDefinitions.contains(where: { $0.name == call.name }) {
                            throw try WriterToolFailure.taskRequired(command: call.name)
                        }
                        if let blocked, edits.contains(where: { $0.id == call.id }) {
                            throw WriterToolFailure(
                                blocked, context: ["command": call.name, "condition": "editCycle", "executed": "false"])
                        }
                        if let previous = failedCalls[signature] { throw previous }
                        if let prior = rejectedVimCommands[vimCommand], let vimReference {
                            replayedVimError = true
                            throw prior.failure(command: call.name, reference: vimReference, dispatched: false)
                        }
                        outcome = try await tools.execute(call)
                        if tools.editingObservation != nil, case .observation(let receipt) = outcome,
                            let rejection = try? JSONDecoder().decode(
                                WriterVimRejection.self, from: Data(receipt.utf8)),
                            rejection.outcome == "error"
                        {
                            vimOutput = receipt
                            if vimReference != nil, before != nil {
                                rejectedVimCommands[vimCommand] = rejection
                                vimReference = rejection.reference
                            }
                            throw rejection.failure(
                                command: call.name, reference: rejection.reference, dispatched: true)
                        }
                        // Successful navigation can change registers or search state even with identical text.
                        if !["read", "list", "inspect", "listBuffers", "listLayout", "diff"].contains(call.name) {

                            rejectedVimCommands.removeAll()
                            vimReference = nil
                        }
                    } catch {
                        try Task.checkCancellation()
                        guard WriterRecovery.repairableTool(error) else { throw error }
                        managedWorkspace = false
                        sentText = nil
                        let repeated = replayedVimError || failedCalls[signature] != nil
                        if vimOutput == nil, !replayedVimError,
                            (error as? WriterToolFailure)?.context["condition"] != "editCycle"
                        {
                            failedCalls[signature] = error
                        }
                        let reportedOpenFailure =
                            !repeated && (error as? WriterToolFailure)?.context["command"] == "open"
                        if ["workspace.open", "workspace.create", "workspace.close"].contains(call.name) {
                            transitionFailure = call.name + ": " + String(String(describing: error).prefix(512))
                        }
                        if !reportedOpenFailure { recoveryFailures += 1 }
                        try await history?.toolOutcome(call.id, output: vimOutput, error: error)
                        pending.remove(call.id)
                        context.append(
                            .init(
                                role: .tool,
                                content: try WriterRecovery.feedback(
                                    error, attempt: recoveryFailures, repeated: repeated),
                                toolCallID: call.id))
                        if recoveryFailures >= WriterRecovery.attempts {
                            throw WriterRecoveryFailure(
                                phase: "Tool correction", attempts: recoveryFailures, underlying: error)
                        }
                        steps.append(Self.copy.text("The tool failed. Preparing a correction."))
                        continue
                    }
                    let observation: String
                    var generatedContent = false
                    switch outcome {
                    case .transitioned(let evidence):
                        managedWorkspace = true
                        sentText = nil
                        try await history?.toolOutcome(call.id, output: evidence)
                        pending.remove(call.id)
                        context.append(.init(role: .tool, content: evidence, toolCallID: call.id))
                        if let note = Self.transitionNote(evidence) {
                            transitions.append(note)
                            if transitions.count > WriterBudget.transitionNotes { transitions.removeFirst() }
                        }
                        await completeRound(WriterRoundSummary.step(call, observation: evidence), tools: tools)
                        continue controlLoop
                    case .observation(let value):
                        if layer.canEndWithoutTask { managedWorkspace = true }
                        if call.name == "send" {
                            sentText =
                                (try? JSONDecoder().decode([String: String].self, from: Data(call.argumentsJSON.utf8)))?[
                                    "text"]
                        } else {
                            sentText = nil
                        }
                        observation = value
                        if WriterToolGroup.changed(call.name, receipt: value) {
                            failedCalls.removeAll()
                            recoveryFailures = 0
                        }
                    case .visual(let value, let screenshot):
                        observation = value
                        latestImage = screenshot
                    case .finished(let summary):
                        try await history?.toolOutcome(call.id, output: summary)
                        pending.remove(call.id)
                        return summary
                    case .write(let edit):
                        await completeRound(
                            (steps + [Self.copy.text("The file is ready for editing. Generating content next.")])
                                .joined(separator: " · "), tools: tools)
                        steps.removeAll()
                        observation = try await write(
                            call, initial: edit, goal: assignment.contentGoal, scope: scope,
                            tools: tools, progress: progress)
                        generatedContent = true
                        failedCalls.removeAll()
                        recoveryFailures = 0
                    }
                    if ["render", "workspace.search", "workspace.page"].contains(call.name) {
                        failedCalls = Self.failuresRemaining(failedCalls, after: call.name)
                    }
                    try await history?.toolOutcome(call.id, output: observation)
                    if edits.contains(where: { $0.id == call.id }), let before {
                        let facts = WriterEditCycles.receipt(observation)
                        if generatedContent || WriterToolGroup.changed(call.name, receipt: observation)
                            || facts.noChange
                        {
                            pendingEdit = .init(
                                before: before, key: key, label: call.name + " " + facts.location,
                                noChange: edits.count == 1 && facts.noChange)
                        }
                    }
                    pending.remove(call.id)
                    let observationBudget = max(
                        0,
                        (WriterBudget.context - response.systemBytes
                            - response.text.utf8.count - 2048) / max(1, response.calls.count))
                    context.append(
                        .init(
                            role: .tool,
                            content: try WriterContextWindow.excerpt(observation, budget: observationBudget),
                            toolCallID: call.id))
                    steps.append(WriterRoundSummary.step(call, observation: observation))
                    if generatedContent {
                        await completeRound(steps.joined(separator: " · "), tools: tools)
                        steps.removeAll()
                    }
                    let repetitionKey = Self.signature(call, ignoring: ["reference", "treeRevision"])
                    repetitions = repetitionKey == previousSignature ? repetitions + 1 : 1
                    previousSignature = repetitionKey
                    if [3, 5, 8].contains(repetitions) {
                        runtime.set(
                            .repeatedCall,
                            try AgentPrompts.text("Writer/Prompts", "repeatedCall", ["count": String(repetitions)]))
                    }
                }
            } catch {
                throw await recordUnsettledCalls(response.calls, pending: pending, executing: executing, error: error)
            }
            await completeRound(steps.joined(separator: " · "), tools: tools)
            if let image = latestImage, await model.supportsImages {
                context.appendScreenshot(
                    .init(
                        role: .user, content: try AgentPrompts.text("Writer/Prompts", "screenshot"),
                        images: [image]))
            }
        }
    }

    /// A clarification may resume in registration before this worker has loaded its editing journal.
    private func makeContext(
        layer: WriterLayer, domain: String?, assignment: WriterAssignment, tools: WriterTools,
        runtime: inout WriterRuntimeState, restore: Bool = true
    ) async throws -> WriterContextWindow {
        if case .amendment(_, let recorded) = layer {
            guard recorded < assignment.revisions.count else { throw WriterFailure.invalidOutput }
            return WriterContextWindow(amendments: assignment.revisions.dropFirst(recorded))
        }
        var restored = WriterRestoredContext()
        if restore, let history {
            restored = try await history.restoredContext(
                domain: domain, availableTools: Set(tools.definitions(for: layer).map(\.name)),
                revisions: assignment.revisions)
            for (kind, text) in restored.notices { runtime.set(kind, text) }
        }
        return try await WriterContextWindow(
            history: Self.earlierDelegations(layer, tools: tools), assignment: assignment, restored: restored)
    }

    /// Earlier delegations of the workspace an editing layer starts in, as labelled history messages.
    private static func earlierDelegations(_ layer: WriterLayer, tools: WriterTools) async throws -> [ChatMessage] {
        guard case .editing(let workspaceID) = layer, let workspaceID else { return [] }
        return try await tools.workspaceHistory?(workspaceID) ?? []
    }

    /// "workspace_2 opened" for a transition receipt, or nil when it names no workspace.
    private static func transitionNote(_ evidence: String) -> String? {
        guard let fields = try? JSONDecoder().decode([String: String].self, from: Data(evidence.utf8)),
            let id = fields["workspaceID"], let status = fields["status"]
        else { return nil }
        return id + " " + status
    }

    /// One fresh editor observation per request; it is never stored in the history.
    private static func editorObservation(_ sample: @Sendable () async throws -> String) async throws -> String {
        let observation: String
        do { observation = try await sample() } catch {
            try Task.checkCancellation()
            observation = "unavailable: " + String(describing: error)
        }
        return observation
    }

    /// Rendering and workspace search change preconditions even without changing source bytes. The recovery budget
    /// is not reset and unrelated failed effects stay blocked.
    private static func failuresRemaining(_ failed: [String: any Error], after tool: String) -> [String: any Error] {
        failed.filter { _, error in
            guard let failure = error as? WriterToolFailure else { return true }
            if tool == "workspace.search" || tool == "workspace.page" {
                return failure.context["condition"] != "workspaceSearchRequired"
            }
            return failure.context["command"] != "publishWorkspace" || !failure.description.contains("renderRequired")
        }
    }

    /// Records the outcome of every call that never settled; a recording failure joins the original error.
    private func recordUnsettledCalls(
        _ calls: [ChatToolCall], pending: Set<String>, executing: String?, error: any Error
    ) async -> any Error {
        var failure: any Error = error
        for call in calls where pending.contains(call.id) {
            do {
                let cause: any Error =
                    call.id == executing
                    ? error
                    : WriterToolFailure(
                        try AgentPrompts.text("Writer/Prompts", "batchStopped"), context: ["executed": "false"])
                try await Task { try await history?.toolOutcome(call.id, output: nil, error: cause) }.value
            } catch { failure = WriterCleanupFailure(primary: failure, cleanup: error) }
        }
        return failure
    }
    private func completeRound(_ text: String, tools: WriterTools) async {
        guard !Task.isCancelled, let fact = await requestCounter.takeCompleted() else { return }
        await tools.refresh()
        guard !Task.isCancelled else { return }
        await roundCompleted(fact, text.isEmpty ? Self.copy.text("This round has finished.") : text)
    }
    static var copy: AppLanguage { AppLanguage(preferredLanguage: AgentPrompts.language) }

    /// A canonical call key. Repetition advice ignores fresh editor references, which change on every Vim call;
    /// the failure memo keeps them, so a retry with a fresh reference is a new attempt.
    private static func signature(_ call: ChatToolCall, ignoring keys: Set<String> = []) -> String {
        guard var value = try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) else {
            return call.name + ":" + call.argumentsJSON
        }
        if var object = value as? [String: Any] {
            for key in keys { object[key] = nil }
            value = object
        }
        guard let canonical = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        else { return call.name + ":" + call.argumentsJSON }
        return call.name + ":" + String(decoding: canonical, as: UTF8.self)
    }
}
