import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import StorageFiles
import Synchronization
import Testing

@testable import Actions
@testable import Agents

private actor SpeechEntryProbe {
    private(set) var ids: [SpeechPlaybackSource] = []
    func accept(_ id: SpeechPlaybackSource) { ids.append(id) }
}
private func authoringInvocation(_ parameters: [String: String]) -> ActionInvocation {
    ActionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("test")),
        call: ActionCall(
            actionPath: ActionPath(domain: "Speech", module: "Playback", function: "speak"),
            parameters: parameters))
}

@Test(.actionCatalog) func speechEntryRejectsInvalidTransportBeforeInvokingPlayback() async throws {
    let probe = SpeechEntryProbe()
    let id = UUID().uuidString
    for parameters in [
        [:], ["fileID": id, "audioID": id], ["fileID": "invalid"], ["audioID": "invalid"],
        ["audioID": id, "text": "hidden synthesis"],
        ["audioID": String(repeating: "a", count: 37)],
    ] {
        await #expect(throws: SpeechActionError.missingAudio) {
            try await SpeechPlaybackOperation.play(invocation: authoringInvocation(parameters)) { id, _ in
                await probe.accept(id)
            }
        }
    }
    #expect(await probe.ids.isEmpty)
    try await SpeechPlaybackOperation.play(invocation: authoringInvocation(["audioID": id])) { id, _ in
        await probe.accept(id)
    }
    try await SpeechPlaybackOperation.play(invocation: authoringInvocation(["fileID": id])) { source, _ in
        await probe.accept(source)
    }
    #expect(await probe.ids == [.cached(id), .file(try #require(UUID(uuidString: id)))])
}

@Test func persistentAudioPlaysFromTheBeginningOnEachCall() async throws {
    let files = try MemoryFileStore()
    let id = UUID()
    let samples = Data(repeating: 0x30, count: 65540)
    try await PersistentAudioFile(samples: samples, sampleRate: 24000).write(id, to: files)
    let player = SpeechPlayback(store: AudioCache())
    for _ in 0..<2 {
        try await player.play(fileID: id, files: files, invocation: authoringInvocation(["fileID": id.uuidString])) {
            stream, _ in
            var bytes = Data()
            while let frame = try await stream.next() {
                #expect(frame.format.sampleRate == 24000)
                bytes.append(frame.data)
            }
            #expect(bytes == samples)
        }
    }
}

private enum AuthoringFailure: Error { case device }
@Test(.actionCatalog) func speechEntryPreservesDependencyFailureAndPostEffectCancellation() async throws {
    let invocation = authoringInvocation(["audioID": UUID().uuidString])
    await #expect(throws: AuthoringFailure.self) {
        try await SpeechPlaybackOperation.play(invocation: invocation) { _, _ in throw AuthoringFailure.device }
    }
    let probe = SpeechEntryProbe()
    let task = Task {
        try await SpeechPlaybackOperation.play(invocation: invocation) { id, _ in
            await probe.accept(id)
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await probe.ids.count == 1)
}

private struct UnifiedAuthoringToolModule: ToolModule {
    let definitions: [ActionBinding]
}

@Node(path: "Fixture.Control", doc: "Fixture")
private final class UnifiedAuthoringFixture: Sendable {

    @Action(
        name: "shared",
        doc: .init(
            name: "Fixture",
            strings: [
                "en": ["Control.shared.title": "Shared native value", "Control.shared.doc": "Shared native value"]
            ]),
        resources: [.init(rawValue: "fixtureResource")], timeout: .seconds(2))
    public func handleShared() {}

    @Node(path: "Fixture.Control.Session", doc: "Fixture")
    final class Session: Sendable {
        @State(name: "current", type: .string)
        let value: String
        init(value: String) { self.value = value }
    }

}

@Node(path: "Fixture.Reader", doc: .init(name: "Fixture", strings: [:]))
private final class ReaderFixture: Sendable {
    @State(name: "title")
    let title: String

    init(_ title: String) { self.title = title }

    @Action(name: "read")
    func read(limit: Int?) -> String {
        String(title.prefix(limit ?? title.count))
    }

    private func internalTitle() -> String { title }
}

@Test @MainActor func instanceNodeBindsOnlyAnnotatedMembersToTheSameOwner() async throws {
    let owner = ReaderFixture("window A")
    let function = try #require(owner.nodeFunctions.first)
    #expect(owner.nodeFunctions.count == 1)
    #expect(function.path.description == "Fixture.Reader.read")
    #expect(function.declaration?.parameters == [.init("limit", type: .integer, required: false)])
    #expect(function.declaration?.resultType == "String")
    let reader = try #require(owner.nodeStates.first)
    #expect(reader.declaration.path.description == "Fixture.Reader.title")
    let snapshot = try await reader.read()
    #expect(try JSONDecoder().decode(String.self, from: snapshot.facts) == "window A")
}

