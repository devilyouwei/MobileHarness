import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageChat
import StorageCore
import Testing
import UI

@testable import Actions
@testable import Agents

private actor BehaviorEndpoint: ExpressionPresentationCapability, AvatarPresentationCapability,
    SpeechPlaybackCapability,
    PosePresentationCapability, CameraControlCapability,
    WindowControlCapability, IslandControlCapability, WebCapability, ArtifactCapability
{
    func perform(invocation: any FunctionInput) async throws -> String { throw CancellationError() }
    func perform(_ operation: String, invocation: any FunctionInput) async throws -> String {
        throw CancellationError()
    }
    func screenshotSnapshot() throws -> MultimodalContextSnapshot {
        .init(facts: Data("{}".utf8))
    }
    func resolveActivity(_ reference: String) throws -> UUID { throw CancellationError() }
    func performIsland(_ command: IslandCommand, context: IslandActionContext) async throws -> IslandReceipt {
        throw CancellationError()
    }
    func performWindow(_ operation: WindowOperation, id: String, x: Double?, y: Double?, invocation: any FunctionInput)
        async throws
    { throw CancellationError() }
    private(set) var cameraCalls: [String] = []
    func setEnabled(_ enabled: Bool, invocation: any FunctionInput) async throws {
        cameraCalls.append(enabled ? "open" : "close")
    }
    func flip(_ facing: CameraActions.Facing, invocation: any FunctionInput) async throws {
        cameraCalls.append("flip:" + facing.rawValue)
    }
    private(set) var emotion: UIActions.Emotion?
    private(set) var gaze: UIActions.Gaze?
    private(set) var pose: Actions.PoseOverlay?
    func setVolume(_ volume: Double) { volumes.append(volume) }
    private(set) var volumes: [Double] = []
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws {}
    func present(_ text: String, invocation: any FunctionInput) async throws {}
    func presentTranscript(_ text: String, invocation: any FunctionInput) async throws {}
    func finishTranscript(invocation: any FunctionInput) async throws {}
    func beginReplyTurn(invocation: any FunctionInput) async throws {}
    func presentVoiceState(_ state: UIActions.VoiceState, invocation: any FunctionInput) async throws {}
    func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        self.emotion = emotion
    }
    func restoreExpression(invocation: any FunctionInput) async throws {}
    func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        self.emotion = emotion
    }
    func present(_ target: UIActions.Gaze, invocation: any FunctionInput) async throws { gaze = target }
    func present(_ overlay: Actions.PoseOverlay, sessionID: String) async throws { pose = overlay }
}

private struct FixtureActionModule: FixtureRoutes {
    let definitions: [ActionBinding]
}
private struct FixtureToolModule: FixtureRoutes {
    let definitions: [ActionBinding]
}
private func behaviorInvocation(_ function: String, parameters: [String: String] = [:]) -> FunctionInvocation {
    FunctionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("fixture")),
        call: ActionCall(
            actionPath: ActionIdentifier(domain: "Expression", module: "", function: function),
            parameters: parameters))
}

@Test(.actionCatalog) func directToolReceiptsFollowTheOwningAppsPolicy() throws {
    let cases: [(String, ActionBinding.DirectResultPolicy)] = [
        ("Album.list", .returning), ("Album.open", .completionOnly),
        ("Camera.takePhoto", .returning), ("Camera.performAlbum", .completionOnly),
        ("Editor.Files.read", .returning), ("Expression.setExpression", .completionOnly),
        ("Expression.express", .completionOnly), ("History.read", .returning),
        ("History.readFull", .completionOnly), ("NexArm.control", .returning),
        ("NexArm.reset", .completionOnly), ("Settings.Provider.saveSettings", .returning),
        ("UI.Toast.show", .returning), ("Web.navigate", .returning),
        ("Example.list", .completionOnly), ("wait", .completionOnly),
    ]
    for (path, expected) in cases {
        let function = ActionBinding(path: path, handler: { _ in "fixture" }).function
        let binding = try BehaviorProtocolBindings.bind(function)
        #expect(binding.directResultPolicy == expected, "Unexpected Tool result policy for \(path)")
    }
}

