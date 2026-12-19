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
private func authoringInvocation(_ parameters: [String: String]) -> FunctionInvocation {
    FunctionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("test")),
        call: ActionCall(
            actionPath: ActionIdentifier(domain: "Speech", module: "Playback", function: "speak"),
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

private struct UnifiedAuthoringToolModule: FixtureRoutes {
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
    let actionRegistry = try ScheduledFixture(definitions: [definition])
    let nativeRegistry = try DirectFixture(modules: [UnifiedAuthoringToolModule(definitions: [definition])])
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("authoring"))
    let invocation = FunctionInvocation(
        source: .assistant, input: input,
        call: ActionCall(
            actionPath: .init(domain: "Fixture", module: "Control", function: "shared"),
            parameters: ["value": "same outcome"]))
    let scheduled = try await FunctionExecutor(registry: actionRegistry).execute(invocation)
    let native = try #require(
        try await nativeRegistry.execute(
            NodeInvocation(
                id: UUID().uuidString, fixturePath: "Fixture.Control.shared",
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
    let scheduler = ChannelScheduler(registry: try ScheduledFixture(definitions: [binding]))
    let tools = try DirectFixture(modules: [UnifiedAuthoringToolModule(definitions: [binding])])
    let input = AgentInput(id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("typed"))
    for (arguments, message): ([String: String], String) in [
        ([:], "Missing required Action argument 'count'."),
        (["count": ""], "Invalid value for Action argument 'count'."),
        (["count": "2", "enabled": "yes"], "Invalid value for Action argument 'enabled'."),
        (["count": "2", "unknown": "secret"], "Invalid Action argument keys."),
    ] {
        let call = FunctionInvocation(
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
                NodeInvocation(id: UUID().uuidString, fixturePath: function.path.description, arguments: arguments),
                context: call.context))
        #expect(result.isError && result.value == message)
    }
    #expect(owner.hits.withLock { $0 } == 0)
    for (arguments, expected) in [(["count": "3"], "false"), (["count": "3", "enabled": "true"], "true")] {
        let call = FunctionInvocation(
            source: .assistant, input: input,
            call: ActionCall(
                actionPath: .init(domain: "Fixture", module: "Typed", function: "read"), parameters: arguments))
        #expect(
            try await FunctionExecutor.perform(call, definition: function) == .value("Fixture.Typed.read:3:" + expected)
        )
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
    let response = try await tools.execute(native, context: authoringInvocation([:]).context)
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

@Node(path: "Archive", doc: .init(name: "Archive", strings: [:]))
private final class HiddenMemberFixture: Sendable {
    let reads = Mutex(0)

    @Action(name: "maintain", hidden: true)
    func maintain() throws {}

    @Action(name: "search")
    func search() throws {}

    @State(name: "secret", hidden: true, type: .string)
    var secret: String {
        reads.withLock { $0 += 1 }
        return "native-value"
    }

    @State(name: "privateCount", hidden: true, type: .integer)
    func privateCount() async throws -> Int {
        reads.withLock { $0 += 1 }
        return 42
    }
}

@Test @MainActor func hiddenMembersStayNativeAndNeverEnterModelResolutionOrSampling() async throws {
    let fixture = HiddenMemberFixture()
    let secret = HiddenMemberFixture.maintainDeclaration
    #expect(secret.hidden && secret.routed(.scheduled).supportingControls([]).hidden)
    #expect(secret.localized(.init(description: "Maintenance")).hidden)
    #expect(fixture.nodeFunctions.contains { $0.path == secret.path })
    let hiddenOnly = try ActionCapabilityNode(
        path: "Private", summary: "Private",
        children: [
            .init(action: .init(path: #require(ActionIdentifier(path: "Private.erase")), doc: "Erase", hidden: true))
        ])
    let module = try ActionCapabilityNode(
        path: "Archive", summary: "Archive",
        instructions: ["en": "# Search\n[[Archive.search]]\n# Internal\n[[Archive.maintain]]"],
        children: ActionCapabilityNode.modules(
            for: "Archive", actions: HiddenMemberFixture.nodeDefinition.declarations(), states: fixture.nodeStates))
    let directory = try ActionCapabilityDirectory(
        root: .init(
            path: "", summary: "Root", children: [module, hiddenOnly], requiredChildren: ["Private"]))
    let request = HiddenMemberFixture.Requests.maintain().call
    for language in ["en", "zh-Hans"] {
        let snapshot = try await directory.snapshot(.init(["Archive"]), language: language)
        #expect(snapshot.view.actionCount == 1 && snapshot.view.stateCount == 0)
        #expect(snapshot.view.children.map(\.path) == ["Archive"])
        #expect(Set(snapshot.view.toolContexts().keys) == ["Archive.search"])
        #expect(snapshot.view.instructions(scope: .subtree) == ["# Search\n[[Archive.search]]"])
        #expect(try !snapshot.view.docs(scope: .subtree).contains("Archive.maintain"))
        #expect(snapshot.manifest.states.isEmpty && snapshot.prompt.samples.isEmpty)
        #expect(!snapshot.markdown.contains("maintain") && !snapshot.markdown.contains("native-value"))
        #expect(throws: ActionCallManifest.VerificationError.unknownAction("Archive.maintain")) {
            try snapshot.manifest.resolve(request)
        }
        let registry = try CapabilityRegistry(view: snapshot.view, grants: CapabilityRegistry())
        #expect(registry.action(named: "Archive.maintain") == nil)
        #expect(registry.action(named: "Archive.search") != nil)
        for path in ["Archive.maintain", "Archive.secret", "Archive.privateCount", "Private", "Private.erase"] {
            #expect(throws: ActionCapabilityError.unknownNode(path)) {
                try snapshot.markdown(.selection(.init([path])))
            }
        }
    }
    #expect(fixture.reads.withLock { $0 } == 0)
    #expect(try directory.action(at: secret.path).hidden)
    _ = try await directory.readState(path: "Archive.secret")
    #expect(fixture.reads.withLock { $0 } == 1)
}

@Test @MainActor func systemUsesGeneratedInstanceFunctionsAndPropertyState() async throws {
    let node = SystemActions()
    #expect(Set(node.nodeFunctions.map { $0.path.description }) == ["wait", "send", "set", "unset", "load", "unload"])
    #expect(SystemActions.nodeDefinition.declarations().count == 6)
    let state = try #require(node.nodeStates.first)
    #expect(node.nodeStates.count == 2)
    #expect(SystemActions.promptState.declaration.hidden)
    #expect(state.declaration.path.description == "GlobalState")
    let value = try await state.read()
    #expect(try JSONDecoder().decode([String: String].self, from: value.facts).isEmpty)
    #expect(SystemActions.loadDeclaration.route == .context)
    #expect(SystemActions.loadDeclaration.parameters.map(\.name) == ["path"])
    #expect(SystemActions.setDeclaration.parameters.map(\.name) == ["key", "value"])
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

@Test(.actionCatalog, arguments: ["en", "zh-Hans"])
func expressionPromptSharesChoicesOnlyWhenBothActionsAreVisible(language: String) throws {
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
    let selection = ActionCapabilitySelection(["Expression"])
    let text = try directory.markdown(selection, language: language)
    let actions = try directory.project(selection, language: language).declarations
    let transient = try #require(actions.first { $0.path.description == "Expression.express" }?.parameters.first)
    let persistent = try #require(actions.first { $0.path.description == "Expression.setExpression" }?.parameters.first)
    #expect(transient.values == UIActions.Emotion.allCases.filter { $0 != .clear }.map(\.rawValue))
    #expect(persistent.values == UIActions.Emotion.allCases.map(\.rawValue))
    #expect(text.components(separatedBy: "playful").count == 2)
    #expect(text.contains(transient.values.joined(separator: " | ")))
    #expect(text.contains("`Expression.express`"))
    #expect(text.contains("`clear`"))
    let isolated = try directory.markdown(.init(["Expression.setExpression"]), language: language)
    #expect(isolated.contains(persistent.values.joined(separator: " | ")))
}

/// Static prompt budgets (UTF-8 bytes added by loading one App) for the production declarations.
/// State samples are excluded because the fixture binds no production State readers.
private let loadedAppBudgets: [String: Int] = [
    "Album": 1_650, "Avatar": 2_300, "Camera": 4_200, "Device": 300, "Editor": 5_200,
    "Expression": 950,
    "History": 1_750, "NexArm": 6_400, "Settings": 500, "Speech": 1_250, "AgentTask": 950, "UI": 2_550,
    "Vim": 6_900, "Web": 3_250, "Workspace": 1_150,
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

@Test(.actionCatalog) func shellGuideFallsBackToEnglishAndResolvesLimits() throws {
    let guide = try ActionShellPrompt(language: "unsupported").markdown
    #expect(guide == (try ActionShellPrompt(language: "en").markdown))
    #expect(!guide.isEmpty)
    #expect(!guide.contains("{{"))
    #expect(guide.contains(String(ExecutionLimits.businessChannelCapacity)))
    #expect(guide.contains(String(ExecutionLimits.rootChannelCapacity)))
}

@Test @MainActor func indexedLocalAppBindsOneDocumentAndRejectsInvalidConnections() async throws {
    let disabled = ActionAppBinding(AgentTaskActionApp.self, [])
    let modules = try CapabilityModules.install([disabled], apps: [NotesActionApp.self, AgentTaskActionApp.self])
    let owner = try #require(modules.first as? NotesActionApp)
    #expect(modules.count == 1)
    #expect(owner.definitions.map(\.path.description) == ["Notes.Document.append"])
    #expect(NotesActionApp.childDefinitions.map(\.path) == ["Notes.Document"])
    let function = try #require(owner.definitions.first)
    let binding = ActionBinding(
        function: function, protocols: [.action, .tool], executionPolicy: .direct, directResultPolicy: .returning)
    let tools = try DirectFixture(modules: [UnifiedAuthoringToolModule(definitions: [binding])])
    let result = try #require(
        try await tools.execute(
            .init(id: "append", fixturePath: function.path.description, arguments: [:]),
            context: authoringInvocation([:]).context))
    #expect(!result.isError && result.value == "1")
    #expect(owner.document.append() == 2)
    let state = try #require(owner.appStates.first)
    #expect(state.declaration.path.description == "Notes.Document.length")
    let snapshot = try await state.read()
    #expect(try JSONDecoder().decode(Int.self, from: snapshot.facts) == 2)
    for (bindings, apps): ([ActionAppBinding], [any CompiledActionApp.Type]) in [
        ([], [AgentTaskActionApp.self]), ([disabled, disabled], [AgentTaskActionApp.self]), ([disabled], []),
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
    let key = EventFixture.Requests.Events.changed
    let typed = try node.listen(key)
    let dynamic = try node.listen("Fixture.change")
    let end = try node.listen(EventFixture.Requests.Events.closed)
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
    #expect(throws: NodeEventError.typeMismatch("Fixture.change")) {
        try node.listen(NodeEventKey<EventFixture.Requests, String>(key.path))
    }
    #expect(throws: NodeEventError.unknown("Fixture.invalid")) { try node.listen("Fixture.invalid") }
    #expect(throws: ActionExecutionError.duplicateDefinition(key.path)) {
        try CapabilityCatalog(modules: [fixture, fixture])
    }
}

@Test func nodeEventsIsolateSlowListenersAndClose() async throws {
    let fixture = EventFixture()
    let node = try ActionCapabilityNode(path: "Fixture", summary: "", events: fixture.nodeEvents)
    let slow = try node.listen(EventFixture.Requests.Events.changed)
    let fast = try node.listen(EventFixture.Requests.Events.changed)
    let preview = try node.listen(EventFixture.Requests.Events.preview)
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
    #expect(throws: NodeEventError.closed) { try node.listen(EventFixture.Requests.Events.changed) }
}

@Test @MainActor func nodeEventsRespectCapacityAndContainerLifetime() async throws {
    let nodes = SpeechEventNodes()
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [SpeechActionApp(events: nodes)]))
    let root = try host.installedTree().directory.root
    let key = Speech.Events.listeningChanged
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
        .init(EventFixture.Requests.Events.changed) { "value-\($0)" },
        .init(EventFixture.Requests.Events.closed) { "done" },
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

@Node(path: "Counter", doc: "Counter")
private final class CounterNode: CapabilityModule {
    private let count = Mutex(0)
    @Event("changed") private var change: Event<Int>
    @State(name: "value") var value: Int? { count.withLock { $0 == 0 ? nil : $0 } }

    @Action(name: "add")
    func add(delta: Int, input: ActionExecutionContext, twice: Bool?) throws -> Int {
        guard !input.inputID.isEmpty else { throw ActionExecutionError.invalidInvocation }
        guard delta >= 0 else { throw NodeError.unavailable }
        let next = count.withLock {
            $0 += delta * (twice == true ? 2 : 1)
            return $0
        }
        change.emit(next)
        return next
    }
    var definitions: [ActionFunction] { nodeFunctions }
    var appStates: [BoundAppState] { nodeStates }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func shellRoundRetainsFailureAndRejectsDuplicateCorrelation() async throws {
    let host = ActionsContainer()
    let node = CounterNode()
    try host.configure(BehaviorAssembly(capabilityModules: [], rootFunctions: node.nodeFunctions))
    try host.configureExecution(resources: [])
    try host.start()
    let owner = ExecutionOwner(endpoint: "consumer", incarnation: "one", sessionID: "session")
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "input")
    let channel = try await host.shell.register(owner: owner)
    let round = try await channel.start(roundID: "mixed", context: context, batchID: UUID().uuidString)
    let subscribers = (0..<8).map { _ in round.events }
    var overflow = round.events.makeAsyncIterator()
    do {
        _ = try await overflow.next()
        Issue.record("Expected bounded observer admission")
    } catch NodeError.capacity {}
    let envelope = ExecutionEnvelope(schedulingScope: .batch(round.batchID), callID: "one", context: context)
    #expect(CounterNode.addDeclaration.parameters.map(\.name) == ["delta", "twice"])
    let call = CounterNode.Requests.add(delta: 1).call
    let scheduled = try ScheduledAction(envelope: envelope, call: call, owner: owner)
    try await round.push(scheduled)
    await #expect(throws: NodeError.self) {
        try await round.push(ScheduledAction(envelope: envelope, call: call, owner: owner))
    }
    let failed = try await round.push(CounterNode.Requests.add(delta: -1))
    let report = try await round.end().results()
    #expect(report.status == .partialFailure)
    #expect(report.executions.map(\.executionID) == [scheduled.executionID, failed.id])
    #expect(report.executions.map(\.status) == [.succeeded, .failed])
    #expect(node.value == 1)
    for stream in subscribers {
        var count = 0
        for try await event in stream {
            if case .settled = event { count += 1 }
        }
        #expect(count == 1)
    }
    try await host.stop()
}