@Test func macroPathsRemainIndependentOfSwiftNames() {
    #expect(UnifiedAuthoringFixture.handleSharedDeclaration.path.description == "Fixture.Control.shared")
    #expect(
        UnifiedAuthoringFixture.Session.valueState.declaration.path.description == "Fixture.Control.Session.current")
}

@Test(.actionCatalog) func unifiedActionAttributeExecutesOneNativeHandlerThroughBothProtocols() async throws {
    let definition = ActionBinding(
        function: UnifiedAuthoringFixture.handleSharedDefinition(completing: { invocation in
            .value(try ActionArguments(invocation.call.parameters).requiredString("value", maximumUTF8Bytes: 32))
        }), protocols: [.action, .tool], executionPolicy: .direct, directResultPolicy: .returning
    )
    let actionRegistry = try ActionRegistry(definitions: [definition])
    let nativeRegistry = try ToolRegistry(modules: [UnifiedAuthoringToolModule(definitions: [definition])])
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("authoring"))
    let invocation = ActionInvocation(
        source: .assistant, input: input,
        call: ActionCall(
            actionPath: .init(domain: "Fixture", module: "Control", function: "shared"),
            parameters: ["value": "same outcome"]))
    let scheduled = try await ActionExecutor(registry: actionRegistry).execute(invocation)
    let native = try #require(
        try await ToolExecutor(registry: nativeRegistry).execute(
            ToolRequest(
                id: UUID().uuidString, toolPath: "Fixture.Control.shared",
                arguments: ["value": "same outcome"]),
            context: invocation.context))
    #expect(scheduled == .value("same outcome"))
    #expect(native.completion == scheduled && native.value == "same outcome")
    #expect(definition.protocols == [.action, .tool])
    #expect(definition.resources == [.init(rawValue: "fixtureResource")])
    #expect(definition.timeout == .seconds(2))
}

@Node(path: "Fixture.Typed", doc: "Fixture")
private final class TypedArgumentFixture: Sendable {
    let hits = Mutex(0)

    @Action(name: "read")
    func read(count: Int, invocation: any FunctionInput, enabled: Bool?) -> String {
        hits.withLock { $0 += 1 }
        return "\(invocation.call.actionPath):\(count):\(enabled == true)"
    }
}

@Test func typedArgumentsReturnParameterErrorsAndContinueOnTheSameBinding() async throws {
    let owner = TypedArgumentFixture()
    let function = try #require(owner.nodeFunctions.first)
    #expect(
        function.declaration?.parameters == [
            .init("count", type: .integer), .init("enabled", type: .boolean, required: false),
        ])
    let binding = ActionBinding(
        function: function, protocols: [.action, .tool], executionPolicy: .direct, directResultPolicy: .returning)
    let scheduler = ChannelScheduler(registry: try ActionRegistry(definitions: [binding]))
    let tools = try ToolExecutor(registry: ToolRegistry(modules: [UnifiedAuthoringToolModule(definitions: [binding])]))
    let input = AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("typed"))
    for (arguments, message): ([String: String], String) in [
        ([:], "Missing required Action argument 'count'."),
        (["count": ""], "Invalid value for Action argument 'count'."),
        (["count": "2", "enabled": "yes"], "Invalid value for Action argument 'enabled'."),
        (["count": "2", "unknown": "secret"], "Invalid Action argument keys."),
    ] {
        let call = ActionInvocation(
            source: .assistant, input: input,
            call: ActionCall(
                actionPath: .init(domain: "Fixture", module: "Typed", function: "read"), parameters: arguments))
        let id = try await scheduler.enqueue(invocation: call)
        do { try await scheduler.finish(scope: .input(input.id), source: .assistant) } catch is ActionArguments
            .ValidationError
        {}
        let record = try #require(await scheduler.executionSnapshot().records.first { $0.id == id })
        #expect(record.phase == .failed && record.failureDescription == message)
        guard case .report(let report) = record.completion else {
            Issue.record("Scheduled conversion failure lost its Action report")
            continue
        }
        #expect(report.executionFailure == .invalidArguments && report.failureDescription == message)
        let result = try #require(
            try await tools.execute(
                ToolRequest(id: UUID().uuidString, toolPath: function.path.description, arguments: arguments),
                context: call.context))
        #expect(result.isError && result.value == message)
    }
    #expect(owner.hits.withLock { $0 } == 0)
    for (arguments, expected) in [(["count": "3"], "false"), (["count": "3", "enabled": "true"], "true")] {
        let call = ActionInvocation(
            source: .assistant, input: input,
            call: ActionCall(
                actionPath: .init(domain: "Fixture", module: "Typed", function: "read"), parameters: arguments))
        #expect(
            try await ActionExecutor.perform(call, definition: function) == .value("Fixture.Typed.read:3:" + expected))
    }
    #expect(owner.hits.withLock { $0 } == 2)
    let catalog = try CapabilityRegistry(tools: [
        ToolRegistration(alias: "read", declaration: TypedArgumentFixture.readDeclaration)
    ])
    let native = try ToolCallParser.parse(
        id: "typed", alias: "read", argumentsJSON: Data(#"{"count":3,"enabled":true}"#.utf8), capabilities: catalog)
    #expect(native.scalarArguments == ["count": .integer(3), "enabled": .boolean(true)])
    for invalid in [
        #"{"count":3.5}"#, #"{"count":65.000000000000001}"#, #"{"count":true}"#, #"{"count":1,"enabled":1}"#,
    ] {
        #expect(throws: GenerationError.invalidParameters) {
            try ToolCallParser.parse(id: "bad", alias: "read", argumentsJSON: Data(invalid.utf8), capabilities: catalog)
        }
    }
    let response = try await tools.execute(native.executionRequest, context: authoringInvocation([:]).context)
    #expect(response?.value == "Fixture.Typed.read:3:true")
    let request = FunctionRequest(
        actionPath: function.path, scalarArguments: ["count": 3, "enabled": true, "gain": 1.0, "zero": .number(-0.0)])
    let snapshot = try ActionInvocationSnapshot(request)
    let archived = try snapshot.archived(at: UUID().uuidString)
    let restored = try archived.restoring(from: JSONEncoder().encode(snapshot))
    #expect(restored.scalarArguments == request.scalarArguments)
    await scheduler.shutdown()
}

