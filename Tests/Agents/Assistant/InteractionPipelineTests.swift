import AgentCore
import CallRuntime
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageCore
import Testing
import UI

@testable import Actions
@testable import Agents

private actor InteractionDevice: DeviceControlCapability {
    var calls: [DeviceControlRequest.Operation] = []
    var requests: [DeviceControlRequest] = []
    func control(_ request: DeviceControlRequest, invocation: any FunctionInput) throws -> DeviceControlOutcome {
        calls.append(request.operation)
        requests.append(request)
        if request.operation == .refresh { throw DeviceControlError.unavailable }
        if request.operation == .scan { return .discovered([.init(id: "device_1", name: "NexArm")]) }
        return .accepted
    }
    func readStatus() -> BluetoothDeviceStatus {
        .init(connection: "idle", recovery: "idle", availability: "available", scanning: false, issue: "", nearby: [])
    }
}

@Test(.actionCatalog) func xmlBluetoothScanReturnsDiscoveredRowsToTheModel() async throws {
    let capabilities = try fixtureAssistantRegistry(loading: ["Settings.Bluetooth"])
    var parser = AgentGenerator(capabilities: capabilities)
    let events = try parser.append("<Settings.Bluetooth.control operation='scan'/>") + parser.finish()
    let call = try #require(events.first?.actionCall)
    let invocation = ActionInvocation(
        source: .assistant,
        input: AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("scan")),
        call: call)
    let result = try await SettingsBluetooth(connection: BluetoothConnection(device: InteractionDevice())).control(
        invocation: invocation)
    let object = try #require(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
    #expect(object["status"] as? String == "completed")
    #expect(object["nearby"] as? [[String: String]] == [["id": "device_1", "name": "NexArm"]])
}

@Test(.actionCatalog) func xmlDisconnectIgnoresExtraParametersWithoutForwardingThemToDevice() async throws {
    let device = InteractionDevice()
    let capabilities = try fixtureAssistantRegistry(loading: ["UI", "Settings.Bluetooth"])
    var parser = AgentGenerator(capabilities: capabilities)
    let events =
        try parser.append(
            "<Settings.Bluetooth.control operation='disconnect' id='device_17' value='invalid' action='wave' extra='ignored'/>"
        )
        + parser.finish()
    let call = try #require(events.first?.actionCall)
    let invocation = ActionInvocation(
        source: .assistant,
        input: AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("断开机械臂")),
        call: call)
    let result = try await BluetoothConnection(device: device).control(invocation: invocation)
    #expect(result.contains("accepted"))
    let requests = await device.requests
    let request = try #require(requests.first)
    #expect(requests.count == 1 && request.operation == .disconnect)
    #expect(request.id == nil && request.value == nil && request.action == nil)
}

@Test(.actionCatalog) func deviceArgumentsIgnoreInapplicableFieldsButValidateApplicableValues() async throws {
    let device = InteractionDevice()
    func invoke(_ parameters: [String: String]) async throws {
        let manual = parameters["operation"] == "motorVelocity"
        let path =
            manual
            ? ActionPath(domain: "NexArm", module: "", function: "control")
            : ActionPath(domain: "Settings", module: "Bluetooth", function: "control")
        let invocation = ActionInvocation(
            source: .assistant,
            input: AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("fixture")),
            call: ActionCall(actionPath: path, parameters: parameters))
        if manual {
            _ = try await NexArmManual(device: device).control(invocation: invocation)
        } else {
            _ = try await BluetoothConnection(device: device).control(invocation: invocation)
        }
    }
    try await invoke(["operation": "disconnect", "id": ""])
    try await invoke(["operation": "motorVelocity", "id": "1", "value": "0.5"])
    for parameters in [
        ["operation": "connect"], ["operation": "reconnect", "id": "invalid"],
        ["operation": "motorVelocity", "id": "7", "value": "0.5"], ["operation": "openPage"],
    ] {
        await #expect(throws: (any Error).self) { try await invoke(parameters) }
    }
    let requests = await device.requests
    #expect(requests.count == 2)
    #expect(requests.first?.id == nil && requests.first?.value == nil && requests.first?.action == nil)
    #expect(requests.last?.id == "1" && requests.last?.value == 0.5 && requests.last?.action == nil)
}
@Test(.actionCatalog) func applicationControlDelegationOnlyAcceptsBluetoothConnectionIntents() throws {
    let scope = AgentTaskScope(
        id: UUID().uuidString, requester: .assistant, executor: .applicationControl, sessionID: UUID().uuidString)
    func request(_ operation: String) throws -> AgentTaskSignal {
        let intent = AppInteractionIntent(kind: .device, parameters: ["operation": operation])
        return try AgentTaskSignal(
            kind: .request, scope: scope, businessContract: AppInteractionIntent.contract,
            data: try JSONEncoder().encode(intent))
    }
    #expect(try ApplicationControlTaskInput.message(request("scan")).appInteraction?.operation == .scan)
    for operation in ["openPage", "preset", "motorVelocity"] {
        #expect(throws: CommunicationError.unsupportedContract) {
            try ApplicationControlTaskInput.message(request(operation))
        }
    }
    for contract in [ProviderSettingsIntent.contract, ProviderDiscoveryIntent.contract, ModelResourceIntent.contract] {
        let request = try AgentTaskSignal(kind: .request, scope: scope, businessContract: contract, data: Data())
        #expect(throws: CommunicationError.unsupportedContract) { try ApplicationControlTaskInput.message(request) }
    }
}