@Test @MainActor func typedNodePreservesNativeValuesAndRejectsForeignXML() async throws {
    let node = CounterNode()
    let changes = ActionStateChanges()
    let branch = try ActionCapabilityNode(
        path: "Counter", summary: "Counter",
        actions: [CounterNode.addDeclaration], states: node.nodeStates.map { $0.observing(changes) },
        events: node.nodeEvents)
    let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "System", children: [branch]))
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [], rootFunctions: node.nodeFunctions))
    let engine = try host.configureExecution(resources: [])
    try host.start()
    let owner = ExecutionOwner(endpoint: "consumer", incarnation: "one", sessionID: "session")
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "input")
    let registry = ActionStateObservationRegistry()
    let client = try NodeClient<CounterNode.Requests>(
        directory: directory, validate: {},
        attach: { try registry.observe([$0], in: directory) },
        invoke: { request, results in
            try await engine.invokeNode(
                request, output: results, owner: owner, context: context,
                executionID: UUID().uuidString, attachment: nil)
        })
    let channel = try await host.shell.register(owner: owner)
    let request: NodeRequest<CounterNode.Requests, Int> = CounterNode.Requests.add(delta: 2)
    let stream = try await client.observe(CounterNode.Requests.States.value)
    let events = try client.listen(CounterNode.Requests.Events.change)
    var values = stream.makeAsyncIterator()
    var emitted = events.makeAsyncIterator()
    let first = try await values.next()
    guard case .some(.none) = first else {
        Issue.record("Expected optional nil State")
        return
    }
    #expect(node.value == nil)
    async let firstRound = channel.start(roundID: "roundA")
    async let secondRound = channel.start(roundID: "roundB")
    let (a, b) = try await (firstRound, secondRound)
    #expect(a.rootChannelID == b.rootChannelID && a.batchID != b.batchID)
    var live = a.events.makeAsyncIterator()
    let execution = try await a.push(request)
    guard case .started(let start) = try await live.next(),
        case .finished(let terminal) = try await live.next()
    else {
        Issue.record("Missing live execution events")
        return
    }
    #expect(start.executionID == execution.id && terminal.executionID == execution.id)
    #expect(terminal.status == .succeeded)
    #expect(try await execution.wait() == 2)
    #expect(try await execution.wait() == 2)
    #expect(try await emitted.next() == 2)
    let settlement = try await a.end()
    await #expect(throws: NodeError.self) { try await a.push(request) }
    try await settlement.wait()
    let summary = try await settlement.results()
    #expect(summary.status == .succeeded && summary.cleanupConfirmed)
    #expect(summary.executions.map(\.executionID) == [execution.id])
    #expect(try await a.end().results().executions.map(\.executionID) == [execution.id])
    guard case .settled(let settled) = try await live.next() else {
        Issue.record("Missing settled event")
        return
    }
    #expect(settled.round.id == a.id)
    #expect(try await live.next() == nil)
    let empty = try await channel.start(roundID: "empty")
    let emptyEnd = try await empty.end()
    var replay = empty.events.makeAsyncIterator()
    guard case .settled(let none) = try await replay.next() else {
        Issue.record("An empty round must settle without an explicit waiter")
        return
    }
    #expect(none.executions.isEmpty)
    try await emptyEnd.wait()
    let cancelled = try await channel.start(roundID: "cancelled")
    try await cancelled.cancel()
    var cancelledEvents = cancelled.events.makeAsyncIterator()
    guard case .settled(let stopped) = try await cancelledEvents.next() else {
        Issue.record("Missing cancellation event")
        return
    }
    #expect(stopped.status == .cancelled)
    let manifest = try ActionTreePrompt(view: directory.project(.init(["Counter"]))).manifest
    let catalog = try CapabilityRegistry(actions: [.init(alias: "inc", declaration: CounterNode.addDeclaration)])
    var parser = AgentGenerator(capabilities: catalog, manifest: manifest)
    #expect(try parser.append("<inc del").isEmpty)
    let parsed = try parser.append("ta=\"3\"/>")
    guard case .action(let call) = parsed.first else {
        Issue.record("Missing XML call")
        return
    }
    let resolved = try #require(call.resolved)
    // A synthetic prompt installed separately cannot redirect its reference to the host.
    await #expect(throws: (any Error).self) { try await b.push(resolved) }
    let dynamic = try await b.push(CounterNode.Requests.add(delta: 3))
    #expect(try await dynamic.wait() == 5)
    #expect(try await emitted.next() == 5)
    #expect(try parser.finish().isEmpty)
    #expect(try await b.end().results().executions.map(\.executionID) == [dynamic.id])
    let direct: Int = try await client.call(CounterNode.Requests.add(delta: 1, twice: true))
    #expect(direct == 7)
    changes.publish()
    #expect(try await values.next() == .some(.some(7)))
    #expect(try await client.read(CounterNode.Requests.States.value) == 7)
    let replacement = try ActionCapabilityDirectory(root: directory.root)
    #expect(throws: NodeError.self) { try replacement.action(resolved.member) }
    var invalid = AgentGenerator(capabilities: catalog, manifest: manifest)
    for xml in ["<inc delta=\"bad\"/>", "<inc delta=\"1\" extra=\"x\"/>", "<absent/>"] {
        guard case .rejected = try invalid.append(xml).first else {
            Issue.record("Invalid XML accepted")
            continue
        }
    }
    #expect(node.value == 7)
    stream.cancel()
    events.cancel()
    try await host.stop()
}