private actor ListeningEntryProbe: SpeechListeningCapability {
    private(set) var enabled: [Bool] = []
    let failure: Bool
    init(failure: Bool = false) { self.failure = failure }
    func setListening(enabled: Bool, invocation: any FunctionInput) throws {
        if failure { throw AuthoringFailure.device }
        self.enabled.append(enabled)
    }
    func updateListening(
        enabled: Bool, paused: Bool, revision: UInt64, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput
    ) throws { throw AuthoringFailure.device }
}

@Test(.actionCatalog) func listeningActionRejectsPolicyArgumentsAndPreservesFailuresAndCancellation() async throws {
    let probe = ListeningEntryProbe()
    for parameters in [
        [:], ["enabled": "maybe"], ["enabled": "true", "revision": "1"],
        ["enabled": "false", "paused": "false"],
    ] {
        await #expect(throws: ActionArguments.ValidationError.self) {
            try await SpeechListeningOperation.setListening(invocation: authoringInvocation(parameters), using: probe)
        }
    }
    #expect(await probe.enabled.isEmpty)
    let start = authoringInvocation(["enabled": "true"])
    let stop = authoringInvocation(["enabled": "false"])
    try await SpeechListeningOperation.setListening(invocation: start, using: probe)
    try await SpeechListeningOperation.setListening(invocation: stop, using: probe)
    #expect(await probe.enabled == [true, false])
    await #expect(throws: AuthoringFailure.self) {
        try await SpeechListeningOperation.setListening(invocation: stop, using: ListeningEntryProbe(failure: true))
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await SpeechListeningOperation.setListening(invocation: start, using: probe)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await probe.enabled == [true, false])
}

@Node(path: "Fixture.Pausable", doc: .init(name: "Fixture", strings: [:]))
private final class PausableOwner: Sendable {
    let events = Mutex<[String]>([])

    @Action(name: "run", pause: Self.pause, resume: Self.resume)
    func run(_ input: any FunctionInput) async throws {
        events.withLock { $0.append("run") }
    }

    private func pause(_ input: any FunctionInput) async throws {
        events.withLock { $0.append("pause:" + (ActionTagRuntime.current.owner ?? "missing")) }
    }

    private func resume(_ input: any FunctionInput) async throws {
        events.withLock { $0.append("resume:" + (ActionTagRuntime.current.owner ?? "missing")) }
    }
}

@Test func macroControlCallbacksBindOwnerAndOriginalScope() async throws {
    let owner = PausableOwner()
    let function = try #require(owner.nodeFunctions.first)
    #expect(function.controlCapabilities == ["pause", "resume"])
    #expect(function.declaration?.controls == ["pause", "resume"])
    let captured = Mutex<(any ActionPauseControl)?>(nil)
    try await ActionTagRuntime.$current.withValue(.init(owner: "invocation-A")) {
        try await ActionControlRegistration.$register.withValue({ control in
            captured.withLock { $0 = control }
        }) {
            _ = try await function.handler(authoringInvocation([:]))
        }
    }
    let control = try #require(captured.withLock { $0 })
    try await control.pause()
    try await control.resume()
    #expect(owner.events.withLock { $0 } == ["run", "pause:invocation-A", "resume:invocation-A"])
}