private func fixtureAssembly(_ endpoint: BehaviorEndpoint, interaction: PresentationInteraction? = nil) throws
    -> BehaviorAssembly
{
    let device = UnusedDeviceControl()
    let store = AssistantHistoryStore()
    let bindings: [ActionAppBinding] = [
        AlbumActionApp.bind(ui: nil, albumWindow: nil),
        AvatarActionApp.bind(presentation: endpoint, ui: nil, feedback: nil),
        CameraActionApp.bind(
            vision: nil, ui: nil, cameraActivity: nil, cameraExecution: nil,
            camera: endpoint, pose: endpoint, album: nil),
        DeviceActionApp.bind(nativeDevice: nil, applicationLanguage: { nil }),
        DiagnosticsActionApp.bind(diagnostics: nil),
        EditorActionApp.bind(artifacts: endpoint),
        ExpressionActionApp.bind(presentation: endpoint, ui: nil),
        HistoryActionApp.bind(
            history: HistoryQueryService(store: store),
            historyMutations: HistoryMutationService(store: store, summarizeTitle: { _ in "Unused fixture title" }),
            ui: nil, fullHistory: nil),
        NexArmActionApp.bind(
            arm: nil, gesture: { _, _ in throw CancellationError() }, device: device,
            shakeBase: { _, _ in throw CancellationError() },
            aim: { _, _, _ in
                throw ActionExecutionFailure(code: .handlerFailed, message: "Fixture dependency unavailable")
            }),
        SettingsActionApp.bind(
            ui: nil, device: device, bluetoothStatus: nil,
            modelResources: UnusedModelResourceCapability(),
            resourcePreferences: UnusedModelResourcePreferencesCapability(),
            resourceInventory: UnusedResourceInventory(), providerDiscovery: UnusedProviderDiscovery(),
            providerSettings: UnusedProviderSettings()),
        SpeechActionApp.bind(
            ui: nil, listening: nil, playback: endpoint, listeningGesture: nil, detection: nil),
        AgentTaskActionApp.bind(),
        UIActionApp.bind(windows: endpoint, presentationInteraction: interaction, island: endpoint, ui: nil),
        VimActionApp.bind(vim: nil),
        .init(VisionActionApp.self, []),
        WebActionApp.bind(web: endpoint, ui: nil, workspaceRenderer: nil),
        .init(WorkspaceActionApp.self, []),
    ]
    return try BehaviorAssembly(
        capabilityModules: CapabilityModules.install(bindings),
        rootFunctions: SystemActionApp.functions)
}

