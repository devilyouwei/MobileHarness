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
        try view(globalState: [:]).declarations.map(\.path).filter { !$0.domain.isEmpty }
    }

    fileprivate func statePaths() throws -> Set<ActionIdentifier> {
        Set(try ActionTreePrompt(view: view(globalState: [:])).states.map(\.declaration.path))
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
    let snapshot = try selection.view(globalState: [:])

    try selection.load("UI.Window.status")
    let app = try #require(try selection.view(globalState: [:]).children.first)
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
    #expect(try selection.view(globalState: [:]).children.first { $0.path == "A" }?.expanded == true)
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

@Test @MainActor func failedContextCommandsLeaveSelectionAndGlobalStateUnchanged() async throws {
    let fixture = WindowDirectory()
    let root = try ActionCapabilityNode(
        path: "", summary: "Root.", actions: SystemActionApp.contextCommands,
        children: fixture.directory().root.children, globalStateProjection: SystemActionApp.globalStateProjection)
    let sessions = try AgentPromptRegistry(fixtureCapabilityTree(ActionCapabilityDirectory(root: root)))
    try sessions.open(session: "s")
    let configuration = PromptTree.Configuration(startup: [])
    struct Rejected: Error {}
    func globalState() async throws -> [String: String] {
        let snapshot = try await sessions.existing("s", "r").snapshot()
        let facts = try #require(snapshot.prompt.samples[SystemActionApp.globalStateProjection.declaration.path]?.facts)
        return try JSONDecoder().decode([String: String].self, from: facts)
    }
    let set = SystemActions.setDeclaration.path
    let tree = try sessions.tree(session: "s", role: "r", configuration: configuration)
    let receipt = try tree.apply(
        .init(actionPath: set, parameters: ["key": "task", "value": "one"]))
    #expect(receipt == .value(#"{"key":"task","operation":"set"}"#))
    #expect(throws: Rejected.self) {
        try tree.apply(
            .init(actionPath: SystemActions.loadDeclaration.path, parameters: ["path": "UI.Window"]),
            validate: { _ in throw Rejected() })
    }
    #expect(throws: Rejected.self) {
        try tree.apply(
            .init(actionPath: set, parameters: ["key": "task", "value": "two"]),
            validate: { _ in throw Rejected() })
    }
    #expect(throws: ActionArguments.ValidationError.invalidValue("key")) {
        try tree.apply(
            .init(actionPath: set, parameters: ["key": "", "value": "x"]))
    }
    for index in 0..<31 {
        _ = try tree.apply(
            .init(actionPath: set, parameters: ["key": "k\(index)", "value": "v"]))
    }
    #expect(throws: PromptTree.GlobalStateError.capacityExceeded) {
        try tree.apply(
            .init(actionPath: set, parameters: ["key": "overflow", "value": "v"]))
    }
    let values = try await globalState()
    #expect(values.count == 32 && values["task"] == "one")
    #expect(
        try ActionTreePrompt(view: sessions.existing("s", "r").node()).states.map { $0.declaration.path.description }
            == ["GlobalState"])
    _ = try sessions.tree(session: "s", role: "other", configuration: configuration)
    let other = try await sessions.existing("s", "other").snapshot()
    #expect(other.prompt.samples[SystemActionApp.globalStateProjection.declaration.path]?.facts == Data("{}".utf8))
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
    let (_, retained) = try await publish("first")
    #expect(retained.action(at: fixture.resize.path) == nil)
    #expect(retained.nodes.contains { $0.path == "UI" && !$0.expanded })

    for _ in 1...6 { _ = try await publish("second") }
    let (stale, staleManifest) = try await publish("second")
    sessions.close(session: "second")
    try sessions.open(session: "second")
    try sessions.tree(session: "second", role: "r", configuration: configuration).load(path: "UI.Window")
    #expect(!sessions.recordUse(of: try call(resize, ["width": "1"]), manifest: staleManifest, publication: stale))

    for _ in 1...6 { _ = try await publish("second") }
    let (live, liveManifest) = try await publish("second")
    #expect(sessions.recordUse(of: try call(resize, ["width": "1"]), manifest: liveManifest, publication: live))
    #expect(sessions.recordUse(of: try call("UI.Window.focus"), manifest: liveManifest, publication: live))
    let (_, kept) = try await publish("second")
    #expect(kept.action(at: fixture.resize.path) != nil)
}

