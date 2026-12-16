import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

extension AssistantChatWorker {
    public func receiveExecution(_ input: ExecutionReceipt) async throws {
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        guard input.deadline.map({ $0 > .now }) ?? true else { throw CommunicationError.expired }
        if case .executionFeedback(.actionFinished(let result)) = input.payload {
            try await acceptActionTerminal(result, input: input)
            return
        }
        if case .toolResult(let result) = input.payload {
            try await acceptToolFeedback(result, input: input)
            return
        }
        if try await acceptPendingFeedback(input) { return }
        if case .executionFeedback(let feedback) = input.payload,
            try await acceptExecutionLifecycle(feedback, input: input)
        {
            return
        }
        throw CommunicationError.unauthorized
    }

    public func effectiveCapabilities(for id: String) throws -> CapabilityRegistry? {
        guard promptRegistry != nil else { return nil }
        if let parked = pendingRounds[id] {
            guard !parked.cancelled else { throw CommunicationError.scopeClosed }
            return parked.catalog
        }
        guard id == roundID, let requestCatalog else { throw CommunicationError.scopeClosed }
        return requestCatalog
    }

    /// Actual Action outcomes survive context reconstruction.
    func roundActionObservations() throws -> String? {
        let actions = try roundCalls.filter {
            !$0.tool && !isInternalRuntimeCall($0) && $0.result?.requiresReasoning == true
        }.map { call -> [String: Any] in
            guard let result = call.result else { throw CommunicationError.invalidPayload }
            return AgentChatContextBuilder.observationEntry(
                name: call.rejection?.alias ?? call.path, result: result,
                action: call.actionResult, rejection: call.rejection)
        }
        guard !actions.isEmpty else { return nil }
        let data = try JSONSerialization.data(withJSONObject: actions, options: [.sortedKeys])
        return try AgentPrompts.load(named: State.configurationName).render(
            "actionObservations", variables: ["data": String(decoding: data, as: UTF8.self)])
    }
    func isInternalRuntimeCall(_ call: RoundCall) -> Bool {
        !call.modelGenerated
    }
    struct HistoryMediaReference: Encodable {
        let id: String
        let mimeType: String
        let byteCount: Int
    }
    struct HistoryRequestMessage: Encodable {
        let role: ChatMessage.Role
        let content: String
        let toolCalls: [ChatToolCall]
        let toolCallID: String?
        let imageReferences: [HistoryMediaReference]
        let audioReferences: [HistoryMediaReference]
    }
    static func historyRequest(_ messages: [ChatMessage]) throws -> String {
        let records = messages.map { message in
            HistoryRequestMessage(
                role: message.role, content: message.content, toolCalls: message.toolCalls,
                toolCallID: message.toolCallID,
                imageReferences: (message.images ?? []).map {
                    HistoryMediaReference(id: $0.id, mimeType: $0.mimeType, byteCount: $0.data.count)
                },
                audioReferences: (message.audio ?? []).map {
                    HistoryMediaReference(id: $0.id, mimeType: $0.mimeType, byteCount: $0.data.count)
                })
        }
        return String(decoding: try JSONEncoder().encode(records), as: UTF8.self)
    }

    func persistFeedback(_ input: ExecutionReceipt) async throws {
        do { try await contextRepository.recordExecution(input, retainingLast: 4096) } catch {
            feedbackFailure = "Execution feedback persistence failed: \(error)"
            throw error
        }
    }

    func validateFeedback(_ input: ExecutionReceipt) throws {
        guard let activeInput, roundID != nil, input.sessionID == activeInput.sessionID,
            input.causality.inputID == activeInput.id, input.causality.rootID == activeInput.metadata.rootID,
            input.causality.turn == activeInput.turn, input.causality.taskScope == activeInput.taskScope
        else { throw CommunicationError.unauthorized }
    }