@Test(.actionCatalog) func installedBehaviorAssemblyCoversAllAgentCatalogsAndPreservesTypedValidation() async throws {
    let endpoint = BehaviorEndpoint()
    // The app host always binds presentation interaction, which installs UI.Toast for SpeechPerception notices.
    let interaction = await MainActor.run {
        let windows = WindowState()
        return PresentationInteraction(
            windows: windows, navigation: NavigationState(),
            windowExecution: WindowExecutionService(state: windows, lifecycles: [:]))
    }
    let assembly = try fixtureAssembly(endpoint, interaction: interaction)
    let scheduledPaths = Set(assembly.actions.bindings.map { $0.path.description })
    #expect(!scheduledPaths.isEmpty)
    #expect(
        scheduledPaths.filter { $0.hasPrefix("Expression.") }.sorted() == [
            "Expression.express", "Expression.setExpression",
        ])
    #expect(assembly.toolPaths == scheduledPaths)
    #expect(Set(await assembly.tools.bindings().map { $0.path.description }) == scheduledPaths)
    let routes = try ActionBinding.grouped(assembly.bindings)
    #expect(routes.count == scheduledPaths.count)
    for (path, bindings) in routes {
        #expect(bindings.count == 2, "Expected one scheduled and one direct route for \(path)")
        let action = try #require(bindings.first { $0.protocols == [.action] })
        let tool = try #require(bindings.first { $0.protocols == [.tool] })
        #expect(action.directResultPolicy == tool.directResultPolicy)
    }
    for binding in assembly.bindings {
        if binding.protocols.contains(.action) {
            #expect({ if case .scheduled = binding.executionPolicy { true } else { false } }())
        } else {
            #expect({ if case .direct = binding.executionPolicy { true } else { false } }())
        }
    }
    #expect(await assembly.tools.handler(for: "Agent.Task.startTask") == nil)
    #expect(await assembly.tools.handler(for: "Editor.openWorkspace") != nil)
    #expect(await assembly.tools.handler(for: "Editor.Files.viewLines") != nil)
    #expect(await assembly.tools.handler(for: "Editor.Workspace.perform") == nil)
    try CapabilityCoverage.validate(
        actions: assembly.actions, toolPaths: assembly.toolPaths,
        capabilities: [
            AssistantAgent.runtimeCapabilities(AgentConfigurations.load(named: "Assistant").capabilities),
            SpeechPerceptionAgent.runtimeCapabilities(),
            VisionPerceptionAgent.runtimeCapabilities(),
            try ApplicationControlAgent(
                sessionID: UUID().uuidString,
                context: try AgentContextRepository(
                    agent: AgentID(rawValue: "applicationControl"), scope: UUID().uuidString,
                    state: ApplicationControlContextState())
            ).descriptor.capabilities,
            MemoryAgent.runtimeCapabilities(),
        ])
    let executor = FunctionExecutor(registry: assembly.actions)
    await #expect(throws: UIActions.ExpressionError.invalidEmotion) {
        try await executor.execute(behaviorInvocation("express", parameters: ["emotion": "invalid"]))
    }
    #expect(await endpoint.emotion == nil)
    try await executor.execute(behaviorInvocation("express", parameters: ["emotion": "smile"]))
    #expect(await endpoint.emotion == .smile)
    let tool = NodeInvocation(
        id: UUID().uuidString, fixturePath: "History.list", arguments: ["offset": "0", "limit": "1"])
    let result = try await assembly.tools.execute(
        tool, envelope: behaviorInvocation("express").testEnvelope)
    #expect(result?.callID == tool.id)
    #expect(result?.isError == false)
    let show = NodeInvocation(
        id: UUID().uuidString,
        fixturePath: "Camera.showPose",
        arguments: ["payload": "{\"sequence\":1,\"timestamp\":0,\"rotation\":0,\"people\":[]}"]
    )
    let completion = try await assembly.tools.execute(
        show, envelope: behaviorInvocation("express").testEnvelope)
    #expect(completion?.callID == show.id)
    #expect(completion?.isError == false && completion?.completion == .completed)
    #expect(await endpoint.pose?.people.isEmpty == true)
}

@Test(.actionCatalog) func behaviorAssemblyRejectsMissingInternalToolBeforeRuntimeStarts() throws {
    let permissions = try CapabilityRegistry(internalTools: [InternalTool(path: "Missing.Control.tool")])
    #expect(throws: HarnessError.forbiddenTool) {
        let assembly = try BehaviorAssembly(actionModules: [], toolModules: [])
        try CapabilityCoverage.validate(
            actions: assembly.actions, toolPaths: assembly.toolPaths, capabilities: [permissions])
    }
}

@Test(.actionCatalog) func behaviorModulesRejectDuplicatesInvalidPathsAndExcessCapacity() throws {
    let tool = FixtureToolModule(definitions: [ActionBinding(path: "Fixture.Control.fixture", handler: { _ in "ok" })])
    #expect(throws: FixtureRouteError.duplicateHandler) { try DirectFixture(modules: [tool, tool]) }
    #expect(throws: FixtureRouteError.invalidDefinition("bad path")) {
        try DirectFixture(modules: [
            FixtureToolModule(definitions: [ActionBinding(path: "bad path", handler: { _ in "" })])
        ])
    }
    #expect(throws: FixtureRouteError.queueFull) { try DirectFixture(modules: Array(repeating: tool, count: 33)) }
    let action = FixtureActionModule(definitions: [
        ActionBinding(
            path: ActionIdentifier(domain: "Fixture", module: "Control", function: "apply"), displayName: "测试动作",
            kind: .state,
            completion: "Committed.",
            handler: { _ in })
    ])
    #expect(
        throws: ActionExecutionError.duplicateDefinition(
            ActionIdentifier(domain: "Fixture", module: "Control", function: "apply"))
    ) {
        try ScheduledFixture(modules: [action, action])
    }
}

