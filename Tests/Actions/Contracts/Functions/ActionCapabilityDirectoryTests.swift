import Foundation
import FunctionContracts
import Testing

/// The fixture uses the production module builder. Reflecting metadata must never read live UI state.
private struct WindowDirectory {
    let resize = ActionDeclaration(
        path: .init(domain: "UI", module: "Window", function: "resize"), doc: "Resize this window.",
        parameters: [.init("width", type: .number, description: "Width in points.", constraints: "Positive")])
    let focus = ActionDeclaration(
        path: .init(domain: "UI", module: "Window", function: "focus"), doc: "Focus a window.")
    let status = ReadOnlyAppState<Void>(
        path: .init(domain: "UI", module: "Window", function: "status"), doc: "Window geometry.",
        schema: .object([.init(name: "width", doc: "Measured width.", type: .number)])
    ) { _ in
        Issue.record("Reflecting a window sampled its live state")
        return .init(facts: Data())
    }
    let notice = ReadOnlyAppState<Void>(
        path: .init(domain: "UI", module: "Toast", function: "visible"), doc: "Current notice.", schema: .string
    ) { _ in .init(facts: Data()) }

    func tree(required: Set<String> = []) throws -> ActionCapabilityNode {
        let modules = try ActionCapabilityNode.modules(
            for: "UI", actions: [resize, focus], states: [status.bound(to: ()), notice.bound(to: ())],
            summaries: ["Window": "Home windows."],
            instructions: [
                "UI.Window": ["en": "Window guide.", "zh-Hans": "窗口指南。"],
                "UI.Window.resize": ["en": "Resize guide."],
            ])
        let ui = try ActionCapabilityNode(
            path: "UI", summary: "Scene controls.", instructions: ["en": "App guide."],
            children: modules, requiredChildren: required)
        return try ActionCapabilityNode(path: "", summary: "Root.", children: [ui])
    }

    func presentation() throws -> Presentation { try Presentation(root: tree()) }
}

/// One explicit caller selection over a directory. Selecting and deselecting paths stands in for the caller's
/// choices; Actions keeps no selection of its own.
private struct Presentation {
    let directory: ActionCapabilityDirectory
    var selection: ActionCapabilitySelection

    init(root: ActionCapabilityNode, selecting paths: [String] = []) throws {
        directory = try ActionCapabilityDirectory(root: root)
        selection = ActionCapabilitySelection(paths)
        _ = try directory.footprint(of: selection)
    }

    mutating func select(_ path: String) throws {
        _ = try directory.footprint(of: path)
        selection = selection.adding([path])
    }

    mutating func deselect(_ path: String) throws {
        _ = try directory.footprint(of: path)
        selection = selection.removing([path])
    }

    func view(
        language: String = "en", translations: [String: ActionTranslation] = [:], globalState: [String: String] = [:]
    ) throws -> ActionCapabilityView {
        try directory.project(selection, language: language, translations: translations, globalState: globalState)
    }

    func markdown(language: String = "en", options: ActionTreePrompt.Options = .init()) throws -> String {
        try directory.markdown(selection, language: language, options: options)
    }

    @MainActor func prompt(maximumBytes: Int = .max) async throws -> ActionTreePrompt {
        try await snapshot(maximumBytes: maximumBytes).prompt
    }

    @MainActor func snapshot(language: String = "en", maximumBytes: Int = .max) async throws
        -> ActionCapabilitySnapshot
    {
        try await directory.snapshot(selection, language: language, maximumBytes: maximumBytes)
    }
}

extension ActionTreePrompt {
    fileprivate var actionPaths: Set<ActionIdentifier> { Set(manifest.actions.map(\.path)) }
}

