import Actions
import AgentCore
import Foundation
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

import struct Actions.ForegroundTaskJournal

extension AssistantChatWorker {
    private func namedSystemPrompt(
        _ capabilities: CapabilityRegistry, tasks: ForegroundTaskJournal?, communication: CommunicationDeclaration,
        tree: String = ""
    ) async throws -> String {
        try State.systemPrompt(
            capabilities, tasks: tasks, communication: communication,
            displayName: try await wakeNames?.read(Speech.WakeName.States.profile).name,
            tree: tree)
    }

    func generate(
        _ text: String, input: AgentInput, using chat: any ChatCapability, settlingRoundID: String? = nil
    ) async {
        let selected =
            continuationRounds[input.id]?.language
            ?? settlingRoundID.flatMap { pendingRounds[$0]?.language }
            ?? AgentPrompts.normalizedLanguage(language())
        await AgentPrompts.$language.withValue(selected) {
            await generateInLanguage(text, input: input, using: chat, settlingRoundID: settlingRoundID)
        }
    }

    func generateInLanguage(
        _ text: String, input: AgentInput, using chat: any ChatCapability, settlingRoundID: String?
    ) async {
        await publishInputQueue()
        defer { endGeneration(input) }
        let resumed = continuationRounds.removeValue(forKey: input.id)
        var recorded = resumed != nil
        currentOrdinal = resumed?.ordinal ?? 0
        generationCalls = 0
        budget = resumed?.budget
        resultBytes = 0
        generationFinishReason = nil
        var cancelledParkedRound = false
        do {
            let promptTemplates = try AgentPrompts.load(named: State.configurationName)
            if let key = settlingRoundID {
                recorded = true
                try await settleParkedRound(key, input: input, cancelled: &cancelledParkedRound)
                return
            }
            let selection = AgentDecisionContext(
                snapshot: try await contextRepository.snapshot(), input: input,
                memberIDs: batchMembers[input.id]?.map(\.id))
            recorded = recorded || selection.snapshot.state.history.current.turns.contains(where: { $0.id == input.id })
            try await requireChatAdmission()
            let memberIDs = try await recordBatchCoordination(for: input)
            let decision = try contextBuilder.build(state: selection, batch: selection.batch())
            let unconsumed = resumed == nil ? memberIDs.filter { semanticMessages[$0]?.senderRole != .agent } : []
            try await contextRepository.update { context in
                if !unconsumed.isEmpty {
                    let batch = try SignalBatch(
                        taskID: decision.batch.taskID, signalIDs: unconsumed,
                        admissionSequence: decision.batch.admissionSequence)
                    try context.consume(batch, retainingLast: 4096)
                }
                try context.transitionWork(input.id, to: .running)
            }
            let modelCapabilities: CapabilityRegistry
            if let tasks = decision.state.taskState {
                guard
                    tasks.activeTaskID == nil || tasks.taskID(for: input.id) == tasks.activeTaskID
                else {
                    throw CommunicationError.scopeClosed
                }
                modelCapabilities = try currentActionRegistry(session: input.sessionID)
            } else {
                modelCapabilities = descriptor.capabilities
            }
            let dynamicSystem = try await namedSystemPrompt(
                modelCapabilities, tasks: decision.state.taskState, communication: communicationPolicy)
            let dynamicTools = try await providerCatalog?.definitions(for: modelCapabilities, using: chat) ?? []
            let request: ChatRequest
            if let resumed {
                request = try await resumedRequest(
                    resumed, text: text, input: input, decision: decision, selection: selection,
                    system: dynamicSystem, tools: dynamicTools, templates: promptTemplates)
            } else {
                request = try await freshRequest(
                    text: text, input: input, decision: decision, system: dynamicSystem, tools: dynamicTools,
                    recorded: &recorded)
            }
            let recordedInput = resumed == nil ? (fullDuplex ? text : nil) : ""
            if budget == nil { budget = try AgentTaskBudget() }
            let next = try await executeRound(
                request, input: input, using: chat, inputText: recordedInput,
                actionObservations: resumed?.actionObservations, userIntent: text,
                protectedSuffixCount: resumed?.protectedSuffixCount ?? 1)
            try Task.checkCancellation()
            try await settleRound(
                next, input: input, chat: chat, requestTaskID: selection.snapshot.state.taskState?.activeTaskID)
        } catch is RoundSuspended {
            return
        } catch {
            await finishFailedGeneration(
                error, input: input, recorded: recorded, cancelledParkedRound: cancelledParkedRound)
        }
    }