@Test(.actionCatalog) func additionalBehaviorModulesExecuteWithoutAnApplicationHost() async throws {
    let endpoint = BehaviorEndpoint()
    let path = ActionIdentifier(domain: "Fixture", module: "Control", function: "smile")
    let resource = ResourceID(rawValue: "fixture.output")
    let action = FixtureActionModule(definitions: [
        ActionBinding(
            path: path, displayName: "测试动作", kind: .state, completion: "Expression accepted.", resources: [resource],
            handler: {
                try await endpoint.presentExpression(.smile, invocation: $0)
            })
    ])
    let tool = FixtureToolModule(definitions: [
        ActionBinding(
            path: "Fixture.Control.read", resources: [ActionResource(rawValue: resource.rawValue)],
            handler: { _ in
                await endpoint.emotion?.rawValue ?? "clear"
            })
    ])
    let assembly = try BehaviorAssembly(actionModules: [action], toolModules: [tool])
    #expect(
        try assembly.actions.definition(
            for: ActionIdentifier(domain: path.domain, module: path.module, function: path.function)
        ).resources == [ActionResource(rawValue: resource.rawValue)])
    #expect(
        await assembly.tools.resources(for: "Fixture.Control.read") == [ActionResource(rawValue: resource.rawValue)])
    let invocation = FunctionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("fixture")),
        call: ActionCall(actionPath: path))
    try await FunctionExecutor(registry: assembly.actions).execute(invocation)
    let result = try await assembly.tools.execute(
        NodeInvocation(id: UUID().uuidString, fixturePath: "Fixture.Control.read", arguments: [:]),
        envelope: invocation.testEnvelope)
    #expect(result?.value == "smile")
}

@Test(.actionCatalog) func cameraToolsValidateBeforeEffectsAndKeepCompletionSemantics() async throws {
    let endpoint = BehaviorEndpoint()
    let executor = try DirectFixture(modules: [
        CameraActionApp(
            capture: CameraCapture(camera: endpoint), perception: CameraPerception(camera: endpoint),
            video: CameraVideo(camera: endpoint), nativeAlbum: nil)
    ])
    let envelope = behaviorInvocation("express").testEnvelope
    for name in ["open", "close", "flip"] {
        let result = try await executor.execute(
            NodeInvocation(
                id: UUID().uuidString, fixturePath: "Camera." + name,
                arguments: name == "flip" ? ["facing": "front"] : [:]),
            envelope: envelope)
        #expect(result == nil)
    }
    #expect(await endpoint.cameraCalls == ["open", "close", "flip:front"])
    let invalid = try #require(
        try await executor.execute(
            NodeInvocation(
                id: UUID().uuidString, fixturePath: "Camera.flip", arguments: ["facing": "front", "unexpected": "yes"]),
            envelope: envelope))
    #expect(invalid.isError)
    #expect(invalid.value == ActionArguments.ValidationError.invalidKeys.errorDescription)
    for arguments in [[:], ["facing": "rear"], ["facing": ""], ["facing": "Front"]] {
        let rejected = try #require(
            try await executor.execute(
                NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.flip", arguments: arguments),
                envelope: envelope))
        #expect(rejected.isError)
    }
    #expect(await endpoint.cameraCalls == ["open", "close", "flip:front"])
    _ = try await executor.execute(
        NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.flip", arguments: ["facing": "back"]),
        envelope: envelope)
    #expect(await endpoint.cameraCalls.last == "flip:back")

    #expect(await endpoint.cameraCalls.count == 4)
    let cancelled = Task {
        try Task.checkCancellation()
        try await Task.sleep(for: .seconds(30))
        return try await executor.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.open", arguments: [:]),
            envelope: envelope)
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await endpoint.cameraCalls.count == 4)
}