@Test func generatedNavigationBuildsInertScalarRequests() {
    let volume: NodeRequest<System.Speech.Playback, Void> = Speech.Playback.setVolume(volume: 0.8)
    #expect(volume.call.actionPath.description == "Speech.Playback.setVolume")
    #expect(System.Speech.States.speaking.path == Speech.States.speaking.path)
    #expect(System.Speech.Events.speakingChanged.path == Speech.Events.speakingChanged.path)
    #expect(System.AgentTask.States.list.path == AgentTask.States.list.path)
    #expect(AgentTask.States.list.path.description == "AgentTask.list")
    #expect(AgentTask.update(text: "Review").call.actionPath.description == "AgentTask.update")
    #expect(System.Editor.Files.path == Editor.Files.path)
    #expect(System.path.isEmpty)
    #expect(volume.call.scalarArguments == ["volume": .number(0.8)])
    #expect(Speech.Playback.speak(audioID: "a").call.parameters == ["audioID": "a"])
    #expect(Speech.Synthesis.synthesize(text: "hello").call.parameters == ["text": "hello"])
    #expect(System.Expression.express(emotion: "smile").call.actionPath.description == "Expression.express")
    #expect(System.wait(time: 0.5).call.actionPath.description == "wait")
}

private actor VolumeProbe: SpeechPlaybackCapability {
    private(set) var effects: [Double] = []
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws { throw NodeError.unsupported }
    func setVolume(_ volume: Double) { effects.append(volume) }
}