    func acceptToolFeedback(_ result: ToolResult, input: ExecutionReceipt) async throws {
        guard let id = result.roundID else { throw CommunicationError.unauthorized }
        if try await acceptPendingFeedback(input) { return }
        if let activeInput, let receiptRound = roundID,
            let index = roundCalls.firstIndex(where: { $0.id == result.callID && $0.tool })
        {
            try validateFeedback(input)
            guard id == receiptRound else { throw CommunicationError.unauthorized }
            if let previous = roundCalls[index].result {
                guard previous == result else { throw CommunicationError.unauthorized }
                return
            }
            try await persistFeedback(input)
            if try await acceptPendingFeedback(input, persisted: true) { return }
            do {
                try await conversations.recordToolOutcome(
                    result.callID, for: activeInput.id,
                    state: result.isCancellationOnly ? .cancelled : (result.hasFailure ? .failed : .completed),
                    output: result.value,
                    error: result.isError ? result.failureCode : nil)
            } catch {
                feedbackFailure = "Native outcome persistence failed"
                throw error
            }
            if try await acceptPendingFeedback(input, persisted: true, toolOutcomeRecorded: true) { return }
            if roundID == receiptRound, roundCalls.indices.contains(index), roundCalls[index].id == result.callID {
                try acceptResult(result, at: index)
            }
            return
        }
        guard ownsExecutionRound(id, input: input), id != roundID || activeInput == nil
        else { throw CommunicationError.unauthorized }
        try await persistFeedback(input)
    }

    private func observation(_ result: ActionResult, callID: String, roundID: String) throws -> ToolResult {
        .init(
            callID: callID, value: try Self.completionText(result.completion),
            isError: result.status != .succeeded, failureCode: result.failure?.rawValue,
            completion: result.completion ?? .completed, roundID: roundID)
    }

    func acceptActionTerminal(_ result: ActionResult, input: ExecutionReceipt) async throws {
        guard result.causality == input.causality, result.owner.agent == descriptor.id,
            result.owner.sessionID == input.sessionID
        else { throw CommunicationError.unauthorized }

        guard let callID = result.callID else {
            retirePlayback(result)
            try await persistFeedback(input)
            return
        }
        guard let id = result.roundID else { throw CommunicationError.unauthorized }
        if hasClosedExecutionRound(id) { return }
        guard ownsExecutionRound(id, input: input) else { throw CommunicationError.unauthorized }
        // Cancellation may retire the transcript while its execution scope still owns cleanup.
        if let calls = pendingRounds[id]?.calls ?? (id == roundID && activeInput != nil ? roundCalls : nil) {
            guard let call = calls.first(where: { $0.id == callID && !$0.tool }),
                call.path == result.path.description
            else { throw CommunicationError.unauthorized }
            if let previous = call.actionResult {
                guard previous == result else { throw CommunicationError.unauthorized }
                return
            }
        }
        recordReplyActionCompletion(result)
        try await persistFeedback(input)
        // Scheduled Actions join once at settlement. Direct rejections have no Shell slot.
        guard !input.isShellProgress else { return }
        if var parked = pendingRounds[id] {
            try mergeActions([result], id: id, input: input, calls: &parked.calls, bytes: &parked.resultBytes)
            pendingRounds[id] = parked
        } else if roundID == id {
            try mergeActions([result], id: id, input: input, calls: &roundCalls, bytes: &resultBytes)
        }
    }

    /// Project Shell facts onto the mixed model transcript, retaining Tool and local command positions.
    private func mergeActions(
        _ actions: [ActionResult], id: String, input: ExecutionReceipt,
        calls: inout [RoundCall], bytes: inout Int
    ) throws {
        guard !actions.isEmpty else { return }
        var indices: [String: Int] = [:]
        for index in calls.indices where !calls[index].tool {
            guard indices.updateValue(index, forKey: calls[index].id) == nil else {
                throw CommunicationError.unauthorized
            }
        }
        var projected = calls
        var total = bytes
        for action in actions {
            guard let callID = action.callID, let index = indices.removeValue(forKey: callID),
                action.roundID == id, action.owner.agent == descriptor.id, action.owner.sessionID == input.sessionID,
                action.causality.inputID == input.causality.inputID, action.causality.rootID == input.causality.rootID,
                action.causality.turn == input.causality.turn, action.causality.taskScope == input.causality.taskScope,
                calls[index].path == action.path.description
            else { throw CommunicationError.unauthorized }
            if let previous = calls[index].actionResult {
                guard previous == action else { throw CommunicationError.unauthorized }
                continue
            }
            guard calls[index].result == nil else { throw CommunicationError.unauthorized }
            let result = try observation(action, callID: callID, roundID: id)
            total += try Self.observationText(result).utf8.count
            guard total <= 65_536 else { throw CommunicationError.invalidPayload }
            projected[index].actionResult = action
            projected[index].result = result
        }
        calls = projected
        bytes = total
    }