@Test func waitWithoutTimeCompletesWithoutSleeping() async throws {
    let durations = Mutex<[Duration]>([])
    let sleep: @Sendable (Duration) async throws -> Void = { duration in
        durations.withLock { $0.append(duration) }
    }
    let node = SystemActions(sleep: sleep)
    try await node.wait(authoringInvocation([:]))
    try await node.wait(authoringInvocation(["unused": "ignored"]))
    #expect(durations.withLock { $0.isEmpty })
    try await node.wait(authoringInvocation(["time": "0.5", "unused": "ignored"]))
    #expect(durations.withLock { $0 } == [.milliseconds(500)])
    await #expect(throws: ActionArguments.ValidationError.self) {
        try await node.wait(authoringInvocation(["time": "bad"]))
    }
    #expect(durations.withLock { $0.count } == 1)
    let function = try #require(node.nodeFunctions.first { $0.path == SystemActions.waitDeclaration.path })
    try await ActionTagRuntime.$current.withValue(.init(boundary: .start)) {
        _ = try await function.handler(authoringInvocation(["time": "1"]))
    }
    #expect(durations.withLock { $0 } == [.milliseconds(500), .seconds(1)])
}

@Test @MainActor func systemUsesGeneratedInstanceFunctionsAndPropertyState() async throws {
    let node = SystemActions()
    #expect(Set(node.nodeFunctions.map { $0.path.description }) == ["load", "unload", "set", "unset", "wait", "send"])
    #expect(SystemActions.nodeDefinition.declarations().count == 6)
    let state = try #require(node.nodeStates.first)
    #expect(node.nodeStates.count == 1)
    #expect(state.declaration.path.description == "GlobalState")
    let value = try await state.read()
    #expect(try JSONDecoder().decode([String: String].self, from: value.facts).isEmpty)
    #expect(throws: ActionExecutionError.invalidInvocation) {
        try node.loadFromArguments(ActionArguments(["path": ""]))
    }
    #expect(throws: ActionArguments.ValidationError.missing("value")) {
        try node.setFromArguments(ActionArguments(["key": "missing-value"]))
    }
}

@Node(path: "Fixture.Media", doc: .init(name: "Fixture", strings: [:]))
private final class MediaStateOwner: Sendable {
    private let image = ContextImage(id: "capture", width: 1, height: 1, data: Data([8]), description: "Preview")

    @State(name: "latest", type: .image)
    var latest: MultimodalContextSnapshot {
        .init(facts: Data("null".utf8), images: [image])
    }

    @State(name: "stored", type: .image)
    func stored() async throws -> MultimodalContextSnapshot { latest }

    @State(name: "observed", type: .image)
    func observed() async throws -> MultimodalContextSnapshot {
        .init(facts: try JSONEncoder().encode("shared"), images: [image])
    }
}

@Test @MainActor func instanceMediaStatesShareRawBytesAcrossConsumers() async throws {
    let owner = MediaStateOwner()
    #expect(owner.nodeStates.count == 3)
    let latest = try #require(owner.nodeStates.first { $0.declaration.path.function == "latest" })
    let stored = try #require(owner.nodeStates.first { $0.declaration.path.function == "stored" })
    #expect(try await stored.read().images.first?.data == Data([8]))
    let observed = try #require(owner.nodeStates.first { $0.declaration.path.function == "observed" })
    #expect(try await latest.read().images.first?.data == Data([8]))
    let sample = try await observed.read()
    #expect(try JSONDecoder().decode(String.self, from: sample.facts) == "shared")
    #expect(sample.images.first?.description == "Preview")
}

@Test(.actionCatalog) func appEntriesPublishAnnotatedMembersFromRootAndChildNodes() throws {
    for app in CapabilityModules.apps {
        #expect(Set(app.actions.map(\.path)).count == app.actions.count)
        #expect(app.actions.allSatisfy { $0.path.domain == app.id && $0.path.isValid })
    }
    #expect(AlbumActionApp.actions.contains(AlbumActionApp.zoomPhotoDeclaration))
    let settings = try #require(CapabilityModules.apps.first { $0.id == "Settings" })
    #expect(settings.actions.contains { $0.path == SettingsBluetooth.controlDeclaration.path })
    let history = try #require(CapabilityModules.apps.first { $0.id == "History" })
    #expect(history.actions.contains { $0.path == HistoryActionApp.listDeclaration.path })
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
    for app in CompiledAppIndex.apps {
        for node in [app.nodeDefinition] + app.childDefinitions {
            let declared = Set(node.declarations().map(\.path))
            guard !declared.isEmpty else { continue }
            let view = try directory.project(.init([node.path]))
            let reflected = try ActionTreePrompt(view: view)
            #expect(declared.isSubset(of: reflected.manifest.actions.map(\.path)))
            let registry = try CapabilityRegistry(
                actions: view.declarations.map { .init(alias: $0.path.description, declaration: $0) })
            for member in node.declarations() {
                let arguments = Dictionary(
                    uniqueKeysWithValues: member.parameters.filter(\.required).map { ($0.name, "fixture") })
                let call = try registry.resolveAction(member.path.description, parameters: arguments)
                #expect(call.actionPath.description == member.path.description)
            }
        }
    }

}