@Test(.actionCatalog) func deviceContainerRequestsUseRegisteredFunctionsAndRecover() async throws {
    let device = InteractionDevice()
    let runtime = try await resourceRuntime(UnusedModelResourceCapability(), device: device)
    let fence = UUID().uuidString
    try await runtime.prepareForInteraction()
    let reply = try await runtime.ui.devices.requests.submit(DeviceInput(["operation": "scan", "fence": fence]))
    guard case .nearby(let devices) = reply else {
        Issue.record("Missing manual scan reply")
        return
    }
    #expect(devices == [.init(id: "device_1", name: "NexArm")])
    try await runtime.controlDevice(["operation": "connect", "id": "device_17", "fence": fence])
    try await runtime.controlDevice(["operation": "forget", "fence": fence])
    await #expect(throws: ApplicationControlIntentFailure.self) {
        try await runtime.controlDevice(["operation": "refresh"])
    }
    await #expect(throws: ApplicationControlIntentFailure.self) {
        try await runtime.controlDevice(["operation": "motorVelocity", "id": "7", "value": "1"])
    }
    try await runtime.controlDevice(["operation": "stopScan"])
    #expect(await device.calls == [.scan, .connect, .forget, .refresh, .stopScan])
    let requests = await device.requests
    #expect(requests[1].id == "device_17" && requests[1].fence == fence)
    #expect(requests[2].id == nil && requests[2].fence == fence)
    #expect(await runtime.agent.status().queuedInputs == 0)
    await runtime.shutdown()
}
@Test(.actionCatalog) func environmentFactsAreBoundedOrderedAndDoNotInvokeDeviceCommands() async throws {
    let device = InteractionDevice()
    let manager = AgentManager()
    let input = AgentPeerTransport(manager: manager, policy: try resourceFixturePolicy())
    let runtime = try await resourceRuntime(
        UnusedModelResourceCapability(), device: device,
        manager: manager, suppliedInput: input)
    try await runtime.prepareForInteraction()
    try await runtime.agent.observeEnvironment(.init(category: .scene, sequence: 1, value: "active"))
    await input.flushPublications()
    // Subscriber rejects stale state independently; the publishing API returns no acknowledgment.
    await #expect(throws: CommunicationError.invalidPayload) {
        try await runtime.prepareForInteraction()
        try await runtime.agent.observeEnvironment(.init(category: .scene, sequence: 1, value: "replay"))
    }
    await input.flushPublications()
    await #expect(throws: CommunicationError.self) {
        try await runtime.prepareForInteraction()
        try await runtime.agent.observeEnvironment(
            .init(category: .devices, sequence: 2, value: String(repeating: "x", count: 16385)))
    }
    try await runtime.prepareForInteraction()
    try await runtime.agent.observeEnvironment(.init(category: .scene, sequence: 3, value: "background"))
    await input.flushPublications()
    let snapshot = try await runtime.agent.environmentSnapshot()
    #expect(snapshot.value?.scene == "background")
    #expect(snapshot.value?.sceneSequence == 3)
    #expect(await device.calls.isEmpty)
    await input.shutdown()
    await runtime.shutdown()
}

@Test(.actionCatalog) func environmentSnapshotsSupersedeLateDeliveryWithoutReplayingLoading() async throws {
    let session = UUID().uuidString
    let agent = try ApplicationControlAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: .applicationControl, scope: UUID().uuidString, state: ApplicationControlContextState()))
    try await agent.start()
    let loading = AppEnvironmentFact(category: .modelPreparation, sequence: 2, value: "loading")
    let idle = AppEnvironmentFact(category: .modelPreparation, sequence: 4, value: "idle")
    try await agent.receive(loading.input(sessionID: session))
    try await agent.receive(idle.input(sessionID: session))
    try await agent.receive(loading.input(sessionID: session))
    try await agent.receive(idle.input(sessionID: session))
    // Versions are per category, so an independent category may have a lower number.
    try await agent.receive(
        AppEnvironmentFact(category: .scene, sequence: 1, value: "active").input(sessionID: session))
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.receive(
            AppEnvironmentFact(category: .modelPreparation, sequence: 4, value: "loading").input(sessionID: session))
    }
    // Supersession never bypasses payload or session validation.
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.receive(
            AppEnvironmentFact(category: .modelPreparation, sequence: 1, value: "invalid").input(sessionID: session))
    }
    await #expect(throws: CommunicationError.unauthorized) {
        try await agent.receive(loading.input(sessionID: UUID().uuidString))
    }
    let snapshot = try await agent.environmentSnapshot()
    #expect(snapshot.value?.modelPreparation == "idle" && snapshot.value?.scene == "active")
    #expect(snapshot.value?.modelPreparationSequence == 4)
    await agent.stop()
    var emitted = 0
    for await envelope in agent.outputs {
        if case .toolCall = envelope.output { emitted += 1 }
    }
    #expect(emitted == 2)
}