private struct UnavailableCameraEndpoint: CameraControlCapability {
    func setEnabled(_ enabled: Bool, invocation: any FunctionInput) async throws {
        throw CameraControlError.permissionDenied
    }
    func flip(_ facing: CameraActions.Facing, invocation: any FunctionInput) async throws {
        throw CameraControlError.disabled
    }
}

@Test(.actionCatalog) func cameraToolsRecordHostFailureWithoutSuccessFeedback() async throws {
    let executor = try DirectFixture(modules: [
        CameraActionApp(
            capture: CameraCapture(camera: UnavailableCameraEndpoint()),
            perception: CameraPerception(camera: UnavailableCameraEndpoint()),
            video: CameraVideo(camera: UnavailableCameraEndpoint()), nativeAlbum: nil)
    ])
    let envelope = behaviorInvocation("express").testEnvelope
    let open = try #require(
        try await executor.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.open", arguments: [:]),
            envelope: envelope))
    #expect(open.isError && open.failureCode == .permissionDenied)
    let flip = try #require(
        try await executor.execute(
            NodeInvocation(id: UUID().uuidString, fixturePath: "Camera.flip", arguments: ["facing": "back"]),
            envelope: envelope))
    #expect(flip.isError && flip.failureCode?.rawValue == "disabled")
}

@Test(.actionCatalog) func unifiedUIDomainBindsExpressionAndGazeWithoutChangingValidation() async throws {
    let endpoint = BehaviorEndpoint()
    let assembly = try BehaviorAssembly(capabilityModules: [
        ExpressionActionApp(presentation: endpoint), AvatarActionApp(gaze: GazeControl(updates: endpoint)),
    ])
    let actions = assembly.actions
    let tools = assembly.tools
    try await FunctionExecutor(registry: actions).execute(
        behaviorInvocation("setExpression", parameters: ["emotion": "smile"]))
    let envelope = behaviorInvocation("setExpression").testEnvelope
    let response = try await tools.execute(
        NodeInvocation(
            id: UUID().uuidString, fixturePath: "Avatar.moveEyes", arguments: ["x": "0.25", "y": "-0.5"]),
        envelope: envelope)
    #expect(response == nil)
    #expect(await endpoint.emotion == .smile)
    let accepted = await endpoint.gaze
    #expect(accepted?.x == 0.25 && accepted?.y == -0.5)
    let invalid = try await tools.execute(
        NodeInvocation(id: UUID().uuidString, fixturePath: "Avatar.moveEyes", arguments: ["x": "1.1", "y": "0"]),
        envelope: envelope)
    #expect(invalid?.isError == true && invalid?.failureCode == .invalidArguments)
    #expect(await endpoint.gaze == accepted)
}

struct UnusedDeviceControl: DeviceControlCapability {
    func control(_ request: DeviceControlRequest, invocation: any FunctionInput) async throws -> DeviceControlOutcome {
        throw DeviceControlError.unavailable
    }
    func readStatus() async throws -> BluetoothDeviceStatus { throw DeviceControlError.unavailable }
}

@MainActor private final class EndpointCameraFixture: CameraControlCapability {
    private(set) var calls = 0
    let receipt = CameraPhotoCommandReceipt(
        previewID: "captured-photo", state: .saved, alreadySaved: true, feedbackIssues: ["first", "第二个反馈"])
    var failure: (any Error)?
    func setEnabled(_ enabled: Bool, invocation: any FunctionInput) async throws { calls += 1 }
    func flip(_ facing: CameraActions.Facing, invocation: any FunctionInput) async throws { calls += 1 }
    func savePhoto(_ id: String?, invocation: any FunctionInput) async throws -> CameraPhotoCommandReceipt {
        calls += 1
        if let failure { throw failure }
        return receipt
    }
}