@Test(.actionCatalog) func uiSelectionsPresentWindowAndComponentInterfacesIndependently() throws {
    let statePaths = [
        "UI.windows", "UI.components", "UI.screenshots", "UI.Toast.visible", "UI.Island.current",
        "UI.Navigation.current",
    ]
    let states = statePaths.map { fixtureState($0, schema: .string) { "fixture" } }
    let directory = try ActionCapabilityDirectory(
        root: CapabilityModules.tree(for: fixtureActionAssembly(states: states)))
    let windows = try ActionTreePrompt(view: directory.project(.init(["UI"])))
    let windowActions = Set(windows.manifest.actions.map(\.path))
    #expect(
        Set(windowActions.filter { $0.domain == "UI" }.map(\.function)) == [
            "window", "move", "resize", "inspect", "snapshot", "operate",
            "tap", "swipe",
        ])
    #expect(
        Set(windows.states.map(\.declaration.path).filter { $0.domain == "UI" }.map(\.description)) == [
            "UI.windows", "UI.screenshots", "UI.components",
        ])
    for (child, state, actions) in [
        ("UI.Toast", "UI.Toast.visible", ["UI.Toast.show", "UI.Toast.dismiss", "UI.Toast.inspect"]),
        ("UI.Island", "UI.Island.current", ["UI.Island.present", "UI.Island.end", "UI.Island.setPresentation"]),
        ("UI.Navigation", "UI.Navigation.current", []),
    ] {
        #expect(windows.markdown.contains(child))
        let loaded = try ActionTreePrompt(view: directory.project(.init(["UI", child])))
        #expect(
            Set(loaded.manifest.actions.map(\.path)).subtracting(windowActions).map(\.description).sorted()
                == actions.sorted())
        #expect(
            Set(loaded.states.map(\.declaration.path)).subtracting(windows.states.map(\.declaration.path)).map(
                \.description) == [state])
    }
}

/// Native facts only; the fixture starts no monitor, permissions, audio or device work.
@MainActor private final class DeviceFactsFixture: NativeDeviceCapabilities {
    enum Failure: Error { case unavailable }
    var calls: [String] = []
    var failNetwork = false
    var invalidClock = false
    func readClock() throws -> NativeClockReading {
        calls.append("clock")
        return .init(
            date: Date(timeIntervalSince1970: invalidClock ? .infinity : 1_796_356_800),
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)
    }
    func readBattery() throws -> NativeBatteryReading {
        calls.append("battery")
        return .init(level: nil, condition: "unknown", lowPowerMode: false)
    }
    func readThermalPressure() throws -> String {
        calls.append("thermal")
        return "nominal"
    }
    func readLocale() throws -> NativeLocaleReading {
        calls.append("locale")
        return .init(identifier: "en_US", preferredLanguages: ["en-US"], region: "US")
    }
    func readNetworkPath() throws -> NativeNetworkPath {
        calls.append("network")
        if failNetwork { throw Failure.unavailable }
        return .init(status: "unknown", interfaces: [], expensive: nil, constrained: nil, observedAt: nil)
    }
    func readPermissions() throws -> NativePermissionReading { throw Failure.unavailable }
    func readAudioRoute() throws -> NativeAudioRoute { throw Failure.unavailable }
    func readAccessibility() throws -> NativeAccessibilityReading { throw Failure.unavailable }
}

@Test func modelFacingStateOmitsInternalIdentities() {
    func names(_ schema: ActionStateSchema) -> Set<String> {
        guard case .object(let fields) = schema else { return [] }
        return Set(fields.map(\.name))
    }
    let activity = names(IslandActivityFacts.stateSchema)
    #expect(activity.contains("id") && !activity.contains("owner"))
    let navigation = names(NavigationFacts.stateSchema)
    #expect(navigation.contains("currentPage") && !navigation.contains("itemID"))
    let arm = names(ArmConnectionFacts.stateSchema)
    #expect(arm.contains("connected") && !arm.contains("connectionID"))
}