    func acceptPendingFeedback(_ input: ExecutionReceipt, persisted: Bool = false, toolOutcomeRecorded: Bool = false)
        async throws -> Bool
    {
        let key: String?
        switch input.payload {
        case .executionFeedback(.roundFinished(let value)): key = value.id
        case .toolResult(let value): key = value.roundID
        default: return false
        }
        guard let key, let pending = pendingRounds[key] else { return false }
        guard input.sessionID == pending.input.sessionID, input.causality.inputID == pending.input.id,
            input.causality.rootID == pending.input.metadata.rootID, input.causality.turn == pending.input.turn,
            input.causality.taskScope == pending.input.taskScope
        else {
            throw CommunicationError.unauthorized
        }
        if case .toolResult(let value) = input.payload {
            guard let call = pending.calls.first(where: { $0.tool && $0.id == value.callID }) else {
                throw CommunicationError.unauthorized
            }
            if let previous = call.result {
                guard previous == value else { throw CommunicationError.unauthorized }
                return true
            }
        }
        if case .executionFeedback(.roundFinished(let value)) = input.payload, let previous = pending.receipt {
            guard previous == value else { throw CommunicationError.unauthorized }
            return true
        }
        if !persisted { try await persistFeedback(input) }
        guard var current = pendingRounds[key] else { return true }
        switch input.payload {
        case .executionFeedback(.roundFinished(let value)):
            if let previous = current.receipt {
                guard previous == value else { throw CommunicationError.unauthorized }
                return true
            }
            try mergeActions(
                input.roundActions, id: key, input: input, calls: &current.calls, bytes: &current.resultBytes)
            current.receipt = value
            retireExecutionFeedback(key)
        case .toolResult(let value):
            guard let index = current.calls.firstIndex(where: { $0.tool && $0.id == value.callID })
            else { throw CommunicationError.unauthorized }
            if !toolOutcomeRecorded {
                try await conversations.recordToolOutcome(
                    value.callID, for: current.input.id,
                    state: value.isCancellationOnly ? .cancelled : (value.hasFailure ? .failed : .completed),
                    output: value.value, error: value.failureCode)
            }
            guard let latest = pendingRounds[key] else { return true }
            current = latest
            if let previous = current.calls[index].result {
                guard previous == value else { throw CommunicationError.unauthorized }
                return true
            }
            current.calls[index].result = value
        default: return false
        }
        current.resultBytes = try current.calls.compactMap(\.result).reduce(0) {
            try $0 + Self.observationText($1).utf8.count
        }
        if current.resultBytes > 65_536 { throw CommunicationError.invalidPayload }
        pendingRounds[key] = current
        scheduleSettlement(key)
        if lifecycle == .running { drain() }
        return true
    }

    func ownsExecutionRound(_ id: String, input: ExecutionReceipt) -> Bool {
        guard let source = executionRoundSources[id] else { return false }
        return input.sessionID == source.sessionID && input.causality.inputID == source.requestID
            && input.causality.rootID == source.rootID && input.causality.turn == source.turn
    }

    func acceptExecutionLifecycle(_ feedback: ExecutionFeedback, input: ExecutionReceipt) async throws -> Bool {
        switch feedback {
        case .roundStarted(let id):
            guard ownsExecutionRound(id, input: input) else { return hasClosedExecutionRound(id) }
            try await persistFeedback(input)
            if id == roundID {
                openingRound?.yield(())
                openingRound?.finish()
                openingRound = nil
            }
        case .actionStarted(let roundID, let callID, let executionID, let controlCapabilities, let path):
            if let roundID {
                guard ownsExecutionRound(roundID, input: input) else { return hasClosedExecutionRound(roundID) }
                if let callID, executionStartedCalls[roundID]?.contains(callID) == true { return true }
                guard executionStartedCalls[roundID, default: []].count < ActionCallLimits.callsPerScope else {
                    throw CommunicationError.capacityExceeded
                }
            } else if decisionTurn?.inputID != input.causality.inputID || decisionTurn?.sessionID != input.sessionID {
                return true
            }
            if let executionID, path == Self.playback.path,
                controlCapabilities?.contains(ActionControl.Command.pause.rawValue) == true,
                controlCapabilities?.contains(ActionControl.Command.resume.rawValue) == true
            {
                try bindPlaybackExecution(executionID, input: input)
            }
            try await persistFeedback(input)
            if let roundID, let callID, executionRoundSources[roundID] != nil {
                executionStartedCalls[roundID, default: []].insert(callID)
            }
        case .actionStateChanged(let change):
            guard change.executionID == activePlaybackExecutionID, change.stateVersion > playbackStateVersion else {
                return true
            }
            try await persistFeedback(input)
            if change.executionID == activePlaybackExecutionID {
                playbackStateVersion = max(playbackStateVersion, change.stateVersion)
            }
        case .actionControlReceipt:
            try await persistFeedback(input)
        case .roundFinished(let end):
            if hasClosedExecutionRound(end.id) { return true }
            guard ownsExecutionRound(end.id, input: input) else { return false }
            try await persistFeedback(input)
            if try await acceptPendingFeedback(input, persisted: true) { return true }
            if end.id == roundID, roundReceipt == nil {
                try mergeActions(input.roundActions, id: end.id, input: input, calls: &roundCalls, bytes: &resultBytes)
                roundReceipt = end
                openingRound?.finish(throwing: CapabilityError.unavailable(end.failure ?? "Round closed before start"))
                if end.reason == .failed { collectingRound?.cancel() }
            }
            retireExecutionFeedback(end.id)
        case .interruptionStarted(let id):
            guard activeInterruption?.id == id, activeInterruption?.sessionID == input.sessionID else {
                return true
            }
            try await persistFeedback(input)
        case .interruptionFinished(let end):
            guard activeInterruption?.id == end.id, activeInterruption?.sessionID == input.sessionID else {
                return true
            }
            try await persistFeedback(input)
            guard activeInterruption?.id == end.id else { return true }
            if end.cleanupConfirmed {
                activeInterruption?.cleanupConfirmed = true
                try await finishExecutionInterruption()
            }
        case .actionFinished:
            return false
        }
        return true
    }

