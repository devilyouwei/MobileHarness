import AgentCore
import Foundation
import FunctionContracts
import Testing
import UI

@testable import Actions
@testable import Agents

/// Window fixture shared by the selection cases. Reflecting metadata must never read live State.
private struct WindowDirectory {
    let resize = ActionDeclaration(
        path: .init(domain: "UI", module: "Window", function: "resize"), doc: "Resize this window.",
        parameters: [.init("width", type: .number, description: "Width in points.", constraints: "Positive")])
    let focus = ActionDeclaration(
        path: .init(domain: "UI", module: "Window", function: "focus"), doc: "Focus a window.")
    let status = ReadOnlyAppState<Void>(
        path: .init(domain: "UI", module: "Window", function: "status"), doc: "Window geometry.",
        schema: .object([.init(name: "width", doc: "Measured width.", type: .number)])
    ) { _ in .init(facts: Data("{}".utf8)) }
    let notice = ReadOnlyAppState<Void>(
        path: .init(domain: "UI", module: "Toast", function: "visible"), doc: "Current notice.", schema: .string
    ) { _ in .init(facts: Data(#""""#.utf8)) }

    func directory(required: Set<String> = []) throws -> ActionCapabilityDirectory {
        let modules = try ActionCapabilityNode.modules(
            for: "UI", actions: [resize, focus], states: [status.bound(to: ()), notice.bound(to: ())],
            summaries: ["Window": "Home windows."])
        let ui = try ActionCapabilityNode(
            path: "UI", summary: "Scene controls.", children: modules, requiredChildren: required)
        return try ActionCapabilityDirectory(
            root: .init(path: "", summary: "Root.", actions: SystemActionApp.contextCommands, children: [ui]))
    }

    func selection(
        startup: [String] = [], maximumDynamicLoads: Int = 8,
        pressureTieBreak: PromptSelection.PressureTieBreak = .recency, required: Set<String> = []
    ) throws -> PromptSelection {
        try PromptSelection(
            directory: directory(required: required),
            configuration: .init(
                startup: startup, maximumDynamicLoads: maximumDynamicLoads, pressureTieBreak: pressureTieBreak))
    }
}

extension PromptSelection {
    /// Business declarations; the root context commands are always presented.
    fileprivate func declarations() throws -> [ActionIdentifier] {
        try view().declarations.map(\.path).filter { !$0.domain.isEmpty }
    }

    fileprivate func statePaths() throws -> Set<ActionIdentifier> {
        Set(try ActionTreePrompt(view: view()).states.map(\.declaration.path))
    }
}

private func call(_ path: String, _ parameters: [String: String] = [:], scope: CallScope? = nil) throws -> ActionCall {
    let identifier = try #require(ActionIdentifier(path: path))
    return ActionCall(
        actionPath: .init(domain: identifier.domain, module: identifier.module, function: identifier.function),
        parameters: parameters, scope: scope)
}

private actor ContextReadCounter {
    private var reads: [String: Int] = [:]
    func record(_ path: String) { reads[path, default: 0] += 1 }
    func snapshot() -> [String: Int] { reads }
}

@Test func startupPathsAreResidentAndRequiredChildrenFollowTheirParent() throws {
    let fixture = WindowDirectory()
    var resident = try fixture.selection(startup: ["UI.Window", "UI.Toast"])
    #expect(Set(try resident.declarations()) == [fixture.resize.path, fixture.focus.path])
    #expect(try resident.statePaths() == [fixture.notice.declaration.path, fixture.status.declaration.path])
    for path in ["", "UI", "UI.Window", "UI.Window.resize", "UI.Toast"] {
        #expect(throws: ActionCapabilityError.requiredNode(path)) { try resident.unload(path) }
    }
    try resident.load("UI.Window")
    try resident.load("UI.Window.focus")
    #expect(resident.selection.paths == ["UI.Toast", "UI.Window"])

    var required = try fixture.selection(required: ["Window"])
    try required.load("UI")
    #expect(Set(try required.declarations()) == [fixture.resize.path, fixture.focus.path])
    #expect(throws: ActionCapabilityError.requiredNode("UI.Window")) { try required.unload("UI.Window") }
    try required.unload("UI")
    #expect(try required.declarations().isEmpty)
    #expect(throws: ActionCapabilityError.unknownNode("UI.Absent")) {
        try fixture.selection(startup: ["UI.Absent"])
    }
    for path in ["UI.missing", "UI..Window", ".UI", "UI."] {
        #expect(throws: ActionCapabilityError.unknownNode(path)) { try required.load(path) }
        #expect(throws: ActionCapabilityError.unknownNode(path)) { try required.unload(path) }
    }
}

@Test func reconfigurationKeepsDynamicSelectionsAndTheNewStartupResidency() throws {
    let fixture = WindowDirectory()
    var previous = try fixture.selection(startup: ["UI.Window"])
    try previous.load("UI.Toast")
    let reduced = try PromptSelection(
        directory: fixture.directory(),
        configuration: .init(startup: ["UI.Window"], maximumDynamicLoads: 4), restoring: previous)
    var restored = reduced
    #expect(Set(try restored.declarations()) == [fixture.resize.path, fixture.focus.path])
    #expect(try restored.statePaths().contains(fixture.notice.declaration.path))
    #expect(throws: ActionCapabilityError.requiredNode("UI.Window.focus")) { try restored.unload("UI.Window.focus") }
    try restored.unload("UI.Toast")
    #expect(try !restored.statePaths().contains(fixture.notice.declaration.path))
}

@Test func boundedSelectionEvictsColdSelectionsAndPreservesIndependentChildren() throws {
    let fixture = WindowDirectory()
    var selection = try fixture.selection(startup: ["UI.Toast"], maximumDynamicLoads: 2)
    try selection.load("UI")
    try selection.load("UI.Window")
    selection.publish()
    selection.record(try #require(selection.credit(for: fixture.focus.path)))
    let snapshot = try selection.view()

    try selection.load("UI.Window.status")
    let app = try #require(try selection.view().children.first)
    #expect(!app.expanded)
    #expect(try selection.declarations().contains(fixture.focus.path))
    #expect(try selection.statePaths().count == 2)
    #expect(snapshot.children.first?.expanded == true)

    for _ in 0..<7 { selection.publish() }
    #expect(try selection.declarations().contains(fixture.focus.path))
    selection.publish()
    #expect(try selection.declarations().isEmpty)
    #expect(try selection.statePaths() == [fixture.notice.declaration.path])
    try selection.load("UI.Window")
    #expect(try selection.declarations().contains(fixture.focus.path))
    #expect(selection.credit(for: fixture.notice.declaration.path) == nil)
}

@Test @MainActor func parentEvictionAndExplicitUnloadPublishTheSameChildVisibility() async throws {
    let open = ActionDeclaration(path: try #require(ActionIdentifier(path: "Notes.open")), doc: "")
    let read = ActionDeclaration(path: try #require(ActionIdentifier(path: "Notes.Files.read")), doc: "")
    let states = try ["Notes.title", "Notes.Files.name"].map { path in
        ReadOnlyAppState<Void>(path: try #require(ActionIdentifier(path: path)), doc: "", schema: .string) { _ in
            .init(facts: try JSONEncoder().encode("Sample for " + path))
        }.bound(to: ())
    }
    let notes = try ActionCapabilityNode(
        path: "Notes", summary: "Note tools.", instructions: ["en": "Parent guide."],
        children: ActionCapabilityNode.modules(
            for: "Notes", actions: [open, read], states: states,
            instructions: ["Notes.Files": ["en": "File guide."]]))
    let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "", children: [notes]))
    func markdown(_ selection: PromptSelection) async throws -> String {
        try await directory.snapshot(selection.selection).markdown
    }
    var selection = try PromptSelection(directory: directory, configuration: .init(startup: []))
    let initial = try await markdown(selection)
    try selection.load("Notes")
    try selection.load("Notes.Files")
    let both = try await markdown(selection)
    #expect(
        both.contains("<Notes.open/>") && both.contains("Sample for Notes.title") && both.contains("Parent guide."))
    for _ in 0..<7 { selection.publish() }
    selection.record(try #require(selection.credit(for: read.path)))
    var explicit = selection

    selection.publish()
    let automatic = try await markdown(selection)
    #expect(automatic.contains("## Notes\n\nNote tools.\nUnexpanded."))
    #expect(
        !automatic.contains("Notes.open") && !automatic.contains("Notes.title")
            && !automatic.contains("Parent guide."))
    #expect(automatic.contains("### Notes.Files\n") && automatic.contains("<Notes.Files.read/>"))
    #expect(automatic.contains("Sample for Notes.Files.name") && automatic.contains("File guide."))
    #expect(try selection.declarations() == [read.path])

    try explicit.unload("Notes")
    #expect(try await markdown(explicit) == automatic)
    #expect(try explicit.declarations() == [read.path])
    try explicit.unload("Notes.Files")
    #expect(try await markdown(explicit) == initial)
    #expect(try explicit.declarations().isEmpty)
    try explicit.load("Notes")
    #expect(try explicit.declarations() == [open.path])
}

@Test func defaultCapacityRanksActualUses() throws {
    let declarations = try (1...9).map { number in
        ActionDeclaration(path: try #require(ActionIdentifier(path: "Node\(number).run")), doc: "")
    }
    let nodes = try declarations.map { declaration in
        try ActionCapabilityNode(path: declaration.path.nodePath, summary: "", children: [.init(action: declaration)])
    }
    let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "", children: nodes))
    var selection = try PromptSelection(directory: directory, configuration: .init(startup: []))
    for index in 1...8 { try selection.load("Node\(index)") }
    selection.publish()
    selection.record(try #require(selection.credit(for: declarations[0].path)))
    try selection.load("Node9")
    let paths = try selection.declarations().map(\.nodePath)
    #expect(paths.count == 8)
    #expect(paths.contains("Node1") && !paths.contains("Node2"))

    var reloaded = try PromptSelection(
        directory: directory, configuration: .init(startup: [], maximumDynamicLoads: 2))
    reloaded.publish()
    try reloaded.load("Node1")
    let previous = try #require(reloaded.credit(for: declarations[0].path))
    try reloaded.unload("Node1")
    try reloaded.load("Node1")
    try reloaded.load("Node2")
    reloaded.record(previous)
    try reloaded.load("Node3")
    #expect(try reloaded.declarations().map(\.nodePath) == ["Node2", "Node3"])
}

@Test func repeatedLoadRefreshesUsageWithoutAModelRound() throws {
    let fixture = WindowDirectory()
    var selection = try fixture.selection(maximumDynamicLoads: 2)
    try selection.load("UI.Window")
    for _ in 0..<7 { selection.publish() }
    try selection.load("UI.Window")
    for _ in 0..<7 { selection.publish() }
    #expect(try selection.declarations().contains(fixture.focus.path))
    selection.publish()
    #expect(try !selection.declarations().contains(fixture.focus.path))
}

@Test func incomingChildRetainsItsOwnLargePromptWhenChoosingAWeightedVictim() throws {
    let parent = try ActionCapabilityNode(
        path: "A", summary: "",
        children: [.init(path: "A.B", summary: "", instructions: ["en": String(repeating: "b", count: 4000)])],
        requiredChildren: ["B"])
    let sibling = try ActionCapabilityNode(
        path: "C", summary: "", instructions: ["en": String(repeating: "c", count: 500)])
    let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "", children: [parent, sibling]))
    var selection = try PromptSelection(
        directory: directory,
        configuration: .init(startup: [], maximumDynamicLoads: 2, pressureTieBreak: .promptBytes))
    try selection.load("A")
    try selection.load("C")
    try selection.load("A.B")
    let text = try directory.markdown(selection.selection)
    #expect(text.contains(String(repeating: "b", count: 4000)))
    #expect(text.contains(String(repeating: "c", count: 500)) == false)
    #expect(try selection.view().children.first { $0.path == "A" }?.expanded == true)
}