private func endpointInvocation(source: String, session: String)
    -> FunctionInvocation
{
    FunctionInvocation(
        call: FunctionRequest(
            actionPath: .init(domain: "Camera", module: "", function: "savePhoto"), parameters: [:]),
        context: .init(
            source: source, sessionID: session, inputID: "input"),
        executionID: UUID().uuidString, results: ActionReportStore())
}

@Test(.actionCatalog) @MainActor func cameraEndpointAdmitsLiveCallsAcrossSessionsAndRejectsExpiredCalls()
    async throws
{
    let native = EndpointCameraFixture()
    let endpoint = CameraExecutionEndpoint(camera: native)
    let first = endpointInvocation(source: "visionPerception", session: "first").admittedForTest()
    let second = endpointInvocation(source: "assistant", session: "second").admittedForTest()
    defer { second.stateContext?.close() }
    #expect(try await endpoint.savePhoto(nil, invocation: first) == native.receipt)
    var nested = endpointInvocation(source: "visionPerception", session: "first")
    nested.stateContext = ActionStateContext(nested, parent: try #require(first.stateContext))
    let child = nested
    defer { child.stateContext?.close() }
    first.stateContext?.close()
    await #expect(throws: NodeError.self) {
        try await endpoint.savePhoto(nil, invocation: child)
    }
    await #expect(throws: NodeError.self) {
        try await endpoint.savePhoto(nil, invocation: first)
    }
    await #expect(throws: NodeError.self) {
        try await endpoint.savePhoto(nil, invocation: endpointInvocation(source: "assistant", session: "second"))
    }
    #expect(try await endpoint.savePhoto(nil, invocation: second) == native.receipt)
    #expect(native.calls == 2)
    native.failure = CameraControlError.permissionDenied
    await #expect(throws: CameraControlError.permissionDenied) {
        try await endpoint.savePhoto(nil, invocation: second)
    }
}

@Test(.actionCatalog) func actionsDoNotDeclareAgentTaskControls() throws {
    let endpoint = BehaviorEndpoint()
    let assembly = try fixtureAssembly(endpoint)
    // Task and Skill controls belong to Agents and are never registered as Actions.
    let path = ActionIdentifier(domain: "Agent", module: "Task", function: "startTask")
    #expect(assembly.functions.find(path) == nil)
    #expect(!CapabilityModules.declarations.contains { $0.path.domain == "Agent" })
}

@MainActor private final class EndpointVoiceFixture: VoiceOutputHandling {
    private(set) var plays = 0
    private(set) var captions = 0
    private(set) var listening: [Bool] = []
    func requireListeningStart() throws {}
    func applyListening(
        _ policy: SpeechActions.ListeningPolicy, userInitiated: Bool, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput
    ) async throws { listening.append(policy.enabled) }
    func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws {}
    func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws {}
    func setVolume(_ volume: Double) { volumes.append(volume) }
    private(set) var volumes: [Double] = []
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws { plays += 1 }
    func present(_ text: String, invocation: any FunctionInput) throws { captions += 1 }
    func presentTranscript(_ text: String, invocation: any FunctionInput) throws {}
    func finishTranscript(invocation: any FunctionInput) throws {}
    func beginReplyTurn(invocation: any FunctionInput) throws {}
    func presentVoiceState(_ state: UIActions.VoiceState, invocation: any FunctionInput) throws {}
    func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {}
    func restoreExpression(invocation: any FunctionInput) async throws {}
    func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) throws {}
    func observeTranscript(_ text: String, turnID: String) {}
    func show(_ envelope: ActionOutputObservation) async {}
}