    func scheduleSettlement(_ id: String) {
        guard let round = pendingRounds[id], round.receipt != nil, !round.settling,
            !readyRoundSettlements.contains(id)
        else { return }
        readyRoundSettlements.append(id)
    }

    func acceptResult(_ result: ToolResult, at index: Int) throws {
        guard roundCalls.indices.contains(index), roundCalls[index].id == result.callID
        else { throw CommunicationError.unauthorized }
        if let previous = roundCalls[index].result {
            guard previous == result else { throw CommunicationError.unauthorized }
            return
        }
        let bytes = try Self.observationText(result).utf8.count
        guard resultBytes + bytes <= 65_536 else {
            feedbackFailure = "Generation feedback exceeds 64 KiB"
            throw CommunicationError.invalidPayload
        }
        guard let roundID, result.roundID == roundID else {
            throw CommunicationError.scopeClosed
        }
        resultBytes += bytes
        roundCalls[index].result = result
    }
    // Last resort when the execution adapter cannot deliver its own terminal receipt.
    func failRoundDelivery(_ envelope: OutputEnvelope, failure: String) {
        guard let id = envelope.roundID, let source = executionRoundSources[id],
            source.sessionID == envelope.sessionID, source.requestID == envelope.inputID
        else { return }
        let end = ExecutionEnd(id: id, reason: .failed, cleanupConfirmed: false, failure: failure)
        if pendingRounds[id] != nil {
            pendingRounds[id]?.receipt = end
            scheduleSettlement(id)
            if lifecycle == .running { drain() }
        } else if roundID == id {
            roundReceipt = end
            openingRound?.finish(throwing: CapabilityError.unavailable(failure))
            collectingRound?.cancel()
        }
        retireExecutionFeedback(id)
    }

    func retireRound() {
        requestCatalog = nil
        requestPublication = nil
        roundCalls.removeAll()
        roundReceipt = nil
    }
    static func completionText(_ completion: AgentActionCompletion?) throws -> String {
        switch completion {
        case .value(let value): return value
        case .completed: return "completed"
        case .activityStarted(let id): return "activityStarted:\(id)"
        case .activityStopped(let id): return "activityStopped:\(id)"
        case .report(let report): return report.failureDescription ?? report.status.rawValue
        case nil: return try AgentPrompts.text("Assistant/ExecutionFeedback", "missingCompletion")
        }
    }
    static func observationText(_ result: ToolResult) throws -> String {
        guard
            result.hasFailure
                || {
                    if case .report = result.completion { true } else { false }
                }()
        else { return result.value }
        var object: [String: Any] = ["isError": result.hasFailure, "value": result.value]
        if let code = result.failureCode { object["failureCode"] = code }
        if case .report(let report) = result.completion {
            object["report"] =
                [
                    "status": report.status.rawValue,
                    "entries": report.entries.map { entry -> [String: Any] in
                        var leaf: [String: Any] = [
                            "path": entry.path, "status": entry.status.rawValue, "details": entry.details,
                        ]
                        if let code = entry.code { leaf["code"] = code.rawValue }
                        return leaf
                    },
                    "executionFailure": report.executionFailure?.rawValue ?? NSNull(),
                    "failureDescription": report.failureDescription ?? NSNull(),
                ] as [String: Any]
        }
        return String(
            decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
}
