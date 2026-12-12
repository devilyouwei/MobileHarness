import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import UI

/// Phase of Writer's draft that the owner reports as a task milestone.
enum WriterMilestone: Sendable {
    case draftUpdated, recovering, renderIssue
}

/// A private native-tool loop. Each request samples the Actions workspace State, which selects the workspace-entry or
/// editing layer. Source generation has no tools and bypasses every XML parser.
public struct WriterControlLoop: Sendable {
    let model: any ChatCapability
    private let parkedContexts: WriterParkedContexts?
    let history: WriterHistory?
    let diagnostics: WriterDiagnosticCapture?
    let requestCounter = WriterRequestCounter()
    let requestProgress: @Sendable (WriterRequestProgress) async -> Void
    private let roundCompleted: @Sendable (WriterRequestProgress?, String) async -> Void
    let milestone: @Sendable (WriterMilestone) async -> Void
    init(
        model: any ChatCapability, parkedContexts: WriterParkedContexts? = nil,
        history: WriterHistory? = nil, diagnostics: WriterDiagnosticCapture? = nil,
        requestProgress: @escaping @Sendable (WriterRequestProgress) async -> Void = { _ in },
        roundCompleted: @escaping @Sendable (WriterRequestProgress?, String) async -> Void = { _, _ in },
        milestone: @escaping @Sendable (WriterMilestone) async -> Void = { _ in }
    ) {
        self.requestProgress = requestProgress
        self.roundCompleted = roundCompleted
        self.model = model
        self.parkedContexts = parkedContexts
        self.history = history
        self.diagnostics = diagnostics
        self.milestone = milestone
    }