@Test(arguments: [
    (ResourceError.busy, ActionExecutionFailureCode.resourceBusy),
    (.unauthorized, .permissionDenied), (.staleLease, .resourceUnavailable),
    (.capacityExceeded, .resourceUnavailable),
])
func toolFailureReportsRetainResourceErrors(error: ResourceError, expected: ActionExecutionFailureCode) {
    let report = ActionReport.failureReport(for: error)
    #expect(ToolResponse.failureCode(.report(report), isError: true) == expected)
    #expect(report.failureDescription == String(describing: error))
}

private actor OccupiedPlayback: SpeechPlaybackCapability {
    nonisolated let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    nonisolated let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private(set) var count = 0

    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws {
        count += 1
        if count == 1 {
            started.continuation.yield(())
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
    }
    func setVolume(_ volume: Double) {}
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func sharedSpeechGateStopsActiveAndRejectsMutedPlaybackUntilReopened() async throws {
    let probe = OccupiedPlayback()
    let host = ActionsContainer()
    let app = SpeechActionApp(player: SpeechPlayer(playback: probe), events: SpeechEventNodes())
    try host.configure(BehaviorAssembly(capabilityModules: [app]))
    try host.configureExecution(resources: [SpeechPlayer.resourceDefinition])
    try host.start()
    let speech = try host.root.node(Speech.self)
    let player = try host.root.node(Speech.Playback.self)
    let shell = try host.shell
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "active", sessionID: "s")
    let channel = try await shell.register(owner: owner)
    let round = try await channel.start(roundID: "play")
    let cached = Speech.Playback.speak(audioID: UUID().uuidString)
    let file = Speech.Playback.speak(fileID: UUID().uuidString)
    let playing = try await round.push(cached)
    var started = probe.started.stream.makeAsyncIterator()
    _ = await started.next()
    let queued = try await round.push(file)
    try await speech.call(Speech.setSpeaking(enabled: false))
    await #expect(throws: (any Error).self) { try await playing.wait() }
    await #expect(throws: (any Error).self) { try await queued.wait() }
    _ = try await round.end().results()
    await #expect(throws: (any Error).self) { try await player.call(cached) }
    await #expect(throws: (any Error).self) { try await player.call(file) }
    #expect(await probe.count == 1)
    try await speech.call(Speech.setSpeaking(enabled: true))
    try await player.call(file)
    #expect(await probe.count == 2)
    try await host.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func directAndScheduledPlaybackShareOneResourcePermit() async throws {
    let probe = OccupiedPlayback()
    let host = ActionsContainer()
    let app = SpeechActionApp(player: SpeechPlayer(playback: probe), events: SpeechEventNodes())
    try host.configure(BehaviorAssembly(capabilityModules: [app], rootFunctions: SystemActionApp.functions))
    let engine = try host.configureExecution(resources: [SpeechPlayer.resourceDefinition])
    try host.start()
    let owner = ExecutionOwner(endpoint: "assistant", incarnation: "one", sessionID: "session")
    let client = try host.root.node(Speech.Playback.self)
    let channel = try await host.shell.register(
        owner: owner)
    let round = try await channel.start(roundID: "scheduled")
    let request = Speech.Playback.speak(audioID: UUID().uuidString)
    let first = try await round.push(request)
    var started = probe.started.stream.makeAsyncIterator()
    _ = await started.next()
    defer { probe.release.continuation.finish() }
    await #expect(throws: ResourceError.busy) { try await client.call(request) }

    let tools = ToolDispatcher(
        catalog: try host.catalog(), executor: engine, feedback: .init(manager: AgentManager()))
    let input = AgentInput(id: "input", sessionID: owner.sessionID, payload: .text("play"))
    let call = request.identified(id: "provider")
    let envelope = OutputEnvelope(
        source: .assistant, context: input.context, output: .nodeRequest(call), roundID: round.id)
    let reply = try await AgentToolFeedbackDelivery.$returnsToCaller.withValue(true) {
        try await tools.dispatch(call, envelope: envelope, owner: owner)
    }
    #expect(reply?.callID == call.id && reply?.isError == true && reply?.failureCode == .resourceBusy)
    #expect(await probe.count == 1)
    probe.release.continuation.finish()
    try await first.wait()
    let report = try await round.end().results()
    #expect(report.status == .succeeded && report.executions.map(\.executionID) == [first.id])
    try await client.call(request)
    #expect(await probe.count == 2)
    try await host.stop()
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func directPlaybackBlocksConflictingScheduledExecutionWithoutJoiningItsRound() async throws {
    let probe = OccupiedPlayback()
    let host = ActionsContainer()
    let app = SpeechActionApp(player: SpeechPlayer(playback: probe), events: SpeechEventNodes())
    try host.configure(BehaviorAssembly(capabilityModules: [app], rootFunctions: SystemActionApp.functions))
    // Exercise the fail-fast policy rather than the normal scheduled playback wait.
    try host.configureExecution(resources: [
        ResourceDefinition(id: SpeechPlayer.resourceDefinition.id, allowedOwners: Set<String>()) {}
    ])
    try host.start()
    let client = try host.root.node(Speech.Playback.self)
    let request = Speech.Playback.speak(audioID: UUID().uuidString)
    async let direct: Void = client.call(request)
    var started = probe.started.stream.makeAsyncIterator()
    _ = await started.next()
    defer { probe.release.continuation.finish() }
    let owner = ExecutionOwner(endpoint: "fixture", incarnation: "one", sessionID: "session")
    let channel = try await host.shell.register(
        owner: owner)
    let round = try await channel.start(roundID: "conflict")
    try await round.push(request)
    let report = try await round.end().results()
    #expect(report.status == .failed && report.executions.count == 1)
    #expect(report.executions.first?.failure == .resourceUnavailable)
    #expect(await probe.count == 1)
    probe.release.continuation.finish()
    try await direct
    let next = try await channel.start(roundID: "released")
    try await next.push(request)
    #expect(try await next.end().results().status == .succeeded)
    #expect(await probe.count == 2)
    try await host.stop()
}

@Test(.actionCatalog) @MainActor func sharedCapabilityTreeSeparatesDirectCallsFromChannelOwnership() async throws {
    let host = ActionsContainer()
    let volume = VolumeProbe()
    let app = SpeechActionApp(player: SpeechPlayer(playback: volume), events: SpeechEventNodes())
    try host.configure(BehaviorAssembly(capabilityModules: [app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [SpeechPlayer.resourceDefinition])
    try host.start()
    let owner = ExecutionOwner(endpoint: "fixture", incarnation: "host", sessionID: "test")
    let other = ExecutionOwner(endpoint: "writer", incarnation: "other", sessionID: "test")
    let root = try host.root
    let shell = try host.shell
    #expect(try host.shell === shell)
    let client = try root.node(Speech.Playback.self)
    #expect(try client === root.node(System.Speech.Playback.self))
    #expect(try client === root.node(Speech.self).node(Speech.Playback.self))
    #expect(try client === root.node(at: "Speech.Playback"))
    #expect(try root.children().items.contains { $0.path == "Speech" })
    #expect(try client.docs().contains("setVolume"))
    #expect(throws: ActionCapabilityError.self) { try client.node(System.Vision.self) }
    let request = Speech.Playback.setVolume(volume: 0.7)
    try await client.call(request)
    #expect(try await client.read(Speech.Playback.States.volume) == 0.7)
    let prompt = try root.makePromptTree()
    let channel = try await shell.register(owner: owner)
    #expect(try await shell.register(owner: owner) === channel)
    let peer = try await shell.register(owner: other)
    let round = try await channel.start(roundID: "shared")
    let foreign = try await peer.start(roundID: "shared")
    #expect(round.rootChannelID != foreign.rootChannelID)
    #expect(round.batchID != foreign.batchID)
    try await round.cancel()
    try await foreign.push(request)
    let report = try await foreign.end().results()
    #expect(report.executions.count == 1)
    #expect(await volume.effects == [0.7, 0.7])
    try await channel.close()
    await #expect(throws: NodeError.self) { try await channel.start(roundID: "closed") }
    let replacement = try await shell.register(
        owner: owner)
    #expect(replacement.id != channel.id)
    try await host.stop()
    #expect { try client.docs() } throws: { error in
        if case NodeError.staleReference = error { return true }
        return false
    }
    #expect { try prompt.docs() } throws: { error in
        if case NodeError.staleReference = error { return true }
        return false
    }
}

@Test(.actionCatalog) @MainActor func typedSpeechAndXMLReachInstalledPlaybackOnceEach() async throws {
    let volume = VolumeProbe()
    let host = ActionsContainer()
    let nodes = SpeechEventNodes()
    let app = SpeechActionApp(player: SpeechPlayer(playback: volume), events: nodes)
    try host.configure(BehaviorAssembly(capabilityModules: [app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [SpeechPlayer.resourceDefinition])
    try host.start()
    let owner = ExecutionOwner(endpoint: "fixture", incarnation: "host", sessionID: "test")
    let context = ActionExecutionContext(source: owner.endpoint, sessionID: owner.sessionID, inputID: "test")
    let root = try host.root
    let prompt = try root.makePromptTree()
    let other = try root.makePromptTree()
    #expect(prompt !== other)
    let client = try root.node(Speech.Playback.self)
    try prompt.load(Speech.Playback.self)
    #expect(prompt.isLoaded(Speech.Playback.self) && !other.isLoaded(Speech.Playback.self))
    let view = try prompt.node()
    #expect(try prompt.docs().contains("Speech.Playback.setVolume"))
    #expect(try prompt.instructions() == view.instructions(scope: .subtree))
    try prompt.unload(Speech.Playback.self)
    #expect(!prompt.isLoaded(Speech.Playback.self))
    #expect(try client === root.node(Speech.Playback.self))
    let channel = try await host.shell.register(
        owner: owner)
    let manifest = try ActionTreePrompt(view: view).manifest
    let registry = try CapabilityRegistry(
        actions: view.declarations.map { .init(alias: $0.path.description, declaration: $0) })
    let round = try await channel.start(roundID: "volume")
    let wait = System.wait().call
    let opening = try await round.push(manifest.resolve(wait, scope: .start))
    let request = System.Speech.Playback.setVolume(volume: 0.2)
    let nativeCall = ActionCall(request)
    let scheduled = try ScheduledAction(
        envelope: .init(source: .assistant, context: .init(sessionID: "test"), output: .actionCall(nativeCall)))
    #expect(scheduled.call.scalarArguments["volume"] == .number(0.2))
    #expect(try ActionInvocationSnapshot(scheduled.call).scalarArguments?["volume"] == .number(0.2))
    #expect(nativeCall.parameters["volume"] == "0.2")
    let typed = try await round.push(request)
    var decoder = AgentGenerator(capabilities: registry, manifest: manifest)
    for byte in #"<Speech.Playback.setVolume volume="0.8"/>"#.utf8 {
        for event in try decoder.append(Data([byte])) {
            guard case .action(let call) = event else {
                Issue.record("Unexpected event")
                return
            }
            #expect(call.functionRequest.actionPath == request.call.actionPath)
            #expect(call.functionRequest.scalarArguments["volume"] == .string("0.8"))
            let handle = try await round.push(#require(call.resolved))
            #expect(try await handle.wait() == .completed)
        }
    }
    let closing = try await round.push(manifest.resolve(wait, scope: .end))
    #expect(opening.id == closing.id)
    #expect(try await closing.wait() == .completed)
    #expect(try await opening.wait() == .completed)
    try await typed.wait()
    #expect(await volume.effects == [0.2, 0.8])
    #expect(try decoder.finish().isEmpty)
    let settlement = try await round.end()
    let report = try await settlement.results()
    #expect(report.executions.count == 3)
    #expect(report.executions.map(\.executionID).prefix(2) == [opening.id, typed.id])
    var finished: [String] = []
    for try await event in round.events {
        if case .finished(let result) = event { finished.append(result.executionID) }
    }
    #expect(finished.count == 3)
    #expect(finished.last == opening.id)
    #expect(Set(finished) == Set(report.executions.map(\.executionID)))
    try await client.call(Speech.Playback.setVolume(volume: 0.4))
    #expect(try await client.read(Speech.Playback.States.volume) == 0.4)
    let status = try await client.read(Speech.Playback.States.status)
    #expect(status.phase == "idle")
    #expect(await volume.effects == [0.2, 0.8, 0.4])

    let native = Speech.Playback.setVolume(volume: 0.6).identified(id: "provider")
    let declaration = try #require(view.declarations.first { $0.path == native.functionRequest.actionPath })
    let tools = try CapabilityRegistry(tools: [.init(alias: "volume", declaration: declaration)])
    let model = try ToolCallParser.parse(
        id: "provider", alias: "volume", argumentsJSON: Data(#"{"volume":0.6}"#.utf8),
        capabilities: tools)
    #expect(model == native)
    let engine = try host.executionPorts.direct
    let node = NodeClient<ActionIdentifier>(member: declaration.path) { request, output in
        try await engine.invokeNode(
            request, output: output, owner: owner, context: context,
            executionID: model.id, attachment: nil)
    }
    await #expect(throws: NodeError.self) {
        try await node.call(Speech.Playback.speak(audioID: "wrong-member").call)
    }
    #expect(try await node.call(model.functionRequest) == .completed)
    #expect(await volume.effects == [0.2, 0.8, 0.4, 0.6])
    try await host.stop()
    await #expect(throws: NodeError.self) { try await client.read(Speech.Playback.States.volume) }
    await #expect(throws: NodeError.self) { try await channel.start(roundID: "closed") }
}

// Deliberately give two typed paths the same leaf name and interface.
private protocol LogFixture: Sendable {
    var origin: String { get }
}
private struct LogSource: LogFixture {
    let origin: String
}
extension AgentPaths {
    fileprivate var logger: DependencyPath<any LogFixture> {
        .init(slot: .workspace) { _ in LogSource(origin: "agent") }
    }
}
extension GatewayPaths {
    fileprivate var logger: DependencyPath<any LogFixture> {
        .init(slot: .sender) { _ in LogSource(origin: "gateway") }
    }
}

@Node(path: "Fixture.Injection", doc: "Injection")
private final class InjectionFixture: Sendable {
    let retained = Mutex<(any GatewayAccess)?>(nil)
    @Action(name: "origins")
    func origins(
        @Inject(.gateway.logger) _ first: any LogFixture,
        @Inject(.agent.logger) _ second: any LogFixture, label: String
    ) -> String {
        first.origin + "/" + second.origin + "/" + label
    }

    @Action(name: "capture")
    func capture(@Inject(.gateway.sender) _ service: any GatewayAccess) {
        retained.withLock { $0 = service }
    }

    #if REJECT_REDUNDANT_INJECTION_ROOT
        @Action(name: "invalid")
        func invalid(@Inject(ActionShell.Dependencies.gateway.sender) _ service: any GatewayAccess) {}
    #elseif REJECT_DUPLICATE_INJECTION
        @Action(name: "invalid")
        func invalid(@Inject(.gateway.sender) _ a: any GatewayAccess, @Inject(.gateway.sender) _ b: any GatewayAccess) {
        }
    #elseif REJECT_WRONG_INJECTION_ROUTE
        @Action(name: "invalid", route: .context)
        func invalid(_ state: ActionStateContext, @Inject(.gateway.sender) _ service: any GatewayAccess) {}
    #elseif REJECT_RAW_CONTEXT_INPUT
        @Action(name: "invalid", route: .context)
        func invalid(_ input: any FunctionInput, path: String) {}
    #endif
}

@Test func injectedPathsSelectByProviderAndHideServicesFromArguments() throws {
    let fixture = InjectionFixture()
    #expect(InjectionFixture.originsDeclaration.parameters.map(\.name) == ["label"])
    #expect(InjectionFixture.Requests.origins(label: "ok").call.parameters == ["label": "ok"])
    #expect(try fixture.originsFromArguments(authoringInvocation(["label": "ok"])) == "gateway/agent/ok")
    #expect(throws: ActionArguments.ValidationError.self) {
        try fixture.originsFromArguments(authoringInvocation(["label": "ok", "first": "forged"]))
    }
}

@Test(.actionCatalog) @MainActor
func directTaskAccessRequiresTheIssuedCredential() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [AgentTaskActionApp()]))
    let executor = try host.configureExecution(resources: [])
    try host.start()
    let node = try host.root.node(AgentTask.self)
    let update = AgentTask.update(text: "work")
    #expect(update.call.parameters == ["text": "work"])
    await #expect(throws: (any Error).self) { try await node.call(update) }
    let owner = ExecutionOwner(endpoint: "writer", incarnation: "test", sessionID: "session")
    actor Writer {}
    let writer = Writer()
    defer { _fixLifetime(writer) }
    let credential = try host.registerOwner(writer)
    let tools = ToolDispatcher(
        catalog: try host.catalog(), executor: executor, feedback: .init(manager: AgentManager()))
    let call = update.identified(id: "provider")
    let input = AgentInput(id: "input", sessionID: owner.sessionID, payload: .text("ask"))
    let envelope = OutputEnvelope(source: .writer, context: input.context, output: .nodeRequest(call))
    try await AgentToolFeedbackDelivery.$returnsToCaller.withValue(true) {
        let unbound = try await tools.dispatch(call, envelope: envelope, owner: owner)
        #expect(unbound?.isError == true && unbound?.callID == call.id)
        let bound = try await tools.dispatch(call, envelope: envelope, owner: owner, credential: credential)
        #expect(bound?.isError == false && bound?.callID == call.id)
    }
    let directory = try host.installedTree().directory
    #expect(try await credential.read(AgentTask.States.list, in: directory).first?.requirements == ["work"])
    let channel = try await host.shell.register(credential: credential)
    #expect(try await channel.read(AgentTask.States.list).first?.requirements == ["work"])
    let round = try await channel.start(roundID: "check")
    for reason in ["   ", String(repeating: "字", count: 1400)] {
        let handle = try await round.push(AgentTask.cancel(reason: reason))
        await #expect(throws: NodeError.self) { try await handle.wait() }
    }
    try await round.push(AgentTask.cancel(reason: "stop")).wait()
    #expect(try await round.end().results().status == .partialFailure)
    #expect(try await channel.read(AgentTask.States.list).isEmpty)

    let fixture = InjectionFixture()
    var invocation = authoringInvocation([:])
    invocation.directBindings = ActionShell.Dependencies(gateway: ChannelSender()).bind()
    try fixture.captureFromArguments(invocation)
    let retained = try #require(fixture.retained.withLock { $0 })
    await #expect(throws: NodeError.self) { try await retained.send(to: "writer", text: "late") }
    try await channel.close()
    try await host.stop()
}

private final class ChannelSender: GatewayDependencies, PeerMessageSending {
    var sender: (any PeerMessageSending & AnyObject)? { self }
    let messages = Mutex<[String]>([])
    func send(to target: String, text: String, input: any FunctionInput) async throws {
        messages.withLock { $0.append(target + ":" + text) }
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func injectedDependenciesFailLocallyAndStayBoundToTheirChannel() async throws {
    let host = ActionsContainer()
    let volume = VolumeProbe()
    let app = SpeechActionApp(player: SpeechPlayer(playback: volume), events: SpeechEventNodes())
    try host.configure(BehaviorAssembly(capabilityModules: [app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [SpeechPlayer.resourceDefinition])
    try host.start()
    let root = try host.root
    let shell = try host.shell
    let prompt = try root.makePromptTree()
    let manifest = try ActionTreePrompt(view: prompt.node()).manifest
    let load = System.load(path: "Speech.Playback")
    let send = System.send(agent_id: "writer", text: "hello")
    #expect(Set(send.call.parameters.keys) == ["agent_id", "text"])
    #expect(Set(load.call.parameters.keys) == ["path"])
    let owner = ExecutionOwner(endpoint: "fixture", incarnation: "one", sessionID: "s")
    let empty = try await shell.register(owner: owner)
    let mixed = try await empty.start(roundID: "missing")
    let typed = try await mixed.push(load)
    let resolved = try await mixed.push(manifest.resolve(load.call))
    let scheduled = try await mixed.push(send)
    try await mixed.push(Speech.Playback.setVolume(volume: 0.4))
    await #expect(throws: NodeError.self) { try await typed.wait() }
    await #expect(throws: NodeError.self) { try await resolved.wait() }
    await #expect(throws: NodeError.self) { try await scheduled.wait() }
    let result = try await mixed.end().results()
    #expect(result.status == .partialFailure)
    #expect(result.executions.map(\.failure) == [.handlerFailed, .handlerFailed, .missingDependency, nil])
    #expect(result.executions.prefix(3).allSatisfy { $0.effect == .notStarted })
    #expect(await volume.effects == [0.4])
    try await empty.close()

    let sender = ChannelSender()
    let channel = try await shell.register(
        owner: owner, dependencies: .init(gateway: sender))
    #expect(
        try await shell.register(owner: owner, dependencies: .init(gateway: sender))
            === channel)
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await shell.register(
            owner: owner, dependencies: .init(gateway: ChannelSender()))
    }
    let next = try await channel.start(roundID: "gateway")
    await #expect { try await root.call(send) } throws: { error in
        (error as? ActionExecutionFailure)?.executionFailureCode == .missingDependency
    }
    let fixture = InjectionFixture()
    var input = authoringInvocation([:])
    input.channelLease = channel.bindings
    try fixture.captureFromArguments(input)
    let retained = try #require(fixture.retained.withLock { $0 })
    await #expect(throws: NodeError.self) { try await retained.send(to: "writer", text: "late") }
    #expect(sender.messages.withLock { $0.isEmpty })
    try await next.push(load)
    try await next.push(send)
    let report = try await next.end().results()
    #expect(report.executions.map(\.status) == [.failed, .succeeded])
    #expect(sender.messages.withLock { $0 } == ["writer:hello"])
    #expect(!prompt.isLoaded(Speech.Playback.self))
    try await channel.close()
    try await host.stop()
}

// Compile each rejection flag separately against the built public modules.
private func checkNodeTypes(
    client: Node<Speech.Playback>, round: Round
) async throws {
    let request = Speech.Playback.setVolume(volume: 0.5)
    let _: Void = try await client.call(request)
    try await round.push(request)
    #if REJECT_FOREIGN_NODE
        try await client.call(Speech.Synthesis.cancel(audioID: "x"))
    #elseif REJECT_EXECUTED_RESULT
        try await round.push(try await client.call(request))
    #elseif REJECT_MISSING_ARGUMENT
        try await client.call(Speech.Playback.setVolume())
    #elseif REJECT_WRONG_LABEL
        try await client.call(Speech.Playback.setVolume(level: 1))
    #elseif REJECT_WRONG_RESULT
        let _: String = try await client.call(request)
    #endif
}

@Test func installedCatalogBoundsExportsAndFencesDiscoveryCursors() throws {
    let root = try ActionCapabilityNode(
        path: "", summary: "System",
        children: [
            .init(
                path: "First", summary: "First", localizedSummaries: ["zh": "第一个"], instructions: ["en": "First guide"]),
            .init(path: "Second", summary: "Second", instructions: ["en": "Second guide"]),
        ])
    let directory = try ActionCapabilityDirectory(root: root)
    let system = try directory.reference(at: "")
    let page = try directory.children(of: system, language: "zh", limit: 1)
    #expect(page.items.map(\.summary) == ["第一个"])
    let cursor = try #require(page.next)
    let last = try directory.children(of: system, language: "zh", after: cursor, limit: 1)
    #expect(last.items.map(\.path) == ["Second"])
    #expect(last.next == nil)
    #expect(throws: NodeError.self) { try directory.children(of: system, after: cursor) }
    let other = try ActionCapabilityDirectory(root: root)
    #expect(throws: NodeError.self) { try other.children(of: other.reference(at: ""), language: "zh", after: cursor) }
    let text = try directory.catalog(at: system, scope: .subtree, maximumBytes: 2048)
    #expect(text.instructions == ["First guide", "Second guide"])
    #expect(throws: ActionCapabilityError.self) {
        try directory.catalog(at: system, scope: .subtree, maximumBytes: text.docs.utf8.count)
    }
}