    func finishBatch(
        _ input: AgentInput, cancelled: Bool = false, interrupted: Bool = false, failure: String? = nil
    ) async throws {
        defer { interruptedInputs.remove(input.id) }
        let members = batchMembers.removeValue(forKey: input.id) ?? [input]
        batchTexts[input.id] = nil
        for member in members {
            coordination[member.id] = nil
            semanticMessages[member.id] = nil
            if member.id == input.id { continue }
            inputInteractions[member.id] = nil
            replyInputs.remove(member.id)
            try await contextRepository.update { context in
                if context.work[member.id]?.state.terminal == false {
                    try context.transitionWork(
                        member.id,
                        to: interrupted
                            ? .interrupted : (cancelled ? .cancelled : (failure == nil ? .completed : .failed)))
                }
            }
            try await conversations.finish(
                member.id,
                state: interrupted ? .interrupted : (cancelled ? .cancelled : (failure == nil ? .completed : .failed)),
                reason: "batch:" + input.id, error: failure)
        }
    }

    func settleRound(_ next: ChatRequest?, input: AgentInput, chat: any ChatCapability, requestTaskID: String?)
        async throws
    {
        if let next, try await allowsChat() {
            guard let budget else { throw HarnessError.invalidTransition }
            var nativeResults: [ChatMessage] = []
            if roundCalls.contains(where: { $0.native != nil }),
                let group = next.messages.lastIndex(where: { !$0.toolCalls.isEmpty })
            {
                nativeResults = [next.messages[group]] + next.messages.dropFirst(group + 1).prefix { $0.role == .tool }
            }
            continuationRounds[input.id] = ContinuationRound(
                request: next, ordinal: currentOrdinal + 1,
                budget: budget, protectedSuffixCount: roundSuffixCount,
                readyAt: Date(), capability: chat,
                requestTaskID: requestTaskID,
                nativeResults: nativeResults,
                actionObservations: try roundActionObservations(), language: AgentPrompts.language)
            try await contextRepository.update { try $0.transitionWork(input.id, to: .continuation) }
            guard !cancelledAdmissions.contains(input.id), hostCancellationSession != input.sessionID else {
                inputInteractions[input.id] = nil
                throw CancellationError()
            }
            try queue.admit(input, disposition: .enqueue(priority: 0))
            return
        }
        try await contextRepository.update { try $0.transitionWork(input.id, to: .completed) }
        guard lifecycle == .running || lifecycle == .paused else { return }
        try await finishLocalDecision(input: input)
        try await completeTaskDecision(input)
        let interrupted = interruptedInputs.contains(input.id)
        try await conversations.finish(
            input.id, state: interrupted ? .interrupted : .completed, reason: generationFinishReason)
        try await finishBatch(input, interrupted: interrupted)
        emit(.control("agent.finished"), for: input)
    }

    /// Clears the per-generation state and starts the next queued input.
    private func endGeneration(_ input: AgentInput) {
        if continuationRounds[input.id] == nil && !pendingRounds.values.contains(where: { $0.input.id == input.id }) {
            inputInteractions[input.id] = nil
        }
        activeInput = nil
        retireRound()
        roundID = nil
        feedbackFailure = nil
        generationCalls = 0
        budget = nil
        resultBytes = 0
        worker = nil
        finishHostCancellation(input)
        drain()
    }