@Test(.actionCatalog) @MainActor func deviceStatesLoadIndependentlyWithoutStartupPolicyOrActionGrants() async throws {
    let native = DeviceFactsFixture()
    let catalog = try CapabilityCatalog(modules: [
        DeviceActionApp(clock: DeviceClock(native: native)),
        DeviceActionApp(locale: DeviceLocale(native: native, applicationLanguage: { "zh-Hans" })),
        DeviceActionApp(power: DevicePower(native: native)), DeviceActionApp(network: DeviceNetwork(native: native)),
    ])
    #expect(catalog.definitions.isEmpty)
    #expect(native.calls.isEmpty)
    let children = try ActionCapabilityNode.modules(for: "Device", actions: [], states: catalog.appStates)
    let device = try ActionCapabilityNode(path: "Device", summary: "Local host", children: children)
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [device])
    let directory = try ActionCapabilityDirectory(root: root)
    #expect(try directory.markdown(.init()).contains("## Device\n\nLocal host\nUnexpanded."))
    #expect(native.calls.isEmpty)
    let clock = try await directory.snapshot(.init(["Device.clock"])).prompt
    #expect(clock.markdown.contains("2026-12-04T12:00:00+08:00"))
    #expect(native.calls == ["clock"])
    let localized = try await directory.snapshot(
        .init(["Device.clock", "Device.locale", "Device.applicationLanguage"])
    ).prompt
    #expect(localized.markdown.contains("en-US"))
    #expect(localized.markdown.contains("zh-Hans"))
    #expect(localized.media.isEmpty)
    let before = native.calls.count
    _ = try await directory.snapshot(.init())
    #expect(native.calls.count == before)
}

@Test(.actionCatalog) @MainActor func deviceUnknownValuesAndReadFailuresRemainExplicit() async throws {
    let native = DeviceFactsFixture()
    let power = DeviceActionApp(power: DevicePower(native: native))
    let battery = try #require(power.appStates.first { $0.declaration.path.function == "battery" })
    let facts = try JSONSerialization.jsonObject(with: await battery.read().facts) as? [String: Any]
    #expect(facts?["batteryLevel"] == nil)
    #expect(facts?["batteryState"] as? String == "unknown")
    let network = try #require(DeviceActionApp(network: DeviceNetwork(native: native)).appStates.first)
    let value = try JSONSerialization.jsonObject(with: await network.read().facts) as? [String: Any]
    #expect(value?["observedAt"] == nil)
    native.failNetwork = true
    await #expect(throws: DeviceFactsFixture.Failure.unavailable) { _ = try await network.read() }
    native.invalidClock = true
    let clock = try #require(DeviceActionApp(clock: DeviceClock(native: native)).appStates.first)
    await #expect(throws: NativeClockError.invalidTimestamp) { _ = try await clock.read() }
}

@Test(.actionCatalog) @MainActor func diagnosticsAreStateOnlyLazyAndPropagateOwnerFailure() async throws {
    let reads = Mutex(0)
    let agents = DiagnosticsAgents {
        reads.withLock { $0 += 1 }
        return .init(
            available: true, stopped: false, foregroundRequested: true, failureCode: nil,
            roles: [
                .init(
                    id: "writer", phase: "running", queuedInputs: 2, processedInputs: 3, installed: true, closed: false)
            ])
    }
    let node = DiagnosticsActionApp(agents: agents)
    #expect(node.definitions.isEmpty && DiagnosticsActionApp.actions.isEmpty)
    #expect(DiagnosticsActionApp.requiredModules.isEmpty)
    let catalog = try CapabilityCatalog(modules: [node])
    let app = try ActionCapabilityNode(
        path: "Diagnostics", summary: "Operational observations.",
        children: ActionCapabilityNode.modules(for: "Diagnostics", actions: [], states: catalog.appStates))
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [app])
    let directory = try ActionCapabilityDirectory(root: root)
    _ = try await directory.snapshot(.init())
    #expect(reads.withLock { $0 } == 0)
    let context = try await directory.snapshot(.init(["Diagnostics.agents"])).prompt
    #expect(context.markdown.contains("writer"))
    #expect(context.markdown.contains("queuedInputs"))
    #expect(!context.markdown.contains("privateContext"))
    #expect(context.media.isEmpty && reads.withLock { $0 } == 1)
    _ = try await directory.snapshot(.init())
    #expect(reads.withLock { $0 } == 1)
    let failed = DiagnosticsModel { throw DiagnosticsReadError.unavailable }
    await #expect(throws: DiagnosticsReadError.unavailable) {
        _ = try await DiagnosticsActionApp(model: failed).model()
    }
}

@Test func deviceClockFormattingPreservesOffsetWeekdayAndDSTRepetition() throws {
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    let date = try #require(ISO8601DateFormatter().date(from: "2024-11-03T05:30:00Z"))
    let first = try DeviceNativeProjection.clock(.init(date: date, timeZone: zone))
    let second = try DeviceNativeProjection.clock(.init(date: date.addingTimeInterval(3600), timeZone: zone))
    #expect(first.localDateTime == "2024-11-03T01:30:00-04:00")
    #expect(second.localDateTime == "2024-11-03T01:30:00-05:00")
    #expect(first.weekday == "Sunday" && second.weekday == "Sunday")
}

