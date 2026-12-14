import Actions
import AgentCore

extension ApplicationControlAgent {
    func receiveEnvironment(_ fact: AppEnvironmentFact, message: AgentMessage, input: AgentInput) throws {
        guard input.metadata.origin == .local, input.metadata.incarnation == nil,
            input.metadata.source == AppEnvironmentFact.source,
            input.metadata.contract == AppEnvironmentFact.contract,
            input.metadata.version == 1, input.metadata.sequence == fact.sequence
        else { throw CommunicationError.invalidPayload }
        try fact.validate()
        try input.validate(message)
        if fact.category == .scene, !["active", "background"].contains(fact.value) {
            throw CommunicationError.invalidPayload
        }
        if fact.category == .modelPreparation {
            guard fact.value == "loading" || fact.value == "idle" else {
                throw CommunicationError.invalidPayload
            }
        }
        let bluetooth =
            fact.category == .devices ? try ApplicationControlBluetoothState.environment(fact.value) : nil
        if let current = environment[fact.category], fact.sequence <= current.sequence {
            // Environment facts are complete snapshots; Gateway publication is not FIFO.
            guard fact.sequence < current.sequence || fact == current else {
                throw CommunicationError.invalidPayload
            }
            processed += 1
            return
        }
        if fact.category == .modelPreparation { try presentLoading(fact, input: input) }
        if let bluetooth {
            bluetoothState = bluetooth
            try presentBluetooth(bluetooth, input: input)
        }
        environment[fact.category] = fact
        processed += 1
    }
    func receiveDeviceRequest(_ interaction: AppInteractionIntent, message: AgentMessage, input: AgentInput) throws {
        guard
            (input.metadata.origin == .local && input.metadata.incarnation == nil
                && input.metadata.source == "user") || AgentFixedTaskInput.isTrusted(input),
            input.metadata.contract == AppInteractionIntent.contract,
            input.metadata.version == 1
        else { throw CommunicationError.invalidPayload }
        try interaction.validate()
        try input.validate(message)
        guard pending.count < ApplicationControlSignalPreprocessor.inputCapacity, !inputs.contains(input.id)
        else { throw CommunicationError.capacityExceeded }
        guard let operation = interaction.operation else { throw CommunicationError.invalidPayload }
        let parameters = interaction.parameters
        let call: NodeInvocation
        if operation.isConnectionOperation {
            guard parameters["value"] == nil, parameters["action"] == nil else {
                throw CommunicationError.invalidPayload
            }
            call = Nodes.Settings.Bluetooth.control(
                operation: operation.rawValue, id: parameters["id"], fence: parameters["fence"]
            ).identified()
        } else {
            call = Nodes.NexArm.control(
                operation: operation.rawValue, id: parameters["id"],
                value: parameters["value"], action: parameters["action"], fence: parameters["fence"]
            ).identified()
        }
        pending[call.id] = input
        inputs.insert(input.id)
        try emit(.nodeRequest(call), for: input)
        processed += 1
    }
    private func presentLoading(_ fact: AppEnvironmentFact, input: AgentInput) throws {
        let enabled = fact.value == "loading"
        guard statePresentationCalls.count < 128 else { throw CommunicationError.capacityExceeded }
        guard let revision = Int(exactly: fact.sequence) else { throw CommunicationError.capacityExceeded }
        let call = Nodes.Expression.setLoading(enabled: enabled, revision: revision).identified()
        sequence &+= 1
        guard
            case .enqueued = continuation.yield(
                OutputEnvelope(
                    source: descriptor.id, context: input.context, output: .nodeRequest(call), sequence: sequence,
                    taskScope: input.taskScope))
        else { throw CommunicationError.capacityExceeded }
        statePresentationCalls.insert(call.id)
    }

    func presentBluetooth(_ state: ApplicationControlBluetoothState, input: AgentInput) throws {
        guard state != bluetoothPresented else { return }
        guard statePresentationCalls.count < 128, bluetoothRevision < UInt64.max else {
            throw CommunicationError.capacityExceeded
        }
        bluetoothRevision += 1
        guard let revision = Int(exactly: bluetoothRevision) else { throw CommunicationError.capacityExceeded }
        let call = Nodes.Settings.Bluetooth.showBluetoothHome(phase: state.rawValue, revision: revision).identified()
        sequence &+= 1
        guard
            case .enqueued = continuation.yield(
                OutputEnvelope(
                    source: descriptor.id, context: input.context, output: .nodeRequest(call), sequence: sequence,
                    taskScope: input.taskScope))
        else { throw CommunicationError.capacityExceeded }
        statePresentationCalls.insert(call.id)
        bluetoothPresented = state
    }
}