@Test(.actionCatalog) func applicationControlRejectsUnsolicitedActionFeedback() async throws {
    let session = UUID().uuidString
    let agent = try ApplicationControlAgent(
        sessionID: session,
        context: try AgentContextRepository(
            agent: AgentID(rawValue: "applicationControl"), scope: UUID().uuidString,
            state: ApplicationControlContextState())
    )
    try await agent.start()
    let owner = ExecutionOwner(
        agent: agent.descriptor.id, incarnation: UUID().uuidString, sessionID: session)
    let root = UUID().uuidString
    let report = ActionReport.empty.recordingFailure(DeviceControlError.unavailable)
    let result = ActionResult(
        executionID: UUID().uuidString, owner: owner,
        path: .init(domain: "Settings", module: "Bluetooth", function: "control"),
        causality: .root(id: root), status: .failed, effect: .unknown,
        completion: .report(report.agentValue), failure: .handlerFailed)
    let payload = InputPayload.actionResult(result)
    let feedback = AgentInput(
        id: UUID().uuidString,
        sessionID: session, payload: payload,
        metadata: InputMetadata(
            payload: payload, source: "runtime", origin: .runtime,
            rootID: root, parentID: root))
    await #expect(throws: HarnessError.self) { try await agent.receive(feedback) }
    #expect(await agent.status().queuedInputs == 0)
    let publicState = String(decoding: try JSONEncoder().encode(await agent.environmentSnapshot()), as: UTF8.self)
    #expect(!publicState.contains(try #require(result.executionID)) && !publicState.contains("lastDeviceResult"))
    let forged = AgentInput(
        id: UUID().uuidString,
        sessionID: session, payload: payload,
        metadata: InputMetadata(
            payload: payload, source: "user", origin: .local, rootID: UUID().uuidString))
    await #expect(throws: HarnessError.self) { try await agent.receive(forged) }
    try await agent.receive(
        AppEnvironmentFact(category: .scene, sequence: 1, value: "active").input(sessionID: session))
    #expect(try await agent.environmentSnapshot().value?.scene == "active")
    await agent.stop()
}

@Test(.actionCatalog) func applicationEnvironmentKeepsTypedObservationsPrivateToRole() async throws {
    let session = UUID().uuidString
    let agent = try ApplicationControlAgent(
        sessionID: session,
        context: AgentContextRepository(
            agent: .applicationControl, scope: UUID().uuidString, state: ApplicationControlContextState()))
    await #expect(throws: HarnessError.notRunning) { try await agent.environmentSnapshot() }
    try await agent.start()
    let unknown = try await agent.environmentSnapshot()
    #expect(unknown.value?.scene == "unknown" && unknown.value?.modelPreparation == "unknown")
    #expect(unknown.value?.sceneSequence == nil && unknown.value?.modelPreparationSequence == nil)
    try await agent.observeEnvironment(.init(category: .scene, sequence: 2, value: "active"))
    try await agent.observeEnvironment(.init(category: .scene, sequence: 1, value: "background"))
    try await agent.observeEnvironment(.init(category: .modelPreparation, sequence: 3, value: "idle"))
    try await agent.observeEnvironment(.init(category: .capabilities, sequence: 4, value: "private-business-detail"))
    await #expect(throws: CommunicationError.invalidPayload) {
        try await agent.observeEnvironment(.init(category: .scene, sequence: 5, value: "invented-state"))
    }
    let value = try #require(try await agent.environmentSnapshot().value)
    #expect(value.scene == "active" && value.sceneSequence == 2)
    #expect(value.modelPreparation == "idle")
    let snapshot = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    #expect(!snapshot.contains("private-business-detail") && !snapshot.contains(session))
    let context = try publicStateFixture()
    await #expect(throws: CapabilityTreeError.unknownNode("agents.applicationcontrol")) {
        try await context.getState(path: "agents.applicationcontrol")
    }
    try await agent.pause()
    try await agent.observeEnvironment(.init(category: .scene, sequence: 6, value: "background"))
    #expect(try await agent.environmentSnapshot().value?.scene == "background")
    await agent.stop()
    await #expect(throws: HarnessError.notRunning) { try await agent.environmentSnapshot() }
    #expect(!CapabilityModules.declarations.contains { $0.path.description == "Settings.Bluetooth.readEnvironment" })
    #expect(CapabilityModules.declarations.contains { $0.path.description == "Settings.Bluetooth.readStatus" })
}
