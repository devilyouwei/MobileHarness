import AgentCore
import Foundation
import UI

extension ApplicationControlAgent {
    /// Failure presentation must work even when the context store or model has failed.
    func receiveDiagnostic(_ input: AgentInput, message: AgentMessage) async throws {
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        guard input.sessionID == sessionID, input.metadata.origin == .local,
            input.metadata.incarnation == nil, input.taskScope == nil, input.metadata.source == "runtime",
            input.metadata.contract == message.contract, input.metadata.version == 1,
            diagnosticContracts.contains(message.contract)
        else { throw CommunicationError.unauthorized }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        try input.validate(message)
        let issue: ExecutionIssue
        let count: UInt64
        if message.contract == ContainerFailureEvent.contract {
            guard let event = message.content(as: ContainerFailureEvent.self) else {
                throw CommunicationError.invalidPayload
            }
            try event.validate()
            if ApplicationControlBluetoothState.isConnectionCondition(event) {
                let state = bluetoothState ?? .disconnected
                bluetoothState = state
                try presentBluetooth(state, input: input)
                processed += 1
                return
            }
            count = event.occurrences
            issue = .init(
                id: "container:" + event.scopeID + ":" + event.id, title: event.module + "." + event.component,
                source: event.module, message: event.operation + ": " + event.message, time: event.lastOccurred,
                failureCode: "container.failure", context: .init(workerID: event.component, sessionID: event.scopeID),
                userMessage: "A required capability is unavailable. Check Runtime Issues.", category: "Container issue")
        } else {
            guard let event = message.content(as: RuntimeFailureEvent.self) else {
                throw CommunicationError.invalidPayload
            }
            try event.validate()
            count = 1
            issue = .init(
                id: "runtime:" + event.id, title: event.title, source: event.sourceAgent, message: event.message,
                time: event.time, failureCode: event.failureCode,
                context: .init(
                    workerID: event.workerID ?? event.sourceAgent, sessionID: event.sessionID, inputID: event.inputID,
                    callID: event.callID, roundID: event.roundID),
                userMessage: ApplicationControlFailurePolicy.userMessage(
                    source: event.sourceAgent, message: event.message, code: event.failureCode)
                    ?? event.message.replacingOccurrences(of: "agent.error: ", with: ""),
                category: event.category.flatMap(AgentFailureDiagnostic.Category.init(rawValue:))
                    .map(ApplicationControlFailurePolicy.categoryTitle))
        }
        let previous = diagnosticCounts[issue.id]
        if let previous, count <= previous { return }
        let age = Date().timeIntervalSince(issue.time)
        // The Assistant presents one recovery notice if its speech observation stalls.
        let isCaptureDiagnostic =
            issue.source == AgentID.assistant.rawValue && issue.failureCode == "interruption.capture"
        let showsToast =
            !isCaptureDiagnostic && previous == nil && issue.context?.callID == nil && (-5...15).contains(age)
        if previous == nil {
            if diagnosticOrder.count == 128 {
                diagnosticCounts.removeValue(forKey: diagnosticOrder.removeFirst())
            }
            diagnosticOrder.append(issue.id)
        }
        diagnosticCounts[issue.id] = count
        processed += 1
        await publishIssue(issue, showsToast)
    }
}