    /// Resumes a parked round whose Action results have settled, or settles its cancelled calls.
    private func settleParkedRound(_ key: String, input: AgentInput, cancelled: inout Bool) async throws {
        guard var parked = pendingRounds.removeValue(forKey: key) else { throw CommunicationError.scopeClosed }
        cancelled = parked.cancelled
        roundID = key
        currentOrdinal = parked.ordinal
        budget = parked.budget
        requestCatalog = parked.catalog
        if parked.cancelled { try await settleCancelledCalls(&parked, roundID: key) }
        roundCalls = parked.calls
        roundReceipt = parked.receipt
        resultBytes = parked.resultBytes
        generationFinishReason = parked.finishReason
        let next = try await completeRound(
            parked.initial, input: input, using: parked.chat,
            text: parked.text, userIntent: parked.userIntent,
            generationError: parked.cancelled ? CancellationError() : parked.generationError)
        try await settleRound(next, input: input, chat: parked.chat, requestTaskID: parked.requestTaskID)
    }

    /// Records each batch member's coordination evidence with the batch identity. Returns the member IDs.
    private func recordBatchCoordination(for input: AgentInput) async throws -> [String] {
        let members = batchMembers[input.id] ?? [input]
        let memberIDs = members.map(\.id)
        let memberEvidence = members.compactMap { member in
            coordination[member.id].map { AssistantInputCoordination.Member(id: member.id, evidence: $0) }
        }
        for member in members {
            if var evidence = coordination[member.id] {
                evidence.batchID = input.id
                evidence.memberIDs = memberIDs
                if member.id == input.id { evidence.members = memberEvidence }
                coordination[member.id] = evidence
                try await conversations.recordCoordination(evidence, for: member.id)
            }
        }
        return memberIDs
    }

    /// Rebuilds a continuation request, adding the model requests completed since the round became ready.
    private func resumedRequest(
        _ resumed: ContinuationRound, text: String, input: AgentInput,
        decision: AssistantChatRequestBuilder<State>.Request, selection: AgentDecisionContext<State>,
        system: String, tools: [ChatToolDefinition], templates: PromptTemplates
    ) async throws -> ChatRequest {
        let history = try await conversations.readCurrent()
        let closedTaskContext =
            decision.state.taskState != nil
            && resumed.requestTaskID != nil
            && resumed.requestTaskID != decision.state.taskState?.activeTaskID
        var messages =
            closedTaskContext
            ? try decision.messages(system: system, user: text) + resumed.nativeResults
            : resumed.request.messages
        if decision.state.taskState != nil {
            messages[0] = .init(role: .system, content: system)
        }
        let allowed = Set(
            selection.snapshot.records.filter { $0.taskID == input.taskScope?.id }.compactMap {
                try? JSONDecoder().decode(SignalEvidence.self, from: $0.data).signalID
            })
        let intervening: [(AssistantRecord, AssistantModelRequest)] =
            closedTaskContext
            ? []
            : history.current.turns.filter { turn in
                turn.id != input.id && (input.taskScope == nil || allowed.contains(turn.id))
            }.flatMap { turn in
                (turn.modelRequests ?? []).filter {
                    $0.state == .completed && $0.date > resumed.readyAt
                        && (decision.state.taskState == nil
                            || $0.historyTaskID == decision.state.taskState?.activeTaskID)
                }.map { (turn, $0) }
            }.sorted { $0.1.date < $1.1.date }
        for (turn, invocation) in intervening {
            messages += try AssistantHistoryProjection.messages(for: invocation, templates: templates, turn: turn)
        }
        return try ChatRequest(
            messages: try AgentChatContextBuilder.retainingRecent(
                messages, preservingUser: text, protectedSuffixCount: resumed.protectedSuffixCount),
            context: resumed.request.context,
            maximumOutputTokens: resumed.request.maximumOutputTokens,
            temperature: resumed.request.temperature,
            tools: decision.state.taskState == nil ? resumed.request.tools : tools)
    }

    /// Opens the history entry for a first model request. `recorded` becomes true as soon as the entry exists so a
    /// later failure still finishes it.
    private func freshRequest(
        text: String, input: AgentInput, decision: AssistantChatRequestBuilder<State>.Request, system: String,
        tools: [ChatToolDefinition], recorded: inout Bool
    ) async throws -> ChatRequest {
        let messages = try decision.messages(system: system, user: text)
        let record = try await beginHistoryRequest(input: input, text: text, messages: messages)
        recorded = true
        try Task.checkCancellation()
        try await conversations.recordToolDefinitions(
            tools.map { String(decoding: $0.declaration, as: UTF8.self) }, for: input.id)
        return try ChatRequest(
            messages: try AgentChatContextBuilder.retainingRecent(
                messages, preservingUser: text, protectedSuffixCount: 1),
            context: InferenceContext(requestID: input.id, scopeID: input.sessionID),
            temperature: record.temperature, tools: tools)
    }