/// Replay identical requests with fixed State values. Only explicit loads can reintroduce an evicted path.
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
    await #expect(throws: PromptTree.SessionError.missing) {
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
    #expect(throws: PromptTree.SessionError.closed) {
        try first.load(path: "UI.Window")
    }
}

@Test(.actionCatalog) @MainActor func promptTreeTracksOnlyItsLiveRoleProjection() async throws {
    let host = ActionsContainer()
    try host.configure(BehaviorAssembly(capabilityModules: [host.vision.app], rootFunctions: SystemActionApp.functions))
    try host.configureExecution(resources: [])
    try host.start()
    let sessions = try AgentPromptRegistry(host.installedTree())
    try sessions.open(session: "s")
    let first = try sessions.tree(session: "s", role: "first", configuration: .init(startup: []))
    let second = try sessions.tree(session: "s", role: "second", configuration: .init(startup: []))
    let owner = ExecutionOwner(endpoint: "first", incarnation: "one", sessionID: "s")
    let system = try host.root
    let shell = try host.shell
    await #expect(throws: ActionExecutionError.invalidInvocation) {
        try await shell.register(owner: owner, dependencies: .init(agent: second))
    }
    let channel = try await shell.register(owner: owner, dependencies: .init(agent: first))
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
    try await round.push(System.set(key: "note", value: "first"))
    #expect(try first.globalState == ["note": "first"])
    #expect(try second.globalState.isEmpty)
    try await round.push(System.unload(path: "Vision"))
    #expect(try !first.node(at: "Vision").expanded)
    let invalid = try await round.push(System.load(path: "Missing"))
    await #expect(throws: NodeError.self) { try await invalid.wait() }
    let report = try await round.end().results()
    #expect(report.executions.map(\.path.function) == ["load", "set", "unload", "load"])
    #expect(report.status == .partialFailure)
    #expect(try first.globalState == ["note": "first"])
    let active = try await channel.start(roundID: "active")
    sessions.close(session: "s")
    try sessions.open(session: "s")
    #expect(throws: PromptTree.SessionError.closed) { try first.docs() }
    await #expect(throws: PromptTree.SessionError.closed) { try await active.push(System.wait()) }
    try await active.cancel()
    try await host.stop()
}

@Test @MainActor func diagnosticStateUsesOnlyTheBoundRolePrompt() async throws {
    let root = try ActionCapabilityNode(
        path: "", summary: "System", actions: SystemActionApp.contextCommands,
        globalStateProjection: SystemActionApp.globalStateProjection)
    let registry = try AgentPromptRegistry(fixtureCapabilityTree(ActionCapabilityDirectory(root: root)))
    try registry.open(session: "shared")
    for role in [AgentID.assistant, .writer] {
        let tree = try registry.tree(session: "shared", role: role.rawValue, configuration: .init(startup: []))
        try tree.set(role.rawValue, for: "owner")
    }
    for role in [AgentID.assistant, .writer] {
        let log = RuntimeLogState()
        let workflow = AgentRuntimeLogWorkflow(log: log)
        workflow.bindActionsStateLog(context: registry, role: role) { "shared" }
        await log.refreshStateVariables()
        let item = try #require(log.stateVariables.first { $0.path == "GlobalState" })
        let json = try #require(item.value)
        #expect(try JSONDecoder().decode([String: String].self, from: Data(json.utf8)) == ["owner": role.rawValue])
        await workflow.shutdown()
    }
}
