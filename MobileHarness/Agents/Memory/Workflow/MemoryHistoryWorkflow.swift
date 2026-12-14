import Actions
import AgentCore
import Foundation
import StorageCore

/// Memory-owned history sequencing; no I/O, model execution or runtime scheduling.
struct MemoryHistoryWorkflow {
    struct StepOutput {
        let output: AgentOutput
        let input: AgentInput
    }
    private enum Step { case list, deletion, archive, title }
    private var pending: (input: AgentInput, callID: String, step: Step)?
    private static let archive = InternalTool(Nodes.History.Members.startNew)
    private static let title = InternalTool(Nodes.History.Members.summarize)
    private static let deletion = InternalTool(Nodes.History.Members.delete)
    private static let clearLogs = InternalTool(Nodes.History.Members.clearLogs)
    private static let list = InternalTool(Nodes.History.Members.list)
    static func runtimeCapabilities() throws -> CapabilityRegistry {
        try CapabilityRegistry(internalTools: [
            list, deletion, archive, title, clearLogs,
        ])
    }

    var pendingInputID: String? { pending?.input.id }
    var pendingRequestIDs: [String] { pending.map { [$0.callID] } ?? [] }

    mutating func reset() { pending = nil }

    mutating func receive(_ input: AgentInput) throws -> [StepOutput] {
        switch input.payload {
        case .observation(let message): return try receiveIntent(message, input: input)
        default: throw CommunicationError.invalidPayload
        }
    }

    // MARK: - Correlated history completion

    mutating func receiveResult(_ result: ToolResult, receipt: ExecutionReceipt) throws -> [StepOutput] {
        var outputs: [StepOutput] = []
        guard let active = pending, active.callID == result.callID, active.input.sessionID == receipt.sessionID,
            active.input.id == receipt.causality.inputID
        else {
            throw CommunicationError.invalidPayload
        }
        pending = nil
        switch active.step {
        case .deletion:
            if result.isError {
                outputs.append(StepOutput(output: .control("history.delete.failed"), input: active.input))
            } else {
                outputs.append(StepOutput(output: .control("history.finished"), input: active.input))
            }
        case .archive:
            guard !result.isError else {
                outputs.append(StepOutput(output: .control("history.failed"), input: active.input))
                break
            }
            guard result.value.utf8.count <= 128,
                let record = try? JSONSerialization.jsonObject(with: Data(result.value.utf8)) as? [String: Any],
                record.count == 1, let archived = record["archived"]
            else { throw CommunicationError.invalidPayload }
            guard archived is NSNull || (archived as? String).flatMap(BusinessRecordID.init(rawValue:)) != nil else {
                throw CommunicationError.invalidPayload
            }
            outputs.append(StepOutput(output: .control("history.finished"), input: active.input))
        case .list, .title:
            outputs.append(
                StepOutput(
                    output: .control(result.isError ? "history.failed" : "history.finished"), input: active.input))
        }
        return outputs
    }

    // MARK: - History intentions

    private mutating func receiveIntent(_ message: AgentMessage, input: AgentInput) throws -> [StepOutput] {
        var outputs: [StepOutput] = []
        guard [MemoryHistoryIntent.contract, MemoryHistoryIntent.requestContract].contains(message.contract),
            let intent = message.historyIntent
        else {
            throw CommunicationError.invalidPayload
        }
        let fromUser =
            input.metadata.source == "user" && input.metadata.origin == .local
            || (input.metadata.source == AgentID.applicationControl.rawValue && input.metadata.origin == .agent
                && input.metadata.incarnation != nil)
        switch intent {
        case .cancel(let id):
            guard input.metadata.source == "runtime", id == input.id, pending == nil || pending?.input.id == id
            else {
                throw CommunicationError.invalidPayload
            }
            pending = nil
            outputs.append(StepOutput(output: .control("history.cancelled"), input: input))
        case .refresh:
            guard fromUser || AgentFixedTaskInput.isTrusted(input) else {
                throw CommunicationError.invalidPayload
            }
            guard pending == nil else { throw CommunicationError.capacityExceeded }
            let call = Nodes.History.list(offset: "0", limit: "5").identified()
            pending = (input, call.id, .list)
            outputs.append(StepOutput(output: .nodeRequest(call), input: input))
        case .startNew:
            guard fromUser || AgentFixedTaskInput.isTrusted(input) else {
                throw CommunicationError.invalidPayload
            }
            guard pending == nil else { throw CommunicationError.capacityExceeded }
            let call = Nodes.History.startNew().identified()
            pending = (input, call.id, .archive)
            outputs.append(StepOutput(output: .nodeRequest(call), input: input))
        case .summarize(let id):
            guard fromUser || AgentFixedTaskInput.isTrusted(input) else {
                throw CommunicationError.invalidPayload
            }
            guard pending == nil else { throw CommunicationError.capacityExceeded }
            let call = Nodes.History.summarize(id: id).identified()
            pending = (input, call.id, .title)
            outputs.append(StepOutput(output: .nodeRequest(call), input: input))
        case .clearLogs(let id):
            guard fromUser, pending == nil else { throw CommunicationError.unauthorized }
            let call = Nodes.History.clearLogs(requestID: id).identified()
            pending = (input, call.id, .deletion)
            outputs.append(StepOutput(output: .nodeRequest(call), input: input))
        case .delete(let id):
            guard fromUser || AgentFixedTaskInput.isTrusted(input) else {
                throw CommunicationError.invalidPayload
            }
            guard pending == nil else { throw CommunicationError.capacityExceeded }
            let call = Nodes.History.delete(id: id).identified()
            pending = (input, call.id, .deletion)
            outputs.append(StepOutput(output: .nodeRequest(call), input: input))
        }
        return outputs
    }
}