@Test(.actionCatalog) @MainActor func domainEndpointBindingsAreAtomicAndRetiredOwnersCannotUnbindReplacements()
    async throws
{
    let ui = UIContainer()
    let endpoints = ActionEndpoints(
        cameraControl: EndpointCameraFixture(),
        effects: ui.home.effects, expressions: ui.home.expressions,
        homeBluetooth: ui.home.conversation)
    let first = EndpointVoiceFixture()
    let replacement = EndpointVoiceFixture()
    let invocation = endpointInvocation(source: "assistant", session: "root")
    await endpoints.speech.setVolume(0.35)
    try endpoints.bindVoice(first)
    #expect(first.volumes == [0.35])
    await endpoints.speech.setVolume(1)
    #expect(first.volumes == [0.35, 1])
    #expect(throws: ActionHostError.scopeClosed) { try endpoints.bindVoice(replacement) }
    endpoints.unbindVoice(replacement)
    try await endpoints.speech.play(source: .cached("audio"), invocation: invocation)
    try await endpoints.presentation.present("caption", invocation: invocation)
    #expect(first.plays == 1 && first.captions == 1 && replacement.plays == 0)
    endpoints.unbindVoice(first)
    await #expect(throws: ActionHostError.scopeClosed) {
        try await endpoints.speech.play(source: .cached("audio"), invocation: invocation)
    }
    try endpoints.bindVoice(replacement)
    endpoints.unbindVoice(first)
    try await endpoints.speech.play(source: .cached("audio"), invocation: invocation)
    try await endpoints.presentation.present("caption", invocation: invocation)
    #expect(replacement.plays == 1 && replacement.captions == 1)
    endpoints.unbindVoice(replacement)
}

@Test(.actionCatalog) @MainActor func listeningControlRejectsExpiredCallsAndMissingVoice() async throws {
    let endpoint = SpeechExecutionEndpoint()
    let input = endpointInvocation(source: "assistant", session: "root").admittedForTest()
    defer { input.stateContext?.close() }
    await #expect(throws: ActionHostError.scopeClosed) {
        try await endpoint.setListening(enabled: false, invocation: input)
    }
    let voice = EndpointVoiceFixture()
    try endpoint.bind(voice)
    let expired = endpointInvocation(source: "assistant", session: "root").admittedForTest()
    expired.stateContext?.close()
    await #expect(throws: NodeError.self) {
        try await endpoint.setListening(enabled: true, invocation: expired)
    }
    #expect(voice.listening.isEmpty)
    let app = SpeechActionApp(listener: SpeechListener(listening: endpoint))
    let listening = try #require(app.appStates.first { $0.declaration.path.description == "Speech.listening" })
    try await endpoint.setListening(enabled: true, invocation: input)
    let active = try JSONSerialization.jsonObject(with: await listening.read().facts) as? [String: Any]
    #expect(active?["enabled"] as? Bool == true && active?["revision"] as? Int == 1)
    try await endpoint.setListening(enabled: false, invocation: input)
    let stopped = try JSONSerialization.jsonObject(with: await listening.read().facts) as? [String: Any]
    #expect(stopped?["enabled"] as? Bool == false && stopped?["revision"] as? Int == 2)
    #expect(voice.listening == [true, false])
    endpoint.unbind(voice)
    await #expect(throws: ActionHostError.scopeClosed) {
        try await endpoint.setListening(enabled: true, invocation: input)
    }
}