    /// Terminal bookkeeping for a generation that failed or was cancelled. Each persistence failure is appended to
    /// the reported description instead of hiding the original error.
    private func finishFailedGeneration(
        _ error: any Error, input: AgentInput, recorded: Bool, cancelledParkedRound: Bool
    ) async {
        await speechOutput?.cancel(input: input)
        do {
            if try await retainPreparedBatch(input, error: error) { return }
        } catch { emit(.control("agent.error: batch retention failed: \(error)"), for: input) }
        continuationRounds[input.id] = nil
        queue.remove(id: input.id)
        let cancelled = Task.isCancelled || error is CancellationError
        let interrupted = cancelled && interruptedInputs.contains(input.id)
        var failure = Self.failureDescription(error)
        do {
            try await contextRepository.update {
                try $0.transitionWork(
                    input.id,
                    to: Task.isCancelled || error is CancellationError ? .cancelled : .failed)
            }
        } catch { failure += "; context terminal persistence failed: \(error)" }
        if let scope = input.taskScope, !Task.isCancelled {
            do {
                try await reportFixedTask(
                    scope, input: input,
                    result: ToolResult(callID: input.id, value: String(failure.prefix(1024)), isError: true))
            } catch { failure += "; task report failed: \(error)" }
        }
        do {
            try await finishLocalDecision(
                input: input, finishRequested: false,
                interrupted: cancelled || cancelledParkedRound)
        } catch {
            failure += "; local task cleanup failed: \(error)"
        }
        if recorded {
            do {
                try await conversations.finish(
                    input.id, state: interrupted ? .interrupted : (cancelled ? .cancelled : .failed),
                    reason: generationFinishReason, error: failure)
            } catch { failure += "; history persistence failed: \(error)" }
        }
        do { try await finishBatch(input, cancelled: cancelled, interrupted: interrupted, failure: failure) } catch {
            failure += "; batch terminal persistence failed: \(error)"
        }
        guard !Task.isCancelled, lifecycle == .running || lifecycle == .paused else { return }
        if cancelled {
            emit(.control("agent.cancelled"), for: input)
        } else {
            emitFailure(error, for: input, detail: failure)
        }
    }

    /// Projects the published Action tree and current State into the request messages and system prompt.
    private func actionTreeRequest(
        publication: PromptTree.Publication, messages: [ChatMessage], userIntent: String,
        input: AgentInput, catalog: CapabilityRegistry, context decisionContext: AgentContext<State>,
        chat: any ChatCapability
    ) async throws -> (messages: [ChatMessage], statePaths: [String], imageIDs: Set<String>) {
        guard let promptRegistry else { throw CommunicationError.invalidPayload }
        let tree = try await AgentChatContextBuilder.actionTreeProjection(
            from: promptRegistry.snapshot(of: publication, agent: actionDependencies(session: input.sessionID)),
            messages: messages, user: userIntent,
            mediaTemplates: AgentPrompts.load(role: State.configurationName, asset: "StateMedia.json"),
            supportsImages: await chat.supportsImages, supportsAudioInput: await chat.supportsAudioInput)
        requestPublication = (publication, tree.manifest)
        var stateMessages = tree.messages
        var block = tree.stateMedia
        if let waiting = inputInteractions[input.id]?.first(where: {
            AgentTaskMessaging.isPeer($0.scope.executor)
        }),
            let current = decisionContext.state.taskViews?[waiting.scope.id], !current.terminal,
            current.interactionID == waiting.interactionID
        {
            let question = String(decoding: try JSONEncoder().encode(current.text), as: UTF8.self)
            block += try AgentPrompts.load(named: State.configurationName).render(
                "taskQuestion",
                variables: ["agent": waiting.scope.executor.rawValue, "question": question])
        }
        block += try Self.peerTaskFacts(
            from: decisionContext.state.taskViews ?? [:], dialog: decisionContext.state.history.current.id,
            budget: 3_072,
            templates: AgentPrompts.load(named: State.configurationName))
        let system = try await namedSystemPrompt(
            catalog, tasks: decisionContext.state.taskState, communication: communicationPolicy,
            tree: tree.markdown)
        stateMessages[0] = .init(role: .system, content: block.isEmpty ? system : system + "\n" + block)
        return (stateMessages, tree.statePaths, tree.ephemeralImageIDs)
    }

