import Foundation
import FunctionContracts
import StorageCore
import UI

/// Recognition and replies have independent identities: a queued task may reply after a later utterance.
/// Session, active task and registered function permissions are checked by the calling Agents boundary.
public struct ConversationPresentation: Sendable {
    public enum Update: Hashable, Sendable {
        case transcript, finishTranscript, voiceState, beginReply, reply, expression
    }
    public private(set) var turn: ConversationTurn?
    public private(set) var replyTurn: ConversationTurn?
    public private(set) var replySource: String?
    public private(set) var replyRequestID: String?
    public private(set) var replyGroupID: String?
    public private(set) var transcriptClosed = false
    public private(set) var transcriptTurn: ConversationTurn?
    private var repliesEnabled = true
    private var cancelledTurns: [String] = []
    private var sequences: [Update: UInt64] = [:]
    private var producerSequences: [String: UInt64] = [:]
    public init() {}
    /// Caption ownership is independent of the lifetime of accepted Speech Channel work.
    public func acceptsPlayback(_ context: ActionExecutionContext, activeSessions: Set<String>) -> Bool {
        repliesEnabled && activeSessions.contains(context.sessionID)
            && !(context.correlationID.map { cancelledTurns.contains($0) } ?? false)
    }
    public mutating func suspendReplies() {
        repliesEnabled = false
        for id in [turn?.id, replyTurn?.id].compactMap({ $0 }) where !cancelledTurns.contains(id) {
            cancelledTurns.append(id)
        }
        cancelledTurns = Array(cancelledTurns.suffix(32))
    }
    public mutating func beginRecognitionScope() {
        repliesEnabled = true
        turn = nil
        transcriptTurn = nil
        transcriptClosed = false
        for key in [Update.transcript, .finishTranscript, .voiceState] { sequences[key] = nil }
    }

    public func isRecognitionCurrent(_ context: ActionExecutionContext) -> Bool {
        context.correlationID != nil && context.correlationID == turn?.id && context.ordinal == turn?.ordinal
    }
    public func isCurrent(_ context: ActionExecutionContext) -> Bool {
        context.correlationID != nil && context.correlationID == replyTurn?.id && context.ordinal == replyTurn?.ordinal
            && context.source == replySource && context.replyRequestID == replyRequestID
            && context.replyGroupID == replyGroupID
    }
    public mutating func accept(_ context: ActionExecutionContext, update: Update) -> Bool {
        guard let id = context.correlationID, let ordinal = context.ordinal, ordinal > 0, context.sequence > 0
        else { return false }
        let incoming = ConversationTurn(id: id, ordinal: ordinal)
        let source = context.source
        let sequence = context.sequence
        let requestID = context.replyRequestID
        let groupID = context.replyGroupID
        let recognition = update == .transcript || update == .finishTranscript || update == .voiceState
        if recognition {
            if incoming != turn {
                guard incoming.ordinal > (turn?.ordinal ?? 0) else { return false }
                turn = incoming
                transcriptClosed = false
                for key in [Update.transcript, .finishTranscript, .voiceState] { sequences[key] = nil }
            }
            guard sequence > (sequences[update] ?? 0) else { return false }
            if update == .transcript && transcriptClosed { return false }
            if update != .voiceState { transcriptTurn = incoming }
            if update == .finishTranscript { transcriptClosed = true }
        } else {
            guard repliesEnabled, !cancelledTurns.contains(incoming.id) else { return false }
            if update == .beginReply {
                guard sequence > (producerSequences[source] ?? 0),
                    incoming != replyTurn || source != replySource || requestID != replyRequestID
                        || groupID != replyGroupID
                else { return false }
                guard producerSequences[source] != nil || producerSequences.count < 32 else { return false }
                producerSequences[source] = sequence
                replyTurn = incoming
                replySource = source
                replyRequestID = requestID
                replyGroupID = groupID
                for key in [Update.beginReply, .reply, .expression] { sequences[key] = nil }
            } else {
                guard incoming == replyTurn, source == replySource, requestID == replyRequestID,
                    groupID == replyGroupID,
                    sequence > (sequences[.beginReply] ?? 0)
                else { return false }
            }
            guard sequence > (sequences[update] ?? 0) else { return false }
        }
        if !recognition { producerSequences[source] = max(producerSequences[source] ?? 0, sequence) }
        sequences[update] = sequence
        return true
    }
}