@Test(.actionCatalog) @MainActor
func sharedSpeechGatePreservesListeningAcrossSessions() async throws {
    let endpoint = SpeechExecutionEndpoint()
    let voice = EndpointVoiceFixture()
    try endpoint.bind(voice)
    defer { endpoint.unbind(voice) }
    let host = ActionsContainer()
    let app = SpeechActionApp(listener: SpeechListener(listening: endpoint))
    try host.configure(BehaviorAssembly(capabilityModules: [app]))
    try host.configureExecution(resources: [])
    try host.start()
    let shell = try host.shell
    let first = try await shell.register(
        owner: .init(endpoint: "assistant", incarnation: "one"))
    let second = try await shell.register(
        owner: .init(endpoint: "writer", incarnation: "two"))
    let node = try host.root.node(Speech.self)
    let listening = Speech.States.listening
    #expect(try await !second.read(listening).enabled)
    let round = try await first.start(roundID: "microphone")
    try await round.push(Speech.setListening(enabled: true)).wait()
    try await round.push(Speech.setSpeaking(enabled: false)).wait()
    #expect(try await round.end().results().status == .succeeded)
    #expect(try await !second.read(Speech.States.speaking).enabled)
    #expect(try await first.read(listening).enabled)
    #expect(try await second.read(listening).enabled)
    #expect(try await node.read(listening).revision == 1)
    #expect(voice.listening == [true])
    try await first.close()
    try await node.call(Speech.setListening(enabled: false))
    #expect(try await !second.read(listening).enabled)
    let replacement = try await shell.register(
        owner: .init(endpoint: "assistant", incarnation: "three"))
    let next = try await replacement.start(roundID: "replacement")
    try await next.push(Speech.setListening(enabled: true)).wait()
    #expect(try await next.end().results().status == .succeeded)
    #expect(voice.listening == [true, false, true])
    try await host.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func speechListeningSurvivesRebindingAndReportsHoldsWithoutGrantingCapture() async throws {
    let endpoint = SpeechExecutionEndpoint()
    let original = EndpointVoiceFixture()
    try endpoint.bind(original)
    let host = ActionsContainer()
    let app = SpeechActionApp(listener: SpeechListener(listening: endpoint), events: endpoint.events)
    try host.configure(BehaviorAssembly(capabilityModules: [app]))
    try host.configureExecution(resources: [])
    try host.start()
    let node = try host.root.node(Speech.self)
    let events = try node.listen(Speech.Events.listeningChanged)
    try await node.call(Speech.setListening(enabled: true))
    endpoint.unbind(original)
    #expect(try await node.read(Speech.States.listening).enabled)
    let replacement = EndpointVoiceFixture()
    try endpoint.bind(replacement)
    #expect(replacement.listening.isEmpty)
    #expect(try await !node.read(Speech.States.status).capturing)
    endpoint.events.runtime.hold(true)
    endpoint.events.runtime.hold(true)
    let held = try await node.read(Speech.States.listening)
    #expect(held.enabled && held.paused && held.revision == 1)
    endpoint.events.runtime.hold(false)
    try await node.call(Speech.setListening(enabled: false))
    endpoint.events.runtime.hold(true)
    events.cancel()
    var transitions: [SpeechActions.ListeningPolicy] = []
    for try await value in events { transitions.append(value) }
    #expect(transitions.map(\.revision) == [1, 1, 1, 2])
    #expect(transitions.map(\.paused) == [false, true, false, false])
    #expect(replacement.listening == [false])
    try await host.stop()
}

@Test(.actionCatalog) func listeningCatalogUsesStartupBindingsAndFailsWithoutCapability() async throws {
    let registry = try fixtureAssistantRegistry()
    #expect(!registry.actions.contains { $0.path.description == "Speech.Playback.speak" })
    #expect(!registry.actions.contains { $0.path.description == "Speech.update" })
    let expanded = try fixtureAssistantRegistry(loading: ["Speech.Playback"])
    #expect(expanded.actions.contains { $0.path.description == "Speech.Playback.speak" })
    let module = SpeechActionApp(
        listener: SpeechListener(listening: nil), player: SpeechPlayer(playback: BehaviorEndpoint()),
        nativeGesture: nil, nativeDetection: nil)
    for enabled in ["true", "false"] {
        let path = ActionIdentifier(domain: "Speech", module: "", function: "setListening")
        let binding = try #require(registry.actions.first { $0.path.description == path.description })
        #expect(binding.alias == path.description && binding.path.nodePath == "Speech")
        let definition = try #require(module.definitions.first { $0.path == path })
        let input = FunctionInvocation(
            call: .init(actionPath: path, parameters: ["enabled": enabled]),
            context: .init(source: "assistant", sessionID: "root", inputID: UUID().uuidString, sequence: 1),
            executionID: UUID().uuidString, results: ActionReportStore())
        await #expect(throws: SpeechActionError.listeningUnavailable) {
            try await definition.handler(input)
        }
    }
}