@Suite struct ActionCapabilityDirectoryTests {
    @Test func overlappingSelectionsMatchIndependentFootprints() throws {
        let directory = try ActionCapabilityDirectory(root: WindowDirectory().tree(required: ["Window"]))
        let paths = ["UI.Window.resize", "UI", "UI.Window", "UI.Toast.visible", "UI.Window.focus"]
        var expected = try directory.footprint(of: "")
        for path in paths { expected.formUnion(try directory.footprint(of: path)) }
        #expect(try directory.footprint(of: ActionCapabilitySelection(paths)) == expected)
        #expect(try directory.isRequiredChild("UI.Window"))
        #expect(try !directory.isRequiredChild("UI"))
        #expect(try !directory.isRequiredChild(""))
        #expect(throws: ActionCapabilityError.unknownNode("UI.Missing")) {
            try directory.isRequiredChild("UI.Missing")
        }
    }

    @Test func loadingFlatAppExposesAllDirectMembersWithoutAnIntermediateModule() throws {
        let read = ActionDeclaration(path: .init(domain: "Notes", module: "", function: "read"), doc: "Read a note.")
        let titles = ReadOnlyAppState<Void>(
            path: .init(domain: "Notes", module: "", function: "titles"), doc: "Note titles.", schema: .array(.string)
        ) { _ in
            Issue.record("Reflecting the flat App sampled State")
            return .init(facts: Data())
        }.bound(to: ())
        let notes = try ActionCapabilityNode(
            path: "Notes", summary: "Read notes.", instructions: ["en": "Check titles before reading."],
            children: ActionCapabilityNode.modules(for: "Notes", actions: [read], states: [titles]))
        let root = try ActionCapabilityNode(path: "", summary: "System", children: [notes])
        var mount = try Presentation(root: root)
        #expect(try mount.markdown().contains("Unexpanded. Actions: 1, States: 1."))
        try mount.select("Notes")
        let prompt = try ActionTreePrompt(view: mount.view())
        #expect(prompt.actionPaths == [read.path] && prompt.states.map(\.declaration.path) == [titles.declaration.path])
        #expect(prompt.markdown.contains("## Notes\n") && !prompt.markdown.contains("### Notes."))
        #expect(prompt.markdown.contains("<Notes.read/>") && prompt.markdown.contains("Check titles before reading."))
        try mount.deselect("Notes.read")
        let remaining = try ActionTreePrompt(view: mount.view())
        #expect(remaining.markdown == prompt.markdown)
        #expect(try mount.view().actionCount == 1 && mount.view().stateCount == 1)
    }

    @Test func workspaceAndFileOperationsHaveIndependentVisibility() throws {
        let open = ActionDeclaration(
            path: .init(domain: "Editor", module: "", function: "openWorkspace"), doc: "Open workspace")
        let read = ActionDeclaration(
            path: .init(domain: "Editor", module: "Files", function: "viewLines"), doc: "Read file")
        let app = try ActionCapabilityNode(
            path: "Editor", summary: "Workspaces",
            children: ActionCapabilityNode.modules(
                for: "Editor", actions: [open, read], states: [], summaries: ["Files": "Workspace files"],
                instructions: ["Editor.Files": ["en": "Read before editing"]]))
        var mount = try Presentation(root: .init(path: "", summary: "System", children: [app]))
        let initial = try mount.markdown()
        try mount.select("Editor")
        let parent = try ActionTreePrompt(view: mount.view())
        #expect(parent.actionPaths == [open.path] && parent.states.isEmpty)
        #expect(parent.markdown.contains("### Editor.Files\n"))
        #expect(parent.markdown.contains("Actions: 1, States: 0."))
        #expect(!parent.markdown.contains("Read before editing"))
        try mount.select("Editor.Files")
        let child = try ActionTreePrompt(view: mount.view())
        #expect(child.actionPaths == [open.path, read.path])
        let view = try mount.view()
        #expect(Set(view.toolContexts().keys) == [open.path.description, read.path.description])
        #expect(Set(view.toolContexts(under: "Editor.Files").keys) == [read.path.description])
        #expect(child.markdown.contains("Read before editing"))
        try mount.deselect("Editor.Files")
        #expect(try mount.markdown() == parent.markdown)
        try mount.select("Editor.Files.viewLines")
        #expect(try ActionTreePrompt(view: mount.view()).actionPaths == [open.path, read.path])
        try mount.deselect("Editor")
        #expect(try ActionTreePrompt(view: mount.view()).actionPaths == [read.path])
        try mount.select("Editor.Files.viewLines")
        #expect(try ActionTreePrompt(view: mount.view()).actionPaths == [read.path])
        try mount.deselect("Editor.Files")
        #expect(try ActionTreePrompt(view: mount.view()).actionPaths == [read.path])
        try mount.deselect("Editor.Files.viewLines")
        #expect(try mount.markdown() == initial)
    }

    @Test func settingsStatesAndBluetoothChildFollowTheSameTreeRules() throws {
        let control = ActionDeclaration(
            path: .init(domain: "Settings", module: "Bluetooth", function: "control"), doc: "Connect peripheral")
        let states = try [
            "Settings.settings", "Settings.Models.inventory", "Settings.speechCheck", "Settings.Bluetooth.connection",
            "Settings.Provider.confirmed",
        ]
        .map { address in
            ReadOnlyAppState<Void>(
                path: try #require(ActionIdentifier(path: address)), doc: "Observation", schema: .string
            ) { _ in
                Issue.record("Directory reflection sampled live State")
                return .init(facts: Data())
            }.bound(to: ())
        }
        let app = try ActionCapabilityNode(
            path: "Settings", summary: "Preferences",
            children: ActionCapabilityNode.modules(
                for: "Settings", actions: [control], states: states, summaries: ["Bluetooth": "Peripheral connections"])
        )
        let root = try ActionCapabilityNode(path: "", summary: "System", children: [app])
        var mount = try Presentation(root: root)
        let initial = try mount.markdown()
        #expect(initial.contains("Actions: 1, States: 5."))
        try mount.select("Settings")
        let parent = try ActionTreePrompt(view: mount.view())
        #expect(parent.actionPaths.isEmpty && parent.states.count == 2)
        #expect(parent.markdown.contains("### Settings.Bluetooth\n"))
        #expect(
            parent.markdown.contains("### Settings.Models\n") && parent.markdown.contains("### Settings.Provider\n"))
        try mount.select("Settings.Models")
        #expect(try mount.markdown().contains("- `Settings.Models.inventory`"))
        #expect(!(try mount.markdown()).contains("- `Settings.Provider.confirmed`"))
        try mount.deselect("Settings.Models")
        #expect(parent.markdown.contains("Actions: 1, States: 1."))
        try mount.select("Settings.Bluetooth")
        let child = try ActionTreePrompt(view: mount.view())
        #expect(child.actionPaths == [control.path] && child.states.count == 3)
        try mount.deselect("Settings.Bluetooth")
        #expect(try mount.markdown() == parent.markdown)
        try mount.deselect("Settings")
        #expect(try mount.markdown() == initial)
        try mount.select("Settings.Bluetooth.connection")
        let exact = try ActionTreePrompt(view: mount.view())
        #expect(exact.actionPaths.isEmpty && exact.states.map(\.declaration.path) == [states[3].declaration.path])
        try mount.deselect("Settings.Bluetooth")
        #expect(try mount.markdown() == exact.markdown)
        try mount.deselect("Settings.Bluetooth.connection")
        #expect(try mount.markdown() == initial)
        var stateOnly = try Presentation(root: root)
        try stateOnly.select("Settings.Bluetooth")
        #expect(try ActionTreePrompt(view: stateOnly.view()).states.count == 1)
        #expect(try stateOnly.markdown().contains("- `Settings.Bluetooth.connection`"))
    }

    @Test func optionalInstructionsSelectLanguageAndFollowTreeVisibility() throws {
        let read = ActionDeclaration(path: .init(domain: "Notes", module: "", function: "read"), doc: "Read")
        let edit = ActionDeclaration(path: .init(domain: "Notes", module: "Files", function: "edit"), doc: "Edit")
        let plain = ActionDeclaration(path: .init(domain: "Plain", module: "", function: "run"), doc: "Run")
        let notes = try ActionCapabilityNode(
            path: "Notes", summary: "Notes", instructions: ["en": "Read before editing.", "zh-Hans": "编辑前先读取。"],
            children: ActionCapabilityNode.modules(
                for: "Notes", actions: [read, edit], states: [],
                instructions: ["Notes.Files": ["en": "Keep the fresh reference."]]))
        let withoutGuide = try ActionCapabilityNode(path: "Plain", summary: "Plain", actions: [plain])
        let whitespaceGuide = try ActionCapabilityNode(
            path: "Blank", summary: "Blank",
            actions: [
                .init(path: .init(domain: "Blank", module: "", function: "run"), doc: "Run")
            ], instructions: ["en": " \n", "zh-Hans": "\n"])
        var mount = try Presentation(
            root: .init(path: "", summary: "System", children: [notes, withoutGuide, whitespaceGuide]))
        try mount.select("Plain")
        try mount.select("Blank")
        #expect(!(try mount.markdown()).contains("**Instructions**"))
        try mount.select("Notes")
        let chinese = try mount.markdown(language: "zh-Hans")
        #expect(chinese.contains("编辑前先读取。") && !chinese.contains("Read before editing."))
        #expect(!chinese.contains("Keep the fresh reference."))
        #expect(try mount.markdown(language: "fr").contains("Read before editing."))
        try mount.select("Notes.Files")
        let child = try mount.markdown(language: "zh-Hans")
        #expect(child.contains("编辑前先读取。") && child.contains("Keep the fresh reference."))
        try mount.deselect("Notes.Files")
        #expect(try mount.markdown(language: "zh-Hans") == chinese)
        var options = ActionTreePrompt.Options()
        options.instructions = false
        #expect(!(try mount.markdown(options: options)).contains("**Instructions**"))
        try mount.deselect("Notes")
        #expect(!(try mount.markdown()).contains("**Instructions**"))
    }

    @Test @MainActor func globalStateUsesTheCommonProjection() async throws {
        let global = ReadOnlyAppState<[String: String]>(
            path: .init(domain: "", module: "", function: "GlobalState"),
            doc: "Caller cache.", schema: .map(.string)
        ) { values in .init(facts: try JSONEncoder().encode(values)) }
        let root = try ActionCapabilityNode(path: "", summary: "System", globalStateProjection: global)
        #expect(throws: ActionCapabilityError.invalidNode("")) {
            try ActionCapabilityNode(
                path: "", summary: "System", states: [global.bound(to: [:])], globalStateProjection: global)
        }
        let mount = try Presentation(root: root)
        let values = ["task": "one", "mood": "two"]
        for (view, expected) in [(try mount.view(), [:]), (try mount.view(globalState: values), values)] {
            #expect(view.stateCount == 1)
            let prompt = try await ActionTreePrompt.sampled(view: view)
            #expect(prompt.markdown.contains("- `GlobalState`") && prompt.markdown.contains("Value:"))
            let facts = try #require(prompt.samples[global.declaration.path]?.facts)
            #expect(try JSONDecoder().decode([String: String].self, from: facts) == expected)
            var options = ActionTreePrompt.Options()
            options.stateValues = false
            let hidden = try ActionTreePrompt(view: view, options: options)
            #expect(hidden.markdown.contains("- `GlobalState`") && !hidden.markdown.contains("Value:"))
        }
    }

    @Test func subtreeCountsIncludeDirectMembersDescendantsAndRootState() throws {
        let fixture = WindowDirectory()
        let wait = ActionDeclaration(path: .init(domain: "", module: "", function: "wait"), doc: "Wait.")
        let global = ReadOnlyAppState<[String: String]>(
            path: .init(domain: "", module: "", function: "GlobalState"), doc: "Caller cache.", schema: .map(.string)
        ) { _ in
            Issue.record("Counting sampled root State")
            return .init(facts: Data())
        }
        let root = try ActionCapabilityNode(
            path: "", summary: "System", actions: [wait], children: fixture.tree().children,
            globalStateProjection: global)
        #expect(root.actionCount == 3 && root.stateCount == 3)
        let restricted = try Presentation(root: root)
        let view = try restricted.view()
        #expect(view.actionCount == 3 && view.stateCount == 3)
        let ui = try #require(view.children.first)
        #expect(ui.children.isEmpty && !ui.expanded)
        #expect(ui.actionCount == 2 && ui.stateCount == 2)
        let prompt = try restricted.markdown()
        #expect(prompt.contains("Unexpanded. Actions: 2, States: 2."))
        #expect(!prompt.contains("focus"))
    }

    @Test func unexpandedCountsStayStableAcrossDeepLoadUnloadAndPresentationOptions() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.presentation()
        let initial = try mount.markdown()
        #expect(initial.contains("Unexpanded. Actions: 2, States: 2."))
        try mount.select("UI.Window.resize")
        let partial = try ActionTreePrompt(view: mount.view())
        #expect(partial.markdown.contains("Unexpanded. Actions: 2, States: 1."))
        #expect(partial.actionPaths == [fixture.resize.path] && partial.states.isEmpty)
        try mount.deselect("UI.Window.resize")
        #expect(try mount.markdown() == initial)
        try mount.select("UI")
        let prompt = try mount.markdown(language: "zh-Hans")
        #expect(prompt.contains("Unexpanded. Actions: 0, States: 1."))
        #expect(prompt.contains("Unexpanded. Actions: 2, States: 1."))
        var options = ActionTreePrompt.Options()
        options.subtreeCounts = false
        #expect(try !mount.markdown(options: options).contains("Actions: "))
        #expect(try mount.view().actionCount == 2 && mount.view().stateCount == 2)
    }

    @Test func buildCreatesStableBranchesAndRejectsAmbiguousPaths() throws {
        let fixture = WindowDirectory()
        let root = try fixture.tree()
        var paths: [String] = []
        root.visit { paths.append($0.path) }
        #expect(
            paths == [
                "", "UI", "UI.Toast", "UI.Toast.visible", "UI.Window", "UI.Window.focus", "UI.Window.resize",
                "UI.Window.status",
            ])
        #expect(throws: ActionCapabilityError.invalidNode("UI.Window")) {
            try ActionCapabilityNode.modules(for: "UI", actions: [fixture.resize, fixture.resize], states: [])
        }
        #expect(throws: ActionCapabilityError.invalidNode("Other")) {
            try ActionCapabilityNode.modules(for: "Other", actions: [fixture.resize], states: [])
        }
        #expect(throws: ActionCapabilityError.invalidNode("UI")) { try fixture.tree(required: ["Absent"]) }
    }

    @Test func exactLeafLoadsAncestorsAndUnloadingReleasesOnlyThatSelection() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.presentation()
        let separate = mount
        func reflect(_ mount: Presentation) throws -> ActionTreePrompt {
            try .init(view: mount.view())
        }
        let initial = try reflect(mount)
        #expect(initial.actionPaths.isEmpty && !initial.markdown.contains("UI.Window"))
        try mount.select("UI")
        let app = try reflect(mount)
        #expect(app.actionPaths.isEmpty && app.markdown.contains("### UI.Window"))
        #expect(!app.markdown.contains("Resize guide."))
        try mount.select("UI.Window.resize")
        try mount.select("UI.Window.resize")
        #expect(try reflect(mount).actionPaths == [fixture.resize.path])
        #expect(try reflect(mount).states.isEmpty)
        try mount.select("UI.Window.status")
        #expect(try reflect(mount).states.map(\.declaration.path) == [fixture.status.declaration.path])
        #expect(try reflect(separate).markdown == initial.markdown)
        try mount.select("UI.Window")
        #expect(try reflect(mount).actionPaths == [fixture.resize.path, fixture.focus.path])
        try mount.deselect("UI.Window.resize")
        #expect(try reflect(mount).actionPaths == [fixture.resize.path, fixture.focus.path])
        try mount.select("UI.Toast")
        try mount.deselect("UI.Window")
        let toast = try reflect(mount)
        #expect(
            toast.actionPaths.isEmpty
                && Set(toast.states.map(\.declaration.path)) == [
                    fixture.notice.declaration.path, fixture.status.declaration.path,
                ])
        #expect(!toast.markdown.contains("Window guide."))
        try mount.deselect("UI")
        try mount.deselect("UI.Toast")
        try mount.deselect("UI.Window.status")
        #expect(try reflect(mount).markdown == initial.markdown)
    }

    @Test func promptNestsGuidesParametersAndStateSchemasAtTheirOwner() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.presentation()
        try mount.select("UI.Window.resize")
        try mount.select("UI.Window.status")
        let result = try ActionTreePrompt(
            view: mount.view(
                language: "zh-Hans",
                translations: [fixture.resize.path.description: .init(description: "调整窗口。")]))
        #expect(result.markdown.contains("# System"))
        #expect(result.markdown.contains("## UI"))
        #expect(result.markdown.contains("### UI.Window"))
        #expect(result.markdown.contains("- `<UI.Window.resize width="))
        #expect(!result.markdown.contains("Type:") && !result.markdown.contains("Required:"))
        #expect(result.markdown.contains("- `width` — Measured width."))
        #expect(!result.markdown.contains("Schema:") && !result.markdown.contains("Access:"))
        #expect(!result.markdown.contains("**Children**"))
        #expect(result.actionPaths == [fixture.resize.path])
        #expect(result.states.map(\.declaration.path) == [fixture.status.declaration.path])
        let view = try mount.view()
        let bytes = try ActionTreePrompt(view: view).markdown.utf8.count
        #expect(try ActionTreePrompt(view: view, maximumBytes: bytes).markdown.utf8.count == bytes)
        #expect(throws: ActionCapabilityError.promptCapacity) {
            try ActionTreePrompt(view: view, maximumBytes: bytes - 1)
        }
    }

    @Test func appRootCanExposeActionsAndDescribeChildrenBeforeTheyAreLoaded() throws {
        let open = ActionDeclaration(
            path: try #require(ActionIdentifier(path: "Web.open")), doc: "",
            parameters: [.init("url"), .init("background", type: .boolean, required: false)],
            resultType: "String", resultDoc: "Window reference")
        let inspect = ActionDeclaration(
            path: try #require(ActionIdentifier(path: "Web.Page.inspect")), doc: "Read page")
        let children = try ActionCapabilityNode.modules(
            for: "Web", actions: [open, inspect], states: [],
            localizedSummaries: ["Web.Page": ["en": "Inspect pages", "zh-Hans": "检查网页"]])
        let web = try ActionCapabilityNode(path: "Web", summary: "Browser", children: children)
        var mount = try Presentation(root: .init(path: "", summary: "System", children: [web]))
        try mount.select("Web")
        let prompt = try ActionTreePrompt(view: mount.view(language: "zh-Hans"))
        #expect(prompt.actionPaths == [open.path])
        #expect(prompt.markdown.contains("### Web.Page"))
        #expect(prompt.markdown.contains(#"- `<Web.open url="…" background="…"/>`"#))
        #expect(prompt.markdown.contains("- `background` — optional — true | false"))
        #expect(!prompt.markdown.contains("- `url`") && !prompt.markdown.contains("boolean"))
        #expect(prompt.markdown.contains("Return value: Window reference"))
        #expect(!prompt.markdown.contains("Read page"))
    }

    @Test @MainActor func requestSamplingReflectsOnlyMountedStateAndPreservesTypedMedia() async throws {
        let path = try #require(ActionIdentifier(path: "Media.selection"))
        let reader = ReadOnlyAppState<Void>(path: path, doc: "Selection", schema: .audio) { _ in
            return .init(
                facts: Data(#"{"id":"clip"}"#.utf8),
                audio: [
                    .init(id: "clip", mimeType: "audio/wav", data: Data([1]))
                ])
        }.bound(to: ())
        let app = try ActionCapabilityNode(path: "Media", summary: "Media", states: [reader])
        var mount = try Presentation(root: .init(path: "", summary: "System", children: [app]))
        let unloaded = try await ActionTreePrompt.sampled(view: mount.view())
        #expect(unloaded.samples.isEmpty)
        try mount.select("Media")
        let prompt = try await ActionTreePrompt.sampled(view: mount.view())
        #expect(
            prompt.markdown.contains(#"Value: {"id":"clip"}"#)
                && prompt.markdown.contains("Audio: Media.selection.audio[0] (clip)"))
        #expect(prompt.samples[path]?.audio.first?.data == Data([1]))
        let media = try #require(prompt.media.first)
        #expect(media.reference == path.description + ".audio[0]")
        guard case .audio(let clip) = media.content else { throw ActionCapabilityError.unknownNode("audio") }
        #expect(clip.data == Data([1]))
        #expect(!prompt.markdown.contains(Data([1]).base64EncodedString()))
        #expect(try await mount.prompt().markdown == prompt.markdown)
    }

    @Test @MainActor func sampledFieldsKeepDocumentationAndMissingKeys() async throws {
        let path = try #require(ActionIdentifier(path: "Media.status"))
        let schema = ActionStateSchema.object([
            .init(name: "id", doc: "", type: .string),
            .init(name: "count", doc: "Current count.", type: .integer),
            .init(name: "next", doc: "", type: .optional(.string)),
        ])
        let reader = ReadOnlyAppState<Void>(path: path, doc: "", schema: schema) { _ in
            .init(facts: Data(#"{"id":"例","count":2}"#.utf8))
        }
        let app = try ActionCapabilityNode(path: "Media", summary: "", states: [reader.bound(to: ())])
        var mount = try Presentation(root: .init(path: "", summary: "", children: [app]))
        try mount.select("Media")
        #expect(try mount.markdown().contains("- `id`"))
        let snapshot = try await mount.snapshot()
        let scope = ActionCapabilitySnapshot.Scope.subtrees(["Media"])
        let text = try snapshot.markdown(scope)
        #expect(!text.contains("- `id`"))
        #expect(text.contains("- `next`") && text.contains("- `count` — Current count."))
        #expect(try snapshot.measure(scope) == text.utf8.count)
    }

    @Test @MainActor func throwingStateRendersItsErrorAndKeepsSiblingMedia() async throws {
        struct PreviewError: LocalizedError {
            var errorDescription: String? { "Cannot read preview" }
        }
        let failedPath = try #require(ActionIdentifier(path: "Media.preview"))
        let healthyPath = try #require(ActionIdentifier(path: "Media.sound"))
        let preview = ReadOnlyAppState<Void>(path: failedPath, doc: "", schema: .image) { _ in
            throw PreviewError()
        }
        let sound = ReadOnlyAppState<Void>(path: healthyPath, doc: "", schema: .audio) { _ in
            .init(facts: Data(#""ready""#.utf8), audio: [.init(id: "clip", mimeType: "audio/wav", data: Data([1]))])
        }
        let app = try ActionCapabilityNode(
            path: "Media", summary: "", states: [preview.bound(to: ()), sound.bound(to: ())])
        var mount = try Presentation(root: .init(path: "", summary: "", children: [app]))
        try mount.select("Media")
        let context = try await mount.prompt()
        let markdown = context.markdown
        #expect(markdown.contains("- `Media.preview`\n  - Value: \"Cannot read preview\""))
        #expect(markdown.contains("- `Media.sound`\n  - Value: \"ready\""))
        #expect(context.media.map(\.reference) == ["Media.sound.audio[0]"])
    }

    @Test @MainActor func cancelledRequestStopsStateSampling() async throws {
        let path = try #require(ActionIdentifier(path: "status"))
        let reader = ReadOnlyAppState<Void>(path: path, doc: "", schema: .string) { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }
        let mount = try Presentation(root: .init(path: "", summary: "", states: [reader.bound(to: ())]))
        let task = Task { try await mount.prompt() }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func markdownOptionsAndUnloadUseTheSameMount() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.presentation()
        let initial = try mount.markdown()
        #expect(initial.contains("## UI\n"))
        #expect(!initial.contains("### UI.Window"))
        try mount.select("UI.Window")
        var options = ActionTreePrompt.Options()
        options.stateSchema = true
        options.stateAccess = true
        options.invocations = false
        options.stateFieldDescriptions = false
        let expanded = try mount.markdown(options: options)
        #expect(expanded.contains("Schema:") && expanded.contains("Access: Read-only"))
        #expect(!expanded.contains("<UI.Window.resize"))
        #expect(expanded.contains("- Fields:") && expanded.contains("- `width`"))
        try mount.deselect("UI.Window")
        #expect(try mount.markdown() == initial)
    }

    @Test func nestedStateAndActionShareOneDirectory() throws {
        let id = try #require(ActionIdentifier(path: "Album.Playback.position"))
        let action = ActionDeclaration(
            path: try #require(ActionIdentifier(path: "Album.Playback.pause")), doc: "Pause playback.")
        let state = ReadOnlyAppState<Void>(path: id, doc: "Playback position.", schema: .number) { _ in
            Issue.record("Mounting a State sampled its reader")
            return .init(facts: Data())
        }.bound(to: ())
        let modules = try ActionCapabilityNode.modules(for: "Album", actions: [action], states: [state])
        let app = try ActionCapabilityNode(path: "Album", summary: "Album", children: modules)
        let root = try ActionCapabilityNode(path: "", summary: "System", children: [app])
        var mount = try Presentation(root: root)
        try mount.select(id.description)
        let prompt = try ActionTreePrompt(view: mount.view())
        #expect(prompt.states.map(\.declaration.path) == [id] && prompt.actionPaths.isEmpty)
        try mount.select("Album.Playback")
        try mount.deselect(id.description)
        let remaining = try ActionTreePrompt(view: mount.view())
        #expect(remaining.states.map(\.declaration.path) == [id] && remaining.actionPaths == [action.path])
        #expect(throws: ActionCapabilityError.invalidNode("Album.Playback")) {
            try ActionCapabilityNode.modules(for: "Album", actions: [.init(path: id, doc: "Conflict")], states: [state])
        }
    }

    @Test func unavailablePathsCannotExposeSiblingsOrMutateTheMount() throws {
        let fixture = WindowDirectory()
        var mount = try Presentation(root: fixture.tree())
        try mount.select("UI.Window")
        let before = try ActionTreePrompt(view: mount.view())
        #expect(
            before.markdown.contains("focus")
                && before.states.map(\.declaration.path) == [fixture.status.declaration.path]
        )
        for path in ["UI.missing", "UI..Window", ".UI", "UI."] {
            #expect(throws: ActionCapabilityError.unknownNode(path)) { try mount.select(path) }
            #expect(throws: ActionCapabilityError.unknownNode(path)) { try mount.deselect(path) }
        }
        #expect(try ActionTreePrompt(view: mount.view()).markdown == before.markdown)
    }

}

private actor ContextReadCounter {
    private var reads: [String: Int] = [:]
    func record(_ path: String) {
        reads[path, default: 0] += 1
    }
    func snapshot() -> [String: Int] { reads }
}

@Test @MainActor func finalContextHidesReflectionAndPairsTextWithOriginalMedia() async throws {
    let counter = ContextReadCounter()
    let photoPath = try #require(ActionIdentifier(path: "Gallery.current"))
    let otherPath = try #require(ActionIdentifier(path: "Notes.current"))
    let captionPath = try #require(ActionIdentifier(path: "Gallery.caption"))
    func reader(_ path: ActionIdentifier, includeAudio: Bool) -> BoundAppState {
        ReadOnlyAppState<Void>(path: path, doc: "Current view", schema: .image) { _ in
            await counter.record(path.description)
            return .init(
                facts: Data("{\"title\":\"Example\"}".utf8),
                images: [
                    .init(id: "same-id", width: 1, height: 1, data: Data([7]), description: "Photo description")
                ],
                audio: includeAudio
                    ? [
                        .init(
                            id: "same-id", mimeType: "audio/wav", data: Data([8]),
                            description: "Voice description")
                    ] : [])
        }.bound(to: ())
    }
    let caption = ReadOnlyAppState<Void>(path: captionPath, doc: "Title", schema: .string) { _ in
        await counter.record(captionPath.description)
        return try ActionStateProjection.snapshot("Caption")
    }.bound(to: ())
    let gallery = try ActionCapabilityNode(
        path: "Gallery", summary: "Photos",
        states: [reader(photoPath, includeAudio: true), caption])
    let notes = try ActionCapabilityNode(
        path: "Notes", summary: "Notes", states: [reader(otherPath, includeAudio: false)])
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [gallery, notes])
    var mount = try Presentation(root: root)
    try mount.select("Gallery")
    try mount.select("Notes")
    let tree = try await mount.prompt()
    #expect(tree.markdown.contains("Value: \"Caption\""))
    #expect(tree.markdown.contains("Gallery.current.image[0]"))
    #expect(tree.media.count == 3)
    #expect(Set(tree.media.map(\.reference)).count == 3)
    for item in tree.media {
        #expect(tree.markdown.contains(item.reference))
        #expect(item.description.contains("Current view"))
        switch item.content {
        case .image(let image):
            #expect(image.data == Data([7]))
            #expect(item.description.contains("Photo description"))
        case .audio(let audio):
            #expect(audio.data == Data([8]))
            #expect(item.description.contains("Voice description"))
        }
    }
    #expect(
        await counter.snapshot() == [photoPath.description: 1, otherPath.description: 1, captionPath.description: 1])
    var unloaded = mount
    try unloaded.deselect("Gallery")
    try unloaded.deselect("Notes")
    let empty = try await unloaded.prompt()
    let sample = try await unloaded.directory.readState(path: photoPath.description)
    #expect(sample.images.first?.data == Data([7]) && sample.audio.first?.data == Data([8]))
    #expect(try await unloaded.prompt().media.isEmpty)
    #expect(empty.media.isEmpty)
    #expect(!empty.markdown.contains("Photo description"))
    let another = try Presentation(root: root, selecting: ["Gallery", "Notes"])
    let shared = try await another.prompt()
    #expect(shared.media.map(\.reference) == tree.media.map(\.reference))
}

@Test @MainActor func defaultContextPreservesLargeStateAndExplicitUTF8BudgetStillApplies() async throws {
    let value = String(repeating: "相册", count: 4_000)
    let state = ReadOnlyAppState<Void>(
        path: .init(domain: "Album", module: "", function: "caption"), doc: "Caption", schema: .string
    ) { _ in try ActionStateProjection.snapshot(value) }.bound(to: ())
    let app = try ActionCapabilityNode(path: "Album", summary: "Photos", states: [state])
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [app])
    var mount = try Presentation(root: root)
    try mount.select("Album")
    let markdown = try await mount.prompt().markdown
    #expect(markdown.contains(value))
    #expect(try await mount.prompt(maximumBytes: markdown.utf8.count).markdown == markdown)
    await #expect(throws: ActionCapabilityError.promptCapacity) {
        try await mount.prompt(maximumBytes: markdown.utf8.count - 1)
    }
}