    /// Carries only the Action observation into later rounds. Live Actions State is re-sampled on each dispatch.
    private func settledRequest(
        _ initial: ChatRequest, actionObservations: String?, userIntent: String, protectedSuffixCount: Int
    ) throws -> ChatRequest {
        guard let actionObservations else { return initial }
        return try ChatRequest(
            messages: try AgentChatContextBuilder.retainingRecent(
                initial.messages + [.init(role: .system, content: actionObservations)],
                preservingUser: userIntent, protectedSuffixCount: protectedSuffixCount + 1),
            context: initial.context, maximumOutputTokens: initial.maximumOutputTokens,
            temperature: initial.temperature, tools: initial.tools)
    }

    /// Collects the model text. A gate that closed after execution lanes opened yields empty text without an error,
    /// and a provider failure is returned for the round to settle unless its dispatch never started.
    private func collectRoundText(
        _ request: ChatRequest, input: AgentInput, roundID: String, using chat: any ChatCapability
    ) async throws -> (text: String, error: (any Error)?) {
        do {
            let collection = Task { try await collect(request, input: input, roundID: roundID, using: chat) }
            collectingRound = collection
            defer { collectingRound = nil }
            let text = try await withTaskCancellationHandler {
                try await collection.value
            } onCancel: {
                collection.cancel()
            }
            return (text, nil)
        } catch is CancellationError {
            try Task.checkCancellation()
            if let end = roundReceipt, end.reason == .failed {
                throw CapabilityError.unavailable(end.failure ?? "Round execution failed")
            }
            guard lifecycle == .running, try await !allowsChat() else { throw CancellationError() }
            // The gate closed after execution lanes opened. Settle those lanes without a new turn.
            generationFinishReason = "quiet"
            return ("", nil)
        } catch {
            try Task.checkCancellation()
            guard lifecycle == .running else { throw error }
            if fullDuplex {
                let history = try await conversations.readCurrent()
                if history.current.turns.first(where: { $0.id == input.id })?.modelRequests?.last?.awaitingDispatch
                    == true
                {
                    throw error
                }
            }
            return ("", error)
        }
    }

    private func openRound(_ id: String, input: AgentInput) async throws {
        let signal = AsyncThrowingStream<Void, any Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        openingRound = signal.continuation
        defer {
            signal.continuation.finish()
            openingRound = nil
        }
        guard emit(.roundStarted(id), for: input) else {
            executionRoundSources[id] = nil
            throw HarnessError.queueFull
        }
        var iterator = signal.stream.makeAsyncIterator()
        guard try await iterator.next() != nil else { throw CancellationError() }
        try Task.checkCancellation()
        guard roundReceipt == nil, roundID == id else { throw CommunicationError.scopeClosed }
    }

