import AgentCore
import Foundation
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

extension AssistantChatWorker {
    func receivePeerEvent(
        scope: AgentTaskScope, content: AgentTaskContent, event: AgentTaskEvent, input: AgentInput
    ) async throws {
        let snapshot = try await contextRepository.snapshot()
        let prior = snapshot.state.peerReceipts[scope.id]
        if let prior, prior.scope != scope { throw CommunicationError.scopeClosed }
        if prior?.terminal == true
            || prior?.event?.eventID == event.eventID
            || event.sequence <= (prior?.event?.sequence ?? 0)
        {
            return
        }
        let origin = trackedTasks[scope.id]?.originDialog
        try await contextRepository.recordSignal(
            input, admissionSequence: snapshot.revision + 1, consumed: true,
            retainingLast: 4096
        ) { context in
            let prior = context.state.peerReceipts[scope.id]
            if let prior, prior.scope != scope { throw CommunicationError.scopeClosed }
            if prior?.terminal == true
                || prior?.event?.eventID == event.eventID
                || event.sequence <= (prior?.event?.sequence ?? 0)
            {
                return
            }
            var view = AssistantPeerReceipt(scope: scope, content: content)
            view.originDialog = prior?.originDialog ?? origin
            try context.state.recordPeerReceipt(view)
        }
        if let view = (try await contextRepository.snapshot()).state.peerReceipts[scope.id],
            view.event?.eventID == event.eventID
        {
            try await enqueuePeerTaskNotice(view, input: input)
        }
    }

    func receivePeerCompletion(
        signal: AgentTaskSignal, content: AgentTaskContent, event: AgentTaskEvent, input: AgentInput
    ) async throws {
        let origin = trackedTasks[signal.scope.id]?.originDialog
        let snapshot = try await contextRepository.snapshot()
        if snapshot.state.peerReceipts[signal.scope.id]?.event?.eventID == event.eventID { return }
        let evidence = AgentInput(
            id: event.eventID, sessionID: input.sessionID, payload: input.payload, metadata: input.metadata)
        try await contextRepository.recordSignal(
            evidence, admissionSequence: snapshot.revision + 1,
            consumed: true, retainingLast: 4096
        ) { context in
            let prior = context.state.peerReceipts[signal.scope.id]
            var view = AssistantPeerReceipt(scope: signal.scope, content: content, terminal: true)
            view.originDialog = prior?.originDialog ?? origin
            try context.state.recordPeerReceipt(view)
            if let state = context.tasks.task(signal.scope.id)?.state,
                ![.succeeded, .failed, .cancelled, .interrupted].contains(state)
            {
                try context.tasks.report(signal, agent: signal.scope.executor)
            }
        }
        // Writer reports through send. A successful scope retirement is bookkeeping only.
        if signal.scope.executor == .writer, signal.status == .succeeded { return }
        if let view = (try await contextRepository.snapshot()).state.peerReceipts[signal.scope.id] {
            try await enqueuePeerTaskNotice(view, input: input)
        }
    }

    func enqueuePeerTaskNotice(_ view: AssistantPeerReceipt, input: AgentInput) async throws {
        guard let event = view.event, let originDialog = view.originDialog else { return }
        let noticeTurn = AgentTurn(id: event.eventID, ordinal: event.sequence)
        if fullDuplex {
            let snapshot = try await contextRepository.snapshot()
            guard originDialog == snapshot.state.history.current.id else { return }
            if !snapshot.state.speakingPolicy.enabled {
                try await updateSpeakingFromHost(true)
            }
            try await admitPeerText(view.text, input: input, fallbackTurn: noticeTurn)
            return
        }
        try await recordPeerTurn(id: event.eventID, text: view.text, originDialog: originDialog)
        guard presentsReply else { return }
        let anchor = AgentInput(
            id: event.eventID, sessionID: input.sessionID, payload: input.payload, metadata: input.metadata,
            turn: noticeTurn)
        enqueuePeerTaskNotice(
            PeerTaskNotice(
                input: anchor, originDialog: originDialog,
                text: try Self.peerNoticeText(view.text, from: view.scope.executor)))
    }

    static func peerNoticeText(_ text: String, from agent: AgentID) throws -> String {
        try AgentPrompts.load(named: State.configurationName).render(
            "taskNotice", variables: ["agent": agent.rawValue, "text": String(text.prefix(180))])
    }

    /// Half duplex has no semantic admission, so the peer report is written to the conversation directly.
    func recordPeerTurn(id: String, text: String, originDialog: String) async throws {
        guard originDialog == (try await contextRepository.snapshot()).state.history.current.id,
            try await !conversations.containsInput(id)
        else { return }
        _ = try await conversations.admitUserInput(id: id, user: String(text.prefix(16_384)), model: "")
        try await conversations.finish(id, state: .completed)
    }

    func enqueuePeerTaskNotice(_ notice: PeerTaskNotice) {
        if peerNotices.count == 8 {
            peerNotices.removeFirst()
            Logger(subsystem: "dev.mobileharness", category: "PeerTaskNotice").warning(
                "Assistant Writer notice queue full")
        }
        peerNotices.append(notice)
        drain()
    }

    func playPeerTaskNotice(_ notice: PeerTaskNotice) async {
        let input = notice.input
        defer {
            activePeerTaskNoticeID = nil
            activeInput = nil
            worker = nil
            finishHostCancellation(input)
            drain()
        }
        do {
            let snapshot = try await contextRepository.snapshot()
            try Task.checkCancellation()
            guard lifecycle == .running, snapshot.state.history.current.id == notice.originDialog else { return }
            if !snapshot.state.speakingPolicy.enabled {
                try await updateSpeakingFromHost(true)
            }
            replyInputs.insert(input.id)
            try await presentDirectly([notice.text], for: input)
            emit(.control("agent.finished"), for: input)
        } catch is CancellationError {
            if hostCancelledInput?.id != input.id { emit(.control("agent.cancelled"), for: input) }
        } catch {
            emitFailure(error, for: input)
        }
    }
}