@Test @MainActor func snapshotQueriesUseOneSampleAndOneVisibilityModel() async throws {
    let reads = ContextReadCounter()
    func state(_ path: String) throws -> BoundAppState {
        let id = try #require(ActionIdentifier(path: path))
        return ReadOnlyAppState<Void>(path: id, doc: "Description", schema: .string) { _ in
            await reads.record(path)
            return .init(
                facts: Data(#""多字节""#.utf8), images: [.init(id: "pic", width: 1, height: 1, data: Data([0]))])
        }.bound(to: ())
    }
    let a = try ActionCapabilityNode(
        path: "A", summary: "Parent", instructions: ["en": "Parent procedure"],
        children: ActionCapabilityNode.modules(
            for: "A",
            actions: [
                .init(
                    path: try #require(ActionIdentifier(path: "A.B.lookup")), doc: "Look up a name",
                    parameters: [.init("limit", type: .integer, required: false, values: ["1", "2"]), .init("query")])
            ],
            states: [state("A.title"), state("A.B.name")],
            localizedSummaries: ["A.B": ["zh-Hans": "子节点"]]))
    let c = try ActionCapabilityNode(
        path: "C", summary: "Other",
        children: [
            .init(path: "C.Hidden", summary: "Hidden")
        ])
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [a, c])
    let directory = try ActionCapabilityDirectory(root: root)
    let localized = try await directory.snapshot(.init(["A.B"]), language: "zh-Hans")
    let other = try await directory.snapshot(.init())
    #expect(try localized.markdown(.subtrees(["A.B"])).contains("子节点"))
    #expect(throws: ActionCapabilityError.unknownNode("A.B")) { try other.markdown(.subtrees(["A.B"])) }
    var tree = try Presentation(root: root)
    try tree.select("A")
    try tree.select("A.B")
    let snapshot = try await tree.snapshot(language: "zh-Hans")
    try tree.deselect("A")
    let counts = await reads.snapshot()
    let tools = snapshot.view.toolContexts()
    let tool = try #require(tools["A.B.lookup"])
    #expect(Set(tools.keys) == Set(snapshot.view.declarations.map { $0.path.description }))
    for path in ["", "A", "A.B", "A.B.lookup"] {
        #expect(Set(snapshot.view.toolContexts(under: path).keys) == [tool.path.description])
    }
    for path in ["A.B.look", "A.B.name", "C", "Unknown"] {
        #expect(snapshot.view.toolContexts(under: path).isEmpty)
    }
    #expect(other.view.toolContexts(under: "A").isEmpty)
    #expect(snapshot.prompt.actionPaths == [tool.path])
    #expect(snapshot.markdown.contains(tool.description))
    #expect(tool.parameters.required == ["query"])
    let limit = try #require(tool.parameters.properties["limit"])
    #expect(limit.accepts(.integer(1)) && limit.accepts(.string("2")) && !limit.accepts(.integer(3)))
    #expect(snapshot.view.instructions(under: "A") == ["Parent procedure"])
    #expect(snapshot.view.instructions(under: "A.B").isEmpty)
    let stateID = try #require(ActionIdentifier(path: "A.B.name"))
    #expect(snapshot.prompt.samples[stateID]?.images.first?.id == "pic")
    let child = try snapshot.markdown(.subtrees(["A.B"]))
    #expect(child.contains("子节点") && child.contains("多字节") && child.contains("A.B.name.image[0]"))
    #expect(!child.contains("Parent procedure"))
    let parent = try snapshot.markdown(.subtrees(["A"]))
    #expect(try snapshot.markdown(.subtrees(["A.B", "A", "A.B"])) == parent)
    let collapsed = try snapshot.markdown(.subtrees(["C"]))
    #expect(collapsed.contains("Unexpanded.") && !collapsed.contains("Hidden"))
    #expect(try snapshot.markdown(.subtrees(["C", "A.B"])) == child + "\n" + collapsed)
    #expect(try snapshot.markdown(.subtrees([])).isEmpty)
    #expect(throws: ActionCapabilityError.unknownNode("C.Hidden")) {
        try snapshot.markdown(.subtrees(["C.Hidden"]))
    }
    let reduced = ActionCapabilitySnapshot.Scope.selection(snapshot.selection.removing(["A"]))
    let remaining = try snapshot.markdown(reduced)
    #expect(!remaining.contains("Parent procedure") && !remaining.contains("A.title"))
    #expect(remaining.contains(child) && remaining.contains("## A\n\nParent\nUnexpanded."))
    for scope: ActionCapabilitySnapshot.Scope in [
        .all, .subtrees(["C", "A.B"]), .subtrees(["A.title"]), reduced, .selection(.init()),
    ] {
        #expect(try snapshot.measure(scope) == snapshot.markdown(scope).utf8.count)
    }
    #expect(try snapshot.markdown(.subtrees([""])) == snapshot.markdown)
    #expect(try snapshot.markdown(.selection(snapshot.selection)) == snapshot.markdown)
    try tree.deselect("A.B")
    #expect(try snapshot.markdown(.selection(.init())) == tree.markdown(language: "zh-Hans"))
    #expect(await reads.snapshot() == counts)
}