    func executeRound(
        _ initial: ChatRequest, input: AgentInput, using chat: any ChatCapability,
        inputText suppliedText: String?, actionObservations: String?, userIntent: String, protectedSuffixCount: Int
    )
        async throws -> ChatRequest?
    {
        let request = initial
        let inputText = suppliedText ?? initial.messages.last?.content ?? ""
        do {
            generationCalls = 0
            resultBytes = 0
            try budget?.reserveRequest()
            if let budget { try await contextRepository.update { try $0.recordBudget(budget, for: input.id) } }
            retireRound()
            let roundID = UUID().uuidString
            self.roundID = roundID
            roundReceipt = nil
            generationFinishReason = nil
            let decisionContext = try await contextRepository.snapshot()
            let publication = try prepareActionPublication(session: input.sessionID)
            let catalog = try publication.map { try actionRegistry(for: $0.view) } ?? descriptor.capabilities
            requestCatalog = catalog
            var stateMessages = request.messages
            if let actionObservations {
                stateMessages.append(.init(role: .system, content: actionObservations))
            }
            var requestedStates: [String]?
            var protectedImages: Set<String> = []
            if let publication {
                let projection = try await actionTreeRequest(
                    publication: publication, messages: stateMessages, userIntent: userIntent, input: input,
                    catalog: catalog, context: decisionContext, chat: chat)
                requestedStates = projection.statePaths
                protectedImages = projection.imageIDs
                stateMessages = projection.messages
            }
            let providerMessages = try AgentChatContextBuilder.retainingRecent(
                stateMessages, preservingUser: userIntent,
                protectedSuffixCount: protectedSuffixCount + (stateMessages.count - request.messages.count),
                protectedImageIDs: protectedImages)
            let providerRequest = try ChatRequest(
                messages: providerMessages,
                context: request.context,
                maximumOutputTokens: request.maximumOutputTokens, temperature: request.temperature,
                tools: request.tools
            )
            var historyRequest = AssistantModelRequest(
                id: roundID, input: inputText,
                requestJSON: try Self.historyRequest(providerRequest.messages),
                decisionMetadata: try decisionMetadata(
                    tasks: decisionContext.state.taskState, states: requestedStates),
                historyTaskID: decisionContext.state.taskState?.activeTaskID)
            if let actionObservations { historyRequest.producerMetadata = ["actionObservations": actionObservations] }
            // A runtime-origin input that continues a prior input is a ReACT round, not a user turn.
            if input.metadata.origin == .runtime, input.metadata.parentID != nil { historyRequest.isObservation = true }
            try await conversations.beginModelRequest(historyRequest, for: input.id, awaitingDispatch: true)
            try await requireChatAdmission()
            guard executionRoundSources.count < 128 else { throw HarnessError.queueFull }
            executionRoundSources[roundID] = input.context
            try await openRound(roundID, input: input)
            let (text, generationError) = try await collectRoundText(
                providerRequest, input: input, roundID: roundID, using: chat)
            // Fence further effects before suspending on history or budget persistence.
            if generationError != nil, roundReceipt == nil, !emit(.roundAborted(roundID), for: input) {
                throw HarnessError.queueFull
            }
            try await conversations.finishModelRequest(
                input.id, reason: generationError == nil ? generationFinishReason : "error",
                error: generationError.map { Self.failureDescription($0) })
            let completedBudget = budget
            try await contextRepository.update {
                if let completedBudget { try $0.recordBudget(completedBudget, for: input.id) }
                try $0.transitionWork(input.id, to: .awaitingFeedback)
            }
            if generationError == nil, roundReceipt == nil, !emit(.roundFinished(roundID), for: input) {
                throw HarnessError.queueFull
            }
            let settledRequest = try settledRequest(
                initial, actionObservations: actionObservations, userIntent: userIntent,
                protectedSuffixCount: protectedSuffixCount)
            if fullDuplex {
                guard pendingRounds.count < 32 else { throw HarnessError.queueFull }
                pendingRounds[roundID] = PendingRound(
                    input: input, initial: settledRequest, text: text, userIntent: userIntent, chat: chat,
                    generationError: generationError, ordinal: currentOrdinal, budget: budget,
                    requestTaskID: decisionContext.state.taskState?.activeTaskID,
                    catalog: catalog,
                    calls: roundCalls, receipt: roundReceipt, resultBytes: resultBytes,
                    finishReason: generationFinishReason,
                    language: AgentPrompts.language)
                scheduleSettlement(roundID)
                throw RoundSuspended()
            }
            while roundReceipt == nil {
                try Task.checkCancellation()
                if let feedbackFailure { throw CapabilityError.invalidRequest(feedbackFailure) }
                try await Task.sleep(for: .milliseconds(10))
            }
            return try await completeRound(
                settledRequest, input: input, using: chat, text: text,
                userIntent: userIntent, generationError: generationError)
        }
    }
    func completeRound(
        _ initial: ChatRequest, input: AgentInput, using chat: any ChatCapability,
        text: String, userIntent: String, generationError initialError: (any Error)?
    ) async throws -> ChatRequest? {
        var request = initial
        var generationError = initialError
        guard let completedRoundID = roundID else { throw CommunicationError.scopeClosed }
        if let failure = roundReceipt?.failure {
            guard let previous = generationError else {
                throw CapabilityError.invalidRequest(failure)
            }
            generationError = AssistantChatRoundFailure(cause: previous, cleanup: failure)
        }
        guard generationError != nil || roundCalls.allSatisfy({ $0.result != nil }) else {
            throw CapabilityError.invalidRequest("Round sealed with missing execution feedback")
        }
        let journal = try JSONSerialization.data(
            withJSONObject: roundCalls.compactMap { call -> [String: Any]? in
                guard let result = call.result else { return nil }
                var record: [String: Any] = [
                    "callID": call.id, "path": call.path, "protocol": call.tool ? "tool" : "action",
                    "requiresReasoning": !isInternalRuntimeCall(call) && result.requiresReasoning,
                    "internal": isInternalRuntimeCall(call), "result": try Self.observationText(result),
                ]
                if let action = call.actionResult {
                    record["executionID"] = action.executionID
                    record["status"] = action.status.rawValue
                    record["effect"] = action.effect.rawValue
                }
                if let native = call.native { record["providerID"] = native.id }
                return record
            }, options: [.sortedKeys])
        try await conversations.recordGenerationRound(
            .init(id: completedRoundID, resultsJSON: String(decoding: journal, as: UTF8.self)), for: input.id)
        if let generationError { throw generationError }
        if let failed = roundCalls.first(where: { isInternalRuntimeCall($0) && $0.result?.hasFailure == true }),
            let result = failed.result,
            !roundCalls.contains(where: { !isInternalRuntimeCall($0) && $0.result?.requiresReasoning == true })
        {
            throw CapabilityError.unavailable(
                "Internal execution failed at \(failed.path): \(try Self.observationText(result))")
        }
        try await releaseDelegations(parent: input)
        if let tasks = try await contextRepository.snapshot().state.taskState,
            let id = tasks.activeTaskID, let task = tasks.tasks.first(where: { $0.id == id }),
            task.status == "finishing"
        {
            if let failed = roundCalls.first(where: { $0.result?.hasFailure == true }), let result = failed.result {
                throw CapabilityError.invalidRequest(
                    "Task closure failed at \(failed.path): \(try Self.observationText(result))")
            }
            try await finishLocalDecision(input: input, taskBoundaryOnly: true)
            return nil
        }
        guard roundCalls.contains(where: { !isInternalRuntimeCall($0) && $0.result?.requiresReasoning == true }),
            try await allowsChat()
        else {
            return nil
        }
        var messages = request.messages
        let native = roundCalls.compactMap(\.native)
        if !text.isEmpty || !native.isEmpty {
            messages.append(ChatMessage(role: .assistant, content: text, toolCalls: native))
        }
        for call in roundCalls where call.tool {
            guard let native = call.native, let result = call.result else {
                throw CommunicationError.invalidPayload
            }
            messages.append(
                ChatMessage(
                    role: .tool,
                    content: try AgentChatContextBuilder.nativeToolObservation(result, rejection: call.rejection),
                    toolCallID: native.id))
        }
        if let providerCatalog {
            let results = roundCalls.compactMap { call -> (path: String, result: ToolResult)? in
                guard call.modelGenerated, let result = call.result, result.requiresReasoning else { return nil }
                return (call.path, result)
            }
            messages += try await providerCatalog.continuation(for: results, input: input, using: chat)
        }
        let additions = messages.dropFirst(request.messages.count)
        roundSuffixCount = max(1, additions.count)
        request = try ChatRequest(
            messages: try AgentChatContextBuilder.retainingRecent(
                messages, preservingUser: userIntent, protectedSuffixCount: roundSuffixCount),
            context: initial.context,
            maximumOutputTokens: initial.maximumOutputTokens, temperature: initial.temperature, tools: initial.tools
        )
        return request
    }
}