    /// Runs until `finish` or a question. `followUps` are accepted revisions and answers in arrival order, already
    /// formatted as requirement messages.
    public func run(
        goal: String, followUps: [String] = [], scope: String, tools: WriterTools,
        progress: @escaping @Sendable (String) async -> Void = { _ in },
        revisions: @escaping @Sendable () async throws -> [String] = { [] }
    ) async throws -> String {
        guard await model.supportsToolCalls else { throw WriterFailure.unsupportedModel }
        guard !goal.isEmpty, goal.utf8.count <= WriterBudget.goal else { throw WriterFailure.capacity }
        var observation = try await tools.observe?()
        var layer = observation?.layer ?? .editing(workspaceID: nil)
        var requirements = followUps
        var context = try Self.layerContext(
            layer, goal: goal, requirements: requirements, tools: tools,
            history: try await Self.earlierDelegations(layer, tools: tools))
        var runtime = WriterRuntimeState()
        let restored =
            try await history?.restoredContext(
                domain: observation?.domain, availableTools: Set(tools.definitions(for: layer).map(\.name)))
            ?? WriterRestoredContext()
        for (kind, text) in restored.notices { runtime.set(kind, text) }
        if !restored.messages.isEmpty {
            context.append(contentsOf: restored.messages)
            // The latest requirement follows the restored calls, so an answer comes after its question.
            if layer == .workspaceEntry, let latest = requirements.last {
                context.appendRequirement(latest)
            } else if layer != .workspaceEntry {
                context.append(context.goalMessage)
            }
        }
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
                rejectedVimCommands.removeAll()
                cycles = .init()
                pendingEdit = nil
            }
            for text in revisions {
                guard text.utf8.count <= WriterBudget.revision else { throw WriterFailure.capacity }
                let requirement = try AgentPrompts.text("Writer/Prompts", "additionalRequirement", ["text": text])
                requirements.append(requirement)
                guard (goal + requirements.joined(separator: "\n")).utf8.count <= WriterBudget.context else {
                    throw WriterFailure.capacity
                }
                if layer != .workspaceEntry {
                    context.replaceGoal(.init(role: .user, content: Self.pinnedGoal(goal, requirements)))
                }
                context.appendRequirement(requirement)
            }
        }
        controlLoop: while true {
            try Task.checkCancellation()
            try absorb(try await revisions())
            if let sampled = try await tools.observe?() {
                if sampled.layer != layer {
                    if let observation {
                        try await parked.park(context, observation: observation, requirements: requirements.count)
                    }
                    layer = sampled.layer
                    runtime.clearLayerScoped()
                    rejectedVimCommands.removeAll()
                    cycles = .init()
                    pendingEdit = nil
                    if let saved = await parked.take(sampled, requirements: requirements) {
                        context = saved
                        if layer != .workspaceEntry {
                            context.replaceGoal(.init(role: .user, content: Self.pinnedGoal(goal, requirements)))
                        }
                    } else {
                        context = try Self.layerContext(
                            layer, goal: goal, requirements: requirements, tools: tools,
                            history: try await Self.earlierDelegations(layer, tools: tools))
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
            try context.trim()
            var dynamic: [String] = []
            var editFocus = ""
            var vimReference: String?
            if case .editing = layer, let sample = tools.editingObservation {
                let view = try await Self.editorObservation(sample)
                (editFocus, vimReference) = WriterEditCycles.editorTarget(view)
                dynamic.append(try AgentPrompts.text("Writer/Prompts", "vimContext") + view)
            }
            let currentScope = [observation?.domain ?? "", observation?.fingerprint ?? "", editFocus]
            if currentScope != vimScope || vimReference == nil {
                rejectedVimCommands.removeAll()
                vimScope = currentScope
            }
            if let observation { dynamic.append(observation.message) }
            let request = try ChatRequest(
                messages: context.messages, context: .init(scopeID: scope), temperature: 0.2,
                tools: tools.definitions(for: layer))
            let response = try await control(
                request, dynamic: dynamic, runtime: runtime, domain: observation?.domain, progress: progress)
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
                recoveryFailures += 1
                if recoveryFailures >= WriterRecovery.attempts {
                    throw WriterRecoveryFailure(
                        phase: "Assignment completion", attempts: recoveryFailures, underlying: WriterFailure.incomplete
                    )
                }
                runtime.set(.finishRequired, try AgentPrompts.text("Writer/Prompts", "finishRequired"))
                await completeRound(Self.copy.text("Waiting for the model to finish the assignment."), tools: tools)
                continue
            }
            var pending = Set(response.calls.map(\.id))
            var latestImage: ChatImage?
            var executing: String?
            var steps: [String] = []
            do {
                if response.calls.count > 1,
                    response.calls.contains(where: { WriterToolGroup.exclusive.contains($0.name) })
                {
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
                    case .waiting(let question, let questionID):
                        let receipt = String(
                            decoding: try JSONEncoder().encode([
                                "status": "waitingForInput", "questionID": questionID,
                            ]), as: UTF8.self)
                        try await history?.toolOutcome(call.id, output: receipt)
                        pending.remove(call.id)
                        await tools.refresh()
                        throw WriterNeedsInput(question: question, questionID: questionID)
                    case .transitioned(let evidence):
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
                            call, initial: edit, goal: Self.pinnedGoal(goal, requirements), scope: scope,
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
                    if generatedContent || WriterToolGroup.changed(call.name, receipt: observation) {
                        await milestone(.draftUpdated)
                    } else if call.name == "render", observation.contains("\"errors\"") {
                        await milestone(.renderIssue)
                    }
                    pending.remove(call.id)
                    let observationBudget = max(
                        0,
                        (WriterBudget.context - WriterContextWindow.bytes(context.head)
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

    /// The goal followed by every accepted requirement, used where one pinned message carries all of them.
    static func pinnedGoal(_ goal: String, _ requirements: [String]) -> String {
        ([goal] + requirements).joined(separator: "\n")
    }

    /// Earlier delegations of the workspace an editing layer starts in, as labelled history messages.
    private static func earlierDelegations(_ layer: WriterLayer, tools: WriterTools) async throws -> [ChatMessage] {
        guard case .editing(let workspaceID) = layer, let workspaceID else { return [] }
        return try await tools.workspaceHistory?(workspaceID) ?? []
    }

    /// The fixed prompt and pinned requirements of a layer. The entry layer keeps each requirement as its own
    /// user message; the editing layer pins them into the goal message, after any earlier-delegation history.
    private static func layerContext(
        _ layer: WriterLayer, goal: String, requirements: [String], tools: WriterTools, history: [ChatMessage]
    ) throws -> WriterContextWindow {
        switch layer {
        case .workspaceEntry:
            let messages =
                [
                    ChatMessage(
                        role: .system,
                        content: try WriterWorkspaceEntryPrompt.system(instructions: tools.entryInstructions))
                ]
                + ([goal] + requirements).map { ChatMessage(role: .user, content: $0) }
            return WriterContextWindow(messages, pinned: Set([goal] + requirements))
        case .editing(let workspaceID):
            let pinned = pinnedGoal(goal, requirements)
            let system = ChatMessage(
                role: .system,
                content: try WriterEditingPrompt.system(
                    instructions: tools.editingInstructions, workspaceID: workspaceID))
            return WriterContextWindow(
                [system] + history + [.init(role: .user, content: pinned)], pinned: [pinned],
                goalIndex: 1 + history.count)
        }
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
            return failure.context["command"] != "finish" || !failure.description.contains("renderRequired")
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