/// Static prompt budgets (UTF-8 bytes added by loading one App) for the production declarations.
/// State samples are excluded because the fixture binds no production State readers.
private let loadedAppBudgets: [String: Int] = [
    "Album": 1_650, "Avatar": 2_300, "Camera": 4_200, "Device": 300, "Editor": 5_200, "Expression": 2_600,
    "History": 1_750, "NexArm": 6_400, "Settings": 500, "Speech": 1_250, "Task": 950, "UI": 2_550,
    "Vim": 6_900, "Web": 3_250,
]

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func loadingEachAppStaysWithinItsStaticPromptBudget(language: String) throws {
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
    let baseline = try directory.markdown(.init(), language: language).utf8.count
    var report: [String] = []
    for app in CapabilityModules.apps.map(\.id).sorted() {
        // Apps that contribute only States are absent from the fixture tree.
        guard (try? directory.footprint(of: app)) != nil else { continue }
        let text = try directory.markdown(.init([app]), language: language)
        let added = text.utf8.count - baseline
        let guide = CapabilityModules.instructions(for: app, language: language)?.utf8.count ?? 0
        report.append("\(app): +\(added) bytes, root guide \(guide)")
        if let budget = loadedAppBudgets[app] {
            #expect(added <= budget, "\(app) (\(language)) added \(added) bytes, budget \(budget)")
        } else {
            Issue.record("No prompt budget for App \(app)")
        }
    }
    print("Prompt size [\(language)] baseline \(baseline)\n" + report.joined(separator: "\n"))
}

@Test @MainActor func indexedLocalAppBindsOneDocumentAndRejectsInvalidConnections() async throws {
    let disabled = TaskActionApp.bind(foregroundTasks: nil)
    let modules = try CapabilityModules.install([disabled], apps: [NotesActionApp.self, TaskActionApp.self])
    let owner = try #require(modules.first as? NotesActionApp)
    #expect(modules.count == 1)
    #expect(owner.definitions.map(\.path.description) == ["Notes.Document.append"])
    #expect(NotesActionApp.childDefinitions.map(\.path) == ["Notes.Document"])
    let function = try #require(owner.definitions.first)
    let binding = ActionBinding(
        function: function, protocols: [.action, .tool], executionPolicy: .direct, directResultPolicy: .returning)
    let tools = try ToolExecutor(registry: ToolRegistry(modules: [UnifiedAuthoringToolModule(definitions: [binding])]))
    let result = try #require(
        try await tools.execute(
            .init(id: "append", toolPath: function.path.description, arguments: [:]),
            context: authoringInvocation([:]).context))
    #expect(!result.isError && result.value == "1")
    #expect(owner.document.append() == 2)
    let state = try #require(owner.appStates.first)
    #expect(state.declaration.path.description == "Notes.Document.length")
    let snapshot = try await state.read()
    #expect(try JSONDecoder().decode(Int.self, from: snapshot.facts) == 2)
    for (bindings, apps): ([ActionAppBinding], [any CompiledActionApp.Type]) in [
        ([], [TaskActionApp.self]), ([disabled, disabled], [TaskActionApp.self]), ([disabled], []),
    ] {
        #expect(throws: ActionCapabilityError.self) { try CapabilityModules.install(bindings, apps: apps) }
    }
}

#if os(iOS)
    import SwiftUI
    import UI

    @Test @MainActor func notesSurfacesRetireTogetherAndRollbackOnWindowConflict() throws {
        let navigation = NavigationState()
        let windows = WindowState()
        let execution = WindowExecutionService(state: windows, lifecycles: [:])
        let scope = AppSurfaceInstallation(navigation: navigation, windows: windows, execution: execution)
        let app = NotesActionApp()
        let route = try #require(AppDestination(rawValue: "appPage:Notes.Editor"))
        let kind = WindowContent(rawValue: "notes")
        try windows.register(kind) { _ in AnyView(EmptyView()) }
        #expect(throws: WindowError.self) { try scope.install(app.installSurfaces) }
        #expect(navigation.settingsPages.isEmpty)
        try windows.unregister(kind)
        try scope.install(app.installSurfaces)
        #expect(navigation.settingsPages.map(\.id) == [route])
        navigation.show(route)
        #expect(navigation.path == [.settings, route])
        #expect(throws: WindowError.busy) { try scope.retire() }
        #expect(navigation.settingsPages.map(\.id) == [route])
        navigation.show(nil)
        try scope.retire()
        #expect(navigation.settingsPages.isEmpty)
        try scope.install(app.installSurfaces)
        try scope.retire()
    }
#endif

@Node(path: "Fixture", doc: "Fixture")
private final class EventFixture: CapabilityModule {
    @Event("change", delivery: .ordered(capacity: 2))
    private var changed: Event<Int>
    @Event("preview", delivery: .latest)
    private var preview: Event<Int>
    @Event("closed")
    private var closed: Event<Void>

    var definitions: [ActionFunction] { nodeFunctions }