@Test func manifestListsPresentedDeclarationsWithTheirRenderedBytes() throws {
    let fixture = WindowDirectory()
    var mount = try fixture.presentation()
    try mount.select("UI.Window.resize")
    try mount.select("UI.Toast")
    let prompt = try ActionTreePrompt(view: mount.view())
    let manifest = prompt.manifest
    #expect(manifest.actions.map(\.path) == [fixture.resize.path])
    #expect(manifest.action(at: fixture.resize.path)?.node == "UI.Window")
    #expect(manifest.action(at: fixture.focus.path) == nil)
    #expect(manifest.states.map(\.path) == [fixture.notice.declaration.path])
    #expect(manifest.nodes.map(\.path).sorted() == ["", "UI", "UI.Toast", "UI.Window"])
    #expect(manifest.nodes.first { $0.path == "UI.Window" }?.expanded == false)
    let sectionBytes = manifest.nodes.reduce(0) { $0 + $1.utf8Bytes }
    #expect(sectionBytes == prompt.utf8Bytes && prompt.utf8Bytes == prompt.markdown.utf8.count)
    let resize = try #require(manifest.action(at: fixture.resize.path))
    let signature = try #require(
        prompt.markdown.components(separatedBy: "\n").first { $0.contains("<UI.Window.resize") })
    #expect(resize.utf8Bytes > signature.utf8.count)
}