@Test func configurationValidatesDynamicCapacityAndTieBreak() throws {
    typealias Configuration = PromptSelection.Configuration
    let decoder = JSONDecoder()
    let standard = try decoder.decode(Configuration.self, from: Data(#"{"startup":[]}"#.utf8))
    let configured = try decoder.decode(
        Configuration.self, from: Data(#"{"startup":[],"maximumDynamicLoads":3}"#.utf8))
    #expect(standard.pressureTieBreak == .recency)
    let weighted = try decoder.decode(
        Configuration.self, from: Data(#"{"startup":[],"pressureTieBreak":"promptBytes"}"#.utf8))
    #expect(weighted.pressureTieBreak == .promptBytes)
    for value in ["null", #""unknown""#] {
        let input = Data(("{\"startup\":[],\"pressureTieBreak\":" + value + "}").utf8)
        #expect(throws: (any Error).self) { try decoder.decode(Configuration.self, from: input) }
    }
    #expect(standard.maximumDynamicLoads == 8)
    #expect(configured.maximumDynamicLoads == 3)
    for raw in ["0", "129", "null"] {
        #expect(throws: (any Error).self) {
            try decoder.decode(
                Configuration.self,
                from: Data(#"{"startup":[],"maximumDynamicLoads":"#.utf8) + Data(raw.utf8) + Data("}".utf8))
        }
    }
    #expect(throws: PromptSelection.SelectionError.invalidConfiguration("actions")) {
        try decoder.decode(Configuration.self, from: Data(#"{"startup":[],"extra":1}"#.utf8))
    }
}

@Test(.actionCatalog) @MainActor func failedContextCommandsLeaveSelectionUnchanged() async throws {
    final class Client {}
    struct Rejected: Error {}
    let client = Client()
    defer { _fixLifetime(client) }
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [host.vision.app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let grant = try host.registerOwner(client)
    let tree = try host.root.makePromptTree(credential: grant)
    let policy = tree.channelPrompt { candidate in
        guard try !candidate.node(at: "Vision").expanded else { throw Rejected() }
    }
    let channel = try await host.shell.install(
        owner: .init(endpoint: "client", incarnation: "one"),
        credential: grant, bindings: .init(prompt: policy))
    let before = try await channel.read(System.States.prompt)
    let changes = try channel.observeState(paths: [System.States.prompt.path])
    let round = try await channel.start(roundID: "reject")
    let rejected = try await round.push(System.load(path: "Vision"))
    await #expect(throws: NodeError.self) { try await rejected.wait() }
    let report = try await round.end().results()
    #expect(report.executions.count == 1 && report.executions.first?.status == .failed)
    #expect(try await channel.read(System.States.prompt) == before)
    #expect(changes.revision == 0)
    #expect(try !tree.node(at: "Vision").expanded)
    try await host.stop()
}

@Test func unloadedXMLActionsUseInstalledSchemasWithoutExpandingToolGrants() throws {
    let path = try #require(ActionIdentifier(path: "Media.play"))
    let play = ActionDeclaration(
        path: path, doc: "Play.",
        parameters: [.init("mode", values: ["once", "repeat"]), .init("volume", type: .number, required: false)],
        tagForm: .both)
    let media = try ActionCapabilityNode(
        path: "Media", summary: "Media",
        children: ActionCapabilityNode.modules(for: "Media", actions: [play], states: []))
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [media])
    let directory = try ActionCapabilityDirectory(root: root)
    let view = try directory.project(.init())
    let registry = try CapabilityRegistry(view: view, grants: CapabilityRegistry())
    let manifest = try ActionTreePrompt(view: view).manifest
    #expect(registry.actions.isEmpty && manifest.actions.isEmpty)
    #expect(throws: GenerationError.unknownCapability) {
        try registry.resolveTool("Media.play", arguments: ["mode": "once"])
    }
    var generator = AgentGenerator(capabilities: registry, manifest: manifest)
    #expect(try generator.append("<Media.pl").isEmpty)
    let pair = try generator.append(#"ay mode="once"></Media.play>"#).compactMap(\.actionCall)
    #expect(pair.map(\.scope) == [.start, .end])
    let other = try CapabilityRegistry(
        view: ActionCapabilityDirectory(root: root).project(.init()), grants: CapabilityRegistry())
    for call in pair {
        #expect(registry.permits(call))
        #expect(!other.permits(call))
    }
    #expect(try generator.append(#"<Media.play mode="bad"><Media.play mode="once">"#).isEmpty)
    #expect(try generator.append("</Media.play>ignored<Media.play mode='once'/>").isEmpty)
    var incomplete = generator
    #expect(throws: GenerationError.incompleteDocument) { try incomplete.finish() }
    let invalidPair = try generator.append("</Media.play>")
    #expect(invalidPair == [.rejected(.init(kind: .action, alias: "Media.play", reason: .invalidParameters))])
    let events = try generator.append(
        #"<Media.play/><Media.play mode="bad"/><Media.play mode="once" volume="loud"/>"#
            + #"<Media.play mode="once" extra="1"/><Media.missing/><Media.play mode="repeat"/>"#)
    let failures = events.compactMap { event -> GenerationError? in
        if case .rejected(let rejection) = event { return rejection.reason }
        return nil
    }
    #expect(
        failures == [
            .invalidParameters, .invalidParameters, .invalidParameters, .invalidParameters, .unknownCapability,
        ])
    let valid = try #require(events.last?.actionCall)
    #expect(valid.actionPath == path && registry.permits(valid))
    #expect(try generator.finish().isEmpty)
}

@Test func exactActionAccessExpandsOnlyItsOwnerAndRespectsRequiredChildren() throws {
    let fixture = WindowDirectory()
    var selection = try fixture.selection(startup: ["UI.Window.focus"])
    for path in ["UI.Window", "UI.Window.missing", "UI.Window.status", "load"] {
        let changed = try selection.access(try #require(ActionIdentifier(path: path)))
        #expect(!changed)
    }
    #expect(selection.selection.paths == ["UI.Window.focus"])
    let loaded = try selection.access(fixture.focus.path)
    #expect(loaded && selection.isLoaded("UI.Window") && !selection.isLoaded("UI"))
    #expect(try selection.statePaths() == [fixture.status.declaration.path])
    var inherited = try fixture.selection(required: ["Window"])
    try inherited.load("UI")
    for _ in 0..<7 { inherited.publish() }
    let changed = try inherited.access(fixture.resize.path)
    inherited.publish()
    #expect(!changed && inherited.selection.paths == ["UI"])
    try inherited.unload("UI")
    #expect(!inherited.isLoaded("UI.Window"))
}

@Test func modelAccessOrdersTiesWithoutInventingVerifiedUses() throws {
    let fixture = WindowDirectory()
    var selection = try fixture.selection(maximumDynamicLoads: 2)
    _ = try selection.access(fixture.focus.path)
    try selection.load("UI.Toast")
    _ = try selection.access(fixture.resize.path)
    try selection.load("UI")
    #expect(selection.selection.paths == ["UI", "UI.Window"])
    try selection.load("UI.Toast")
    #expect(selection.selection.paths == ["UI", "UI.Toast"])
}

@Test @MainActor func automaticLoadIsTransactionalAndFencedByThePublication() async throws {
    let fixture = WindowDirectory()
    let directory = try fixture.directory()
    let registry = AgentPromptRegistry(fixtureCapabilityTree(directory))
    try registry.open(session: "s")
    let tree = try registry.tree(session: "s", role: "r", configuration: .init(startup: [], maximumDynamicLoads: 1))
    let peer = try registry.tree(session: "s", role: "other", configuration: .init(startup: []))
    try tree.load(path: "UI.Toast")
    let first = try tree.prepare()
    let revision = tree.revision
    #expect(throws: GenerationError.limitExceeded) {
        try tree.modelAccess(fixture.focus.path, publicationID: first.id) { _ in throw GenerationError.limitExceeded }
    }
    #expect(tree.revision == revision)
    #expect(try tree.reference(at: "UI.Toast") == directory.reference(at: "UI.Toast"))
    let current = try tree.prepare()
    try tree.modelAccess(fixture.focus.path, publicationID: first.id) { _ in Issue.record("Stale publication") }
    #expect(tree.revision == revision)
    try tree.modelAccess(fixture.focus.path, publicationID: current.id) { _ in }
    #expect(tree.revision == revision + 1)
    #expect(try tree.reference(at: "UI.Window") == directory.reference(at: "UI.Window"))
    #expect(try await registry.snapshot(of: current).manifest.action(at: fixture.focus.path) == nil)
    #expect(try peer.prepare().selection.paths.isEmpty)
    let next = try tree.prepare()
    #expect(next.selection.paths == ["UI.Window"])
    #expect(try await registry.snapshot(of: next).manifest.action(at: fixture.focus.path) != nil)
    try tree.reset()
    try tree.modelAccess(fixture.focus.path, publicationID: next.id) { _ in Issue.record("Retired publication") }
    #expect(try tree.prepare().selection.paths.isEmpty)
}

@Test @MainActor func usageCountsVerifiedModelCallsAgainstTheirPublication() async throws {
    let fixture = WindowDirectory()
    let sessions = try AgentPromptRegistry(fixtureCapabilityTree(fixture.directory()))
    let configuration = PromptTree.Configuration(startup: [], maximumDynamicLoads: 1)
    for session in ["first", "second"] {
        try sessions.open(session: session)
        try sessions.tree(session: session, role: "r", configuration: configuration).load(path: "UI.Window")
    }
    func publish(_ session: String) async throws -> (PromptTree.Publication, ActionCallManifest) {
        let publication = try sessions.tree(session: session, role: "r", configuration: configuration).prepare()
        return (publication, try await sessions.snapshot(of: publication).manifest)
    }
    for _ in 1...6 { _ = try await publish("first") }
    let (current, manifest) = try await publish("first")
    let resize = fixture.resize.path.description
    let rejected = [
        try call("UI.Window.resize"),
        try call("UI.Window.resize", ["width": "wide"]),
        try call("UI.Window.resize", ["width": "1", "height": "2"]),
        try call("UI.Window.missing"),
        try call(resize, ["width": "1"], scope: .start),
        try call(resize, scope: .end),
    ]
    for invalid in rejected {
        #expect(!sessions.recordUse(of: invalid, manifest: manifest, publication: current))
    }
    _ = try await publish("first")
    let (evicted, retained) = try await publish("first")
    #expect(retained.action(at: fixture.resize.path) == nil)
    let registry = try CapabilityRegistry(view: evicted.view, grants: CapabilityRegistry())
    var generator = AgentGenerator(capabilities: registry, manifest: retained)
    let valid = try #require(generator.append(#"<UI.Window.resize width="1"/>"#).first?.actionCall)
    #expect(registry.permits(valid))
    #expect(!sessions.recordUse(of: valid, manifest: retained, publication: evicted))
    #expect(retained.nodes.contains { $0.path == "UI" && !$0.expanded })

    for _ in 1...6 { _ = try await publish("second") }
    let (stale, staleManifest) = try await publish("second")
    sessions.close(session: "second")
    try sessions.open(session: "second")
    try sessions.tree(session: "second", role: "r", configuration: configuration).load(path: "UI.Window")
    #expect(!sessions.recordUse(of: try call(resize, ["width": "1"]), manifest: staleManifest, publication: stale))

    for _ in 1...6 { _ = try await publish("second") }
    let (live, liveManifest) = try await publish("second")
    let other = AgentPromptRegistry(sessions.capabilities)
    try other.open(session: "second")
    _ = try other.tree(session: "second", role: "r", configuration: configuration)
    await #expect(throws: PromptTree.HandleError.closed) { _ = try await other.snapshot(of: live) }
    #expect(!other.recordUse(of: try call("UI.Window.focus"), manifest: liveManifest, publication: live))
    #expect(sessions.recordUse(of: try call(resize, ["width": "1"]), manifest: liveManifest, publication: live))
    #expect(sessions.recordUse(of: try call("UI.Window.focus"), manifest: liveManifest, publication: live))
    let (_, kept) = try await publish("second")
    #expect(kept.action(at: fixture.resize.path) != nil)
}

/// Replay identical explicit loads and verified uses with fixed State values.
@Test @MainActor func promptWeightReplayMeasuresBytesAndReloads() async throws {
    let reads = ContextReadCounter()
    let nodes = try ["A", "B", "C"].map { name in
        let state = ReadOnlyAppState<Void>(
            path: try #require(ActionIdentifier(path: name + ".value")), doc: "", schema: .string
        ) { _ in
            await reads.record(name)
            let text = name == "B" ? String(repeating: "字", count: 160) : name
            return .init(facts: try JSONEncoder().encode(text))
        }
        let action = ActionDeclaration(path: try #require(ActionIdentifier(path: name + ".run")), doc: "")
        return try ActionCapabilityNode(
            path: name, summary: "",
            children: ActionCapabilityNode.modules(for: name, actions: [action], states: [state.bound(to: ())]))
    }
    let directory = try ActionCapabilityDirectory(
        root: .init(path: "", summary: "", actions: SystemActionApp.contextCommands, children: nodes))
    func replay(_ policy: PromptSelection.PressureTieBreak, revisit: String, hit: String? = nil) async throws
        -> (meanBytes: Double, shortReloads: Int)
    {
        let configuration = PromptTree.Configuration(
            startup: [], maximumDynamicLoads: 2, pressureTieBreak: policy)
        let sessions = AgentPromptRegistry(fixtureCapabilityTree(directory))
        try sessions.open(session: "s")
        var sizes: [Int] = []
        var lastEviction: [String: Int] = [:]
        var reloads = 0
        var latest: (PromptTree.Publication, ActionCallManifest)?
        func loadPath(_ path: String) throws {
            func expanded() throws -> Set<String> {
                let view = try sessions.tree(session: "s", role: "r", configuration: configuration).node()
                return Set(view.children.filter(\.expanded).map(\.path))
            }
            let before = try expanded()
            if let prior = lastEviction.removeValue(forKey: path), sizes.count - prior <= 8 { reloads += 1 }
            try sessions.tree(session: "s", role: "r", configuration: configuration).load(path: path)
            for evicted in before.subtracting(try expanded()) { lastEviction[evicted] = sizes.count }
        }
        func publish() async throws {
            let publication = try sessions.tree(session: "s", role: "r", configuration: configuration).prepare()
            let snapshot = try await sessions.snapshot(of: publication)
            sizes.append(snapshot.markdown.utf8.count)
            latest = (publication, snapshot.manifest)
        }
        try loadPath("A")
        try loadPath("B")
        try await publish()
        if let hit, let (publication, manifest) = latest {
            #expect(sessions.recordUse(of: try call(hit + ".run"), manifest: manifest, publication: publication))
        }
        let before = await reads.snapshot()
        try loadPath("C")
        #expect(await reads.snapshot() == before)
        try await publish()
        try loadPath(revisit)
        try await publish()
        return (Double(sizes.reduce(0, +)) / Double(sizes.count), reloads)
    }
    for revisit in ["A", "B"] {
        let baseline = try await replay(.recency, revisit: revisit)
        let weighted = try await replay(.promptBytes, revisit: revisit)
        print("weight replay revisit=\(revisit) baseline=\(baseline) weighted=\(weighted)")
        #expect(weighted.meanBytes < baseline.meanBytes)
        #expect(baseline.shortReloads == (revisit == "A" ? 1 : 0))
        #expect(weighted.shortReloads == (revisit == "A" ? 0 : 1))
    }
    let hot = try await replay(.promptBytes, revisit: "B", hit: "B")
    #expect(hot.shortReloads == 0)
}

@Test @MainActor func rolesKeepIndependentSelectionsOverOneDirectory() async throws {
    let fixture = WindowDirectory()
    let sessions = try AgentPromptRegistry(fixtureCapabilityTree(fixture.directory()))
    try sessions.open(session: "chat")
    _ = try sessions.tree(session: "chat", role: "one", configuration: .init(startup: ["UI.Window"]))
    _ = try sessions.tree(session: "chat", role: "two", configuration: .init(startup: []))
    let first = try await sessions.existing("chat", "one").snapshot()
    let other = try await sessions.existing("chat", "two").snapshot()
    #expect(first.manifest.action(at: fixture.resize.path) != nil)
    #expect(other.manifest.action(at: fixture.resize.path) == nil)
    #expect(throws: ActionCapabilityError.unknownNode("UI.Window")) { try other.markdown(.subtrees(["UI.Window"])) }
    sessions.close(session: "chat")
    try sessions.open(session: "chat")
    await #expect(throws: PromptTree.HandleError.missing) {
        _ = try await sessions.existing("chat", "one").snapshot()
    }
}

@Test func recursiveUnloadReleasesDescendantSelectionsButKeepsStartupPaths() throws {
    let read = ActionDeclaration(path: try #require(ActionIdentifier(path: "Notes.Files.read")), doc: "Read")
    let child = try ActionCapabilityNode(path: "Notes.Files", summary: "Files", children: [.init(action: read)])
    let parent = try ActionCapabilityNode(path: "Notes", summary: "Notes", children: [child])
    let sibling = try ActionCapabilityNode(path: "NotesExtra", summary: "Neighbor")
    let directory = try ActionCapabilityDirectory(
        root: .init(path: "", summary: "System", children: [parent, sibling]))
    var selection = try PromptSelection(directory: directory, configuration: .init(startup: []))
    try selection.load(sibling.path)
    let baseline = try directory.markdown(selection.selection)
    try selection.load(child.path)
    let childOnly = try directory.markdown(selection.selection)
    #expect(childOnly != baseline)
    try selection.load(parent.path)
    try selection.unload(parent.path)
    #expect(try directory.markdown(selection.selection) == childOnly)
    try selection.load(parent.path)
    try selection.load(read.path.description)
    let other = selection
    try selection.unload(parent.path, recursive: true)
    #expect(try directory.markdown(selection.selection) == baseline)
    #expect(try !selection.declarations().contains(read.path))
    #expect(try other.declarations().contains(read.path))
    #expect(throws: ActionCapabilityError.unknownNode("Missing")) { try selection.unload("Missing") }

    var pinned = try PromptSelection(directory: directory, configuration: .init(startup: [child.path]))
    try pinned.load(parent.path)
    try pinned.unload(parent.path, recursive: true)
    #expect(try pinned.declarations().contains(read.path))
    #expect(throws: ActionCapabilityError.requiredNode(child.path)) {
        try pinned.unload(child.path, recursive: true)
    }
}

@Test @MainActor func typedSystemCommandsKeepMappedReferencesAndPublicationsIsolated() async throws {
    let fixture = WindowDirectory()
    let sessions = try AgentPromptRegistry(fixtureCapabilityTree(fixture.directory()))
    try sessions.open(session: "s")
    let first = try sessions.tree(session: "s", role: "first", configuration: .init(startup: []))
    let second = try sessions.tree(session: "s", role: "second", configuration: .init(startup: ["UI.Window"]))
    #expect(try first.reference(at: "") == second.reference(at: ""))
    let before = try await first.snapshot()
    try first.load(path: "UI.Window")
    let loaded = try await first.snapshot()
    #expect(try first.reference(at: "UI.Window") == second.reference(at: "UI.Window"))
    #expect(try first.node(at: "UI.Window").docs().contains("UI.Window.resize"))
    #expect(before.manifest.action(at: fixture.resize.path) == nil)
    try first.unload(path: "UI.Window")
    #expect(throws: ActionCapabilityError.self) { try first.reference(at: "UI.Window") }
    #expect(loaded.manifest.action(at: fixture.resize.path) != nil)
    #expect(try await second.snapshot().manifest.action(at: fixture.resize.path) != nil)
    sessions.close(session: "s")
    try sessions.open(session: "s")
    #expect(throws: PromptTree.HandleError.closed) {
        try first.load(path: "UI.Window")
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func ownerPromptSupportsNativeAndOrderedCommandsWithoutInjection() async throws {
    actor Client {}
    final class Peer {}
    let client = Client()
    let peer = Peer()
    defer {
        _fixLifetime(client)
        _fixLifetime(peer)
    }
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [host.vision.app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let root = try host.root
    let credential = try host.registerOwner(client)
    let key = System.States.prompt
    try await root.call(System.load(path: "Vision"), credential: credential)
    let tree = try root.makePromptTree(credential: credential)
    let channel = try await host.shell.register(credential: credential)
    let other = try await host.shell.register(credential: host.registerOwner(peer))
    let anonymous = try await host.shell.register()
    await #expect(throws: NodeError.self) { try await anonymous.read(key) }
    await #expect(throws: NodeError.self) { try await anonymous.observe(key) }
    #expect(try await !other.read(key).configured)
    var observer = try await channel.observe(key).makeAsyncIterator()
    let initial = try #require(try await observer.next())
    #expect(initial.loaded == ["Vision"])
    let frozen = try await channel.snapshot(tree)
    #expect(frozen.prompt.samples[key.path] == nil)
    #expect(!frozen.manifest.states.contains { $0.path == key.path })
    #expect(!frozen.markdown.contains("- `prompt`"))
    let round = try await channel.start(roundID: "unload")
    try await round.push(System.unload(path: "Vision")).wait()
    try await round.end().wait()
    let changed = try #require(try await observer.next())
    #expect(changed.loaded.isEmpty && changed.revision > initial.revision)
    #expect(try !tree.node(at: "Vision").expanded)
    #expect(try frozen.view.node(at: "Vision").expanded)
    #expect(try await !other.read(key).configured)
    try await host.unregisterOwner(credential)
    #expect(try await observer.next() == nil)
    await #expect(throws: NodeError.self) { try await root.call(System.load(path: "Vision"), credential: credential) }
    try await host.stop()
}

@Test(.actionCatalog) @MainActor func ownerPromptSharesCommandsAndPagingAcrossSessionsAndInstances() async throws {
    final class Client {}
    actor Other {}
    let client = Client()
    let replacement = Client()
    let other = Other()
    defer {
        _fixLifetime(client)
        _fixLifetime(replacement)
        _fixLifetime(other)
    }
    let host = ActionsContainer()
    try host.configure(
        BehaviorAssembly(
            capabilityModules: [SpeechActionApp(), AgentTaskActionApp(), host.vision.app],
            rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let grant = try host.registerOwner(client)
    let registry = try AgentPromptRegistry(host.installedTree())
    let config = PromptTree.Configuration(startup: [], maximumDynamicLoads: 2)
    func handle(_ session: String) throws -> PromptTree {
        try registry.open(session: session)
        return try registry.tree(session: session, role: "client", configuration: config, credential: grant)
    }
    let first = try handle("a")
    let second = try handle("b")
    let isolated = try host.root.makePromptTree(credential: host.registerOwner(other))
    let channel = try await host.shell.register(
        owner: .init(endpoint: "client", incarnation: "one"),
        credential: grant)
    let round = try await channel.start(roundID: "load")
    try await round.push(System.load(path: "Speech")).wait()
    #expect(second.isLoaded(Speech.self))
    #expect(!isolated.isLoaded(Speech.self))
    try second.unload(Speech.self)
    #expect(!first.isLoaded(Speech.self))
    try first.load(Speech.self)
    let speech = Speech.setSpeaking(enabled: true).call.actionPath
    let published = try first.prepare()
    #expect(first.record(speech, publication: published))
    try second.load(AgentTask.self)
    let latest = try second.prepare()
    #expect(!first.record(speech, publication: published))
    try await round.end().wait()
    registry.close(session: "a")
    #expect(throws: PromptTree.HandleError.closed) { try first.reset() }
    #expect(second.isLoaded(Speech.self))
    try await host.unregisterOwner(grant)
    #expect(throws: NodeError.self) { try second.load(path: "Vision") }
    let next = try host.registerOwner(replacement)
    let reopened = try host.root.makePromptTree(credential: next)
    #expect(reopened.configuration == config)
    #expect(reopened.isLoaded(AgentTask.self))
    try reopened.load(path: "Vision")
    // The verified Speech hit outweighs the more recent AgentTask load after owner replacement.
    #expect(reopened.isLoaded(Speech.self))
    #expect(!reopened.isLoaded(AgentTask.self))
    try reopened.modelAccess(AgentTask.update(text: "ignored").call.actionPath, publicationID: latest.id) { _ in }
    #expect(!reopened.isLoaded(AgentTask.self))
    await #expect(throws: PromptTree.HandleError.closed) { try await reopened.snapshot(of: latest) }
    for _ in 0..<6 { _ = try reopened.prepare() }
    #expect(reopened.isLoaded(Speech.self))
    _ = try reopened.prepare()
    #expect(!reopened.isLoaded(Speech.self))
    #expect(try reopened.node(at: "Vision").expanded)
    try await host.stop()
    #expect(throws: NodeError.self) { try reopened.docs() }
}

@Test(.actionCatalog) @MainActor func ownerPromptReconfigurationAndResetAreAtomic() async throws {
    final class Client {}
    var client: Client? = Client()
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [SpeechActionApp(), AgentTaskActionApp()]))
    try host.configureExecution(resources: [])
    try host.start()
    let grant = try host.registerOwner(#require(client))
    let original = try host.root.makePromptTree(credential: grant)
    try original.load(Speech.self)
    client = nil
    #expect(throws: NodeError.self) { try original.reset() }
    let replacement = Client()
    defer { _fixLifetime(replacement) }
    let next = try host.registerOwner(replacement)
    let restored = try host.root.makePromptTree(credential: next)
    #expect(throws: ActionCapabilityError.self) {
        try host.root.makePromptTree(configuration: .init(startup: ["Absent"]), credential: next)
    }
    #expect(restored.isLoaded(Speech.self))
    let changed = try host.root.makePromptTree(startup: [AgentTask.self], credential: next)
    #expect(throws: PromptTree.HandleError.closed) { try restored.reset() }
    #expect(changed.isLoaded(Speech.self))
    let publication = try changed.prepare()
    let peer = try host.root.makePromptTree(credential: next)
    try peer.reset()
    #expect(!changed.isLoaded(Speech.self))
    #expect(changed.isLoaded(AgentTask.self))
    await #expect(throws: PromptTree.HandleError.closed) { try await changed.snapshot(of: publication) }
    try await host.stop()
}

@Test(.actionCatalog) @MainActor func promptTreeTracksOnlyItsLiveRoleProjection() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [host.vision.app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let sessions = try AgentPromptRegistry(host.installedTree())
    try sessions.open(session: "s")
    final class Client {}
    let client = Client()
    defer { _fixLifetime(client) }
    let grant = try host.registerOwner(client)
    let first = try sessions.tree(session: "s", role: "first", configuration: .init(startup: []), credential: grant)
    let second = try sessions.tree(session: "s", role: "second", configuration: .init(startup: []))
    let owner = ExecutionOwner(endpoint: "first", incarnation: "one")
    let system = try host.root
    let shell = try host.shell
    await #expect(throws: NodeError.self) {
        try await shell.install(owner: owner, credential: grant, bindings: .init(prompt: second.channelPrompt { _ in }))
    }
    let channel = try await shell.install(
        owner: owner, credential: grant,
        bindings: .init(prompt: first.channelPrompt { _ in }))
    let peer = try host.root.makePromptTree(credential: grant)
    await #expect(throws: NodeError.self) { try await channel.snapshot(peer) }
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await shell.install(owner: owner, credential: grant, bindings: .init(prompt: peer.channelPrompt { _ in }))
    }
    let before = try first.node()
    let manifest = try ActionTreePrompt(view: before).manifest
    let round = try await channel.start(roundID: "mutate")
    await #expect(throws: NodeError.self) { try await system.call(System.load(path: "Vision")) }
    let resolved = try manifest.resolve(System.load(path: "Vision").call)
    let load = try await round.push(resolved)
    #expect(try await load.wait() != .completed)
    #expect(try first.node(at: "Vision").expanded)
    #expect(try !before.node(at: "Vision").expanded)
    #expect(try !second.node(at: "Vision").expanded)
    let write = try await round.push(System.set(key: "note", value: "first"))
    #expect(try await write.wait() == ["operation": "set", "key": "note"])
    for tree in [first, second] {
        let snapshot = try await tree.snapshot()
        #expect(snapshot.markdown.contains(#""note":"first""#))
    }
    try await round.push(System.unload(path: "Vision"))
    #expect(try !first.node(at: "Vision").expanded)
    let invalid = try await round.push(System.load(path: "Missing"))
    await #expect(throws: NodeError.self) { try await invalid.wait() }
    let report = try await round.end().results()
    #expect(report.executions.map(\.path.function) == ["load", "set", "unload", "load"])
    #expect(report.status == .partialFailure)
    #expect(try await system.read(System.States.GlobalState) == ["note": "first"])
    let active = try await channel.start(roundID: "active")
    sessions.close(session: "s")
    try sessions.open(session: "s")
    #expect(throws: PromptTree.HandleError.closed) { try first.docs() }
    let replacement = try sessions.tree(session: "s", role: "first", configuration: .init(startup: []))
    #expect(try await replacement.snapshot().markdown.contains(#""note":"first""#))
    await #expect(throws: PromptTree.HandleError.closed) { try await active.push(System.wait()) }
    try await active.cancel()
    try await host.stop()
}

@Test @MainActor func diagnosticStateReadsSharedSystemValuesForBothRoles() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let registry = try AgentPromptRegistry(host.installedTree())
    try registry.open(session: "shared")
    _ = try await host.root.call(System.set(key: "topic", value: "shared"))
    for role in [AgentID.assistant, .writer] {
        _ = try registry.tree(session: "shared", role: role.rawValue, configuration: .init(startup: []))
        let log = RuntimeLogState()
        let workflow = AgentRuntimeLogWorkflow(log: log)
        workflow.bindActionsStateLog(context: registry, role: role) { "shared" }
        await log.refreshStateVariables()
        let item = try #require(log.stateVariables.first { $0.path == "GlobalState" })
        let json = item.value
        #expect(try JSONDecoder().decode([String: String].self, from: Data(json.utf8)) == ["topic": "shared"])
        await workflow.shutdown()
    }
    try await host.stop()
}

@Test @MainActor func diagnosticStatePreservesJSONAndAttachedImagesOnlyWhileMounted() async throws {
    let counter = ContextReadCounter()
    let facts = ["none": "null", "empty": #""""#, "array": "[]", "object": "{}"]
    var states = facts.map { name, json in
        ReadOnlyAppState<Void>(
            path: .init(domain: "Example", module: "", function: name), doc: name, schema: .string
        ) { _ in .init(facts: Data(json.utf8)) }.bound(to: ())
    }
    let bytes = try [
        compressionFixture(width: 32, height: 16),
        compressionFixture(width: 32, height: 16, noise: true),
    ]
    states.append(
        ReadOnlyAppState<Void>(
            path: .init(domain: "Example", module: "", function: "screenshots"),
            doc: "Captured images", schema: .array(.image)
        ) { _ in
            await counter.record("screenshots")
            let images = bytes.enumerated().map { index, data in
                ContextImage(id: "image_\(index)", width: 32, height: 16, data: data)
            }
            return .init(facts: Data("[1,2]".utf8), images: images)
        }.bound(to: ()))
    states.append(
        ReadOnlyAppState<Void>(
            path: .init(domain: "Example", module: "", function: "broken"), doc: "Broken", schema: .string
        ) { _ in throw NodeError.unavailable }.bound(to: ()))
    let app = try ActionCapabilityNode(
        path: "Example", summary: "Example",
        children: ActionCapabilityNode.modules(for: "Example", actions: [], states: states))
    let root = try ActionCapabilityNode(
        path: "", summary: "System", actions: SystemActionApp.contextCommands, children: [app])
    let registry = try AgentPromptRegistry(fixtureCapabilityTree(ActionCapabilityDirectory(root: root)))
    try registry.open(session: "s")
    let tree = try registry.tree(session: "s", role: AgentID.assistant.rawValue, configuration: .init(startup: []))
    let log = RuntimeLogState()
    let workflow = AgentRuntimeLogWorkflow(log: log)
    workflow.bindActionsStateLog(context: registry, role: .assistant) { "s" }
    try tree.load(path: "Example")
    let revision = tree.revision
    await log.refreshStateVariables()
    #expect(tree.revision == revision)
    for (name, json) in facts {
        #expect(log.stateVariables.first { $0.path == "Example." + name }?.value == json)
    }
    let screenshots = try #require(log.stateVariables.first { $0.path == "Example.screenshots" })
    #expect(screenshots.images == bytes)
    #expect(try JSONDecoder().decode([Int].self, from: Data(screenshots.value.utf8)) == [1, 2])
    #expect(log.stateVariables.first { $0.path == "Example.broken" }?.isFailure == true)
    try tree.unload(path: "Example")
    await log.refreshStateVariables()
    #expect(log.stateVariables.isEmpty)
    #expect(await counter.snapshot() == ["screenshots": 1])
    await workflow.shutdown()
}