    @Action(name: "set")
    func set(value: Int, provisional: Bool) {
        let output = provisional ? preview : changed
        output.emit(value)
    }

    func end() { closed.emit() }
}

@Test func nodeEventsBindTypedAndDynamicListenersToOneInstance() async throws {
    let fixture = EventFixture()
    let assembly = try BehaviorAssembly(capabilityModules: [fixture])
    let node = try ActionCapabilityNode(path: "Fixture", summary: "", events: assembly.nodeEvents)
    #expect(node.events.map(\.path.function) == ["change", "preview", "closed"])
    let key = EventFixture.Events.changed
    let typed = try node.listen(key)
    let dynamic = try node.listen("Fixture.change")
    let end = try node.listen(EventFixture.Events.closed)
    EventFixture().set(value: 99, provisional: false)
    fixture.set(value: 42, provisional: false)
    fixture.end()
    typed.cancel()
    dynamic.cancel()
    end.cancel()
    var first = typed.makeAsyncIterator()
    var second = dynamic.makeAsyncIterator()
    var last = end.makeAsyncIterator()
    #expect(try await first.next() == 42)
    #expect(try await first.next() == nil)
    #expect(try await second.next() as? Int == 42)
    #expect(try await last.next() != nil)
    #expect(throws: NodeEventError.typeMismatch("Fixture.change")) { try node.listen(EventKey<String>(key.path)) }
    #expect(throws: NodeEventError.unknown("Fixture.invalid")) { try node.listen("Fixture.invalid") }
    #expect(throws: ActionExecutionError.duplicateDefinition(key.path)) {
        try CapabilityCatalog(modules: [fixture, fixture])
    }
}

@Test func nodeEventsIsolateSlowListenersAndClose() async throws {
    let fixture = EventFixture()
    let node = try ActionCapabilityNode(path: "Fixture", summary: "", events: fixture.nodeEvents)
    let slow = try node.listen(EventFixture.Events.changed)
    let fast = try node.listen(EventFixture.Events.changed)
    let preview = try node.listen(EventFixture.Events.preview)
    var reader = fast.makeAsyncIterator()
    for value in 1...3 {
        fixture.set(value: value, provisional: true)
        fixture.set(value: value, provisional: false)
        #expect(try await reader.next() == value)
    }
    for event in node.events { event.close() }
    var pending = slow.makeAsyncIterator()
    #expect(try await pending.next() == 1)
    #expect(try await pending.next() == 2)
    await #expect(throws: NodeEventError.overflow("Fixture.change")) { try await pending.next() }
    var latest = preview.makeAsyncIterator()
    #expect(try await latest.next() == 3)
    #expect(try await latest.next() == nil)
    #expect(try await reader.next() == nil)
    #expect(throws: NodeEventError.closed) { try node.listen(EventFixture.Events.changed) }
}

@Test @MainActor func nodeEventsRespectCapacityAndContainerLifetime() async throws {
    let nodes = SpeechEventNodes()
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [SpeechActionApp(events: nodes)]))
    let root = try host.capabilityDirectory().root
    let key = SpeechActionApp.Events.listeningChanged
    let listeners = try (0..<64).map { _ in try root.listen(key) }
    #expect(throws: NodeEventError.subscriberLimit) { try root.listen(key) }
    listeners[0].cancel()
    let replacement = try root.listen(key)
    nodes.runtime.bindings.withLock { $0.root }?.applied(.init(enabled: true, paused: false, revision: 3))
    try await host.stop()
    var closed = listeners[0].makeAsyncIterator()
    var updates = replacement.makeAsyncIterator()
    #expect(try await closed.next() == nil)
    #expect(try await updates.next()?.revision == 3)
    #expect(try await updates.next() == nil)
    #expect(throws: NodeEventError.closed) { try root.listen(key) }
}

@Test func nodeEventsPreserveMixedOrderAndReportGroupOverflow() async throws {
    let fixture = EventFixture()
    let node = try ActionCapabilityNode(path: "Fixture", summary: "", events: fixture.nodeEvents)
    let selection: [EventSelection<String>] = [
        .init(EventFixture.Events.changed) { "value-\($0)" },
        .init(EventFixture.Events.closed) { "done" },
    ]
    let stream = try node.listen(selection, capacity: 2)
    var values = stream.makeAsyncIterator()
    fixture.set(value: 7, provisional: false)
    fixture.end()
    fixture.set(value: 8, provisional: false)
    #expect(try await values.next() == "value-7")
    #expect(try await values.next() == "done")
    do {
        _ = try await values.next()
        Issue.record("Missing overflow")
    } catch NodeEventError.overflow {}
    stream.cancel()
    let replacement = try node.listen(selection)
    replacement.cancel()
    var ended = replacement.makeAsyncIterator()
    #expect(try await ended.next() == nil)
}