@Test func manifestVerifiesInstalledCallsIndependentlyOfPresentedInventory() throws {
    let path = try #require(ActionIdentifier(path: "Media.play"))
    let play = ActionDeclaration(
        path: path, doc: "Play.",
        parameters: [
            .init("id"), .init("volume", type: .number, required: false),
            .init("loop", type: .boolean, required: false), .init("mode", required: false, values: ["once", "repeat"]),
        ], tagForm: .both)
    let stop = ActionDeclaration(path: try #require(ActionIdentifier(path: "Media.stop")), doc: "Stop.")
    let hidden = ActionDeclaration(path: try #require(ActionIdentifier(path: "Media.Admin.reset")), doc: "Reset.")
    let media = try ActionCapabilityNode(
        path: "Media", summary: "Media",
        children: ActionCapabilityNode.modules(for: "Media", actions: [play, stop, hidden], states: []))
    let directory = try ActionCapabilityDirectory(root: .init(path: "", summary: "System", children: [media]))
    let manifest = try ActionTreePrompt(view: directory.project(.init(["Media"]))).manifest
    func request(_ action: ActionDeclaration, _ arguments: [String: String]) -> FunctionRequest {
        FunctionRequest(actionPath: action.path, parameters: arguments)
    }
    try manifest.verify(request(play, ["id": "a", "volume": "0.5", "loop": "true", "mode": "once"]))
    #expect(manifest.action(at: hidden.path) == nil)
    let resolved = try manifest.resolve(request(hidden, [:]))
    #expect(try directory.action(resolved.member).path == hidden.path)
    #expect(resolved.request.actionPath == hidden.path)
    try manifest.verify(request(play, ["id": "a"]), scope: .start)
    try manifest.verify(request(play, [:]), scope: .end)
    try manifest.verify(
        FunctionRequest(actionPath: path, scalarArguments: ["id": .string("a"), "volume": .integer(1)]))
    let failures: [(FunctionRequest, CallScope?, ActionCallManifest.VerificationError)] = [
        (
            .init(actionPath: .init(domain: "Media", module: "", function: "missing"), parameters: [:]), nil,
            .unknownAction("Media.missing")
        ),
        (request(hidden, ["extra": "1"]), nil, .unexpectedArgument("extra")),
        (request(stop, [:]), .start, .unsupportedScope("Media.stop")),
        (request(play, ["id": "a"]), .end, .unexpectedArgument("id")),
        (request(play, [:]), nil, .missingArgument("id")),
        (request(play, ["id": "a", "speed": "2"]), nil, .unexpectedArgument("speed")),
        (request(play, ["id": "a", "volume": "loud"]), nil, .invalidArgument("volume")),
        (request(play, ["id": "a", "loop": "yes"]), nil, .invalidArgument("loop")),
        (request(play, ["id": "a", "mode": "shuffle"]), nil, .invalidArgument("mode")),
    ]
    for (call, scope, error) in failures {
        #expect(throws: error) { try manifest.verify(call, scope: scope) }
    }
}
