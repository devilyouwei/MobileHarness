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

    func tree(required: Set<String> = [], startup: Set<String> = []) throws -> ActionCapabilityNode {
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
        return try ActionCapabilityNode(path: "", summary: "Root.", children: [ui], startupPaths: startup)
    }

    func mount(startup: [String] = []) throws -> ActionCapabilityMount {
        try ActionCapabilityMount(
            root: tree(), startup: startup)
    }
}

@Suite struct ActionCapabilityTreeTests {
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
        var mount = try ActionCapabilityMount(root: root)
        #expect(try mount.toMarkdown().contains("<load path=\"Notes\"/>` to load. Actions: 1, States: 1."))
        try mount.load("Notes")
        let prompt = try ActionCapabilityPrompt(view: mount.view())
        #expect(prompt.actions == [read.path] && prompt.states.map(\.declaration.path) == [titles.declaration.path])
        #expect(prompt.text.contains("## Notes\n") && !prompt.text.contains("### Notes."))
        #expect(prompt.text.contains("<Notes.read/>") && prompt.text.contains("Check titles before reading."))
        try mount.unload("Notes.read")
        let remaining = try ActionCapabilityPrompt(view: mount.view())
        #expect(remaining.actions.isEmpty && remaining.states.count == 1)
        #expect(mount.view().actionCount == 1 && mount.view().stateCount == 1)
    }

    @Test func workspaceAndFileOperationsHaveIndependentVisibility() throws {
        let open = ActionDeclaration(
            path: .init(domain: "Artifacts", module: "", function: "open"), doc: "Open workspace")
        let read = ActionDeclaration(
            path: .init(domain: "Artifacts", module: "Files", function: "read"), doc: "Read file")
        let app = try ActionCapabilityNode(
            path: "Artifacts", summary: "Workspaces",
            children: ActionCapabilityNode.modules(
                for: "Artifacts", actions: [open, read], states: [], summaries: ["Files": "Workspace files"],
                instructions: ["Artifacts.Files": ["en": "Read before editing"]]))
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [app]))
        let initial = try mount.toMarkdown()
        try mount.load("Artifacts")
        let parent = try ActionCapabilityPrompt(view: mount.view())
        #expect(parent.actions == [open.path] && parent.states.isEmpty)
        #expect(parent.text.contains("### Artifacts.Files\n"))
        #expect(parent.text.contains("Actions: 1, States: 0."))
        #expect(!parent.text.contains("Read before editing"))
        try mount.load("Artifacts.Files")
        let child = try ActionCapabilityPrompt(view: mount.view())
        #expect(child.actions == [open.path, read.path])
        #expect(child.text.contains("Read before editing"))
        try mount.unload("Artifacts.Files")
        #expect(try mount.toMarkdown() == parent.text)
        try mount.load("Artifacts.Files.read")
        #expect(try ActionCapabilityPrompt(view: mount.view()).actions == [open.path, read.path])
        try mount.unload("Artifacts")
        #expect(try mount.toMarkdown() == initial)
        try mount.load("Artifacts.Files.read")
        #expect(try ActionCapabilityPrompt(view: mount.view()).actions == [read.path])
        try mount.unload("Artifacts.Files")
        #expect(try mount.toMarkdown() == initial)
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
        var mount = try ActionCapabilityMount(root: root)
        let initial = try mount.toMarkdown()
        #expect(initial.contains("Actions: 1, States: 5."))
        try mount.load("Settings")
        let parent = try ActionCapabilityPrompt(view: mount.view())
        #expect(parent.actions.isEmpty && parent.states.count == 2)
        #expect(parent.text.contains("### Settings.Bluetooth\n"))
        #expect(parent.text.contains("### Settings.Models\n") && parent.text.contains("### Settings.Provider\n"))
        try mount.load("Settings.Models")
        #expect(try mount.toMarkdown().contains("- `Settings.Models.inventory`"))
        #expect(!(try mount.toMarkdown()).contains("- `Settings.Provider.confirmed`"))
        try mount.unload("Settings.Models")
        #expect(parent.text.contains("Actions: 1, States: 1."))
        try mount.load("Settings.Bluetooth")
        let child = try ActionCapabilityPrompt(view: mount.view())
        #expect(child.actions == [control.path] && child.states.count == 3)
        try mount.unload("Settings.Bluetooth")
        #expect(try mount.toMarkdown() == parent.text)
        try mount.unload("Settings")
        #expect(try mount.toMarkdown() == initial)
        try mount.load("Settings.Bluetooth.connection")
        let exact = try ActionCapabilityPrompt(view: mount.view())
        #expect(exact.actions.isEmpty && exact.states.map(\.declaration.path) == [states[3].declaration.path])
        try mount.unload("Settings.Bluetooth")
        #expect(try mount.toMarkdown() == initial)
        var stateOnly = try ActionCapabilityMount(root: root)
        try stateOnly.load("Settings.Bluetooth")
        #expect(try ActionCapabilityPrompt(view: stateOnly.view()).states.count == 1)
        #expect(try stateOnly.toMarkdown().contains("- `Settings.Bluetooth.connection`"))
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
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [notes, withoutGuide, whitespaceGuide]))
        try mount.load("Plain")
        try mount.load("Blank")
        #expect(!(try mount.toMarkdown()).contains("**Instructions**"))
        try mount.load("Notes")
        let chinese = try mount.toMarkdown(language: "zh-Hans")
        #expect(chinese.contains("编辑前先读取。") && !chinese.contains("Read before editing."))
        #expect(!chinese.contains("Keep the fresh reference."))
        #expect(try mount.toMarkdown(language: "fr").contains("Read before editing."))
        try mount.load("Notes.Files")
        let child = try mount.toMarkdown(language: "zh-Hans")
        #expect(child.contains("编辑前先读取。") && child.contains("Keep the fresh reference."))
        try mount.unload("Notes.Files")
        #expect(try mount.toMarkdown(language: "zh-Hans") == chinese)
        var options = ActionCapabilityPrompt.Options()
        options.instructions = false
        #expect(!(try mount.toMarkdown(options: options)).contains("**Instructions**"))
        try mount.unload("Notes")
        #expect(!(try mount.toMarkdown()).contains("**Instructions**"))
    }

    @Test @MainActor func sessionDictionaryUsesTheCommonStateProjection() async throws {
        let global = ReadOnlyAppState<[String: String]>(
            path: .init(domain: "", module: "", function: "GlobalState"),
            doc: "Caller cache.", schema: .map(.string)
        ) { values in .init(facts: try JSONEncoder().encode(values)) }
        let root = try ActionCapabilityNode(path: "", summary: "System", sessionState: global)
        var mount = try ActionCapabilityMount(root: root)
        let empty = mount.view()
        try mount.setGlobalValue("one", for: "task")
        try mount.setGlobalValue("two", for: "mood")
        for (view, expected) in [(empty, [:]), (mount.view(), ["task": "one", "mood": "two"])] {
            #expect(view.stateCount == 1)
            let prompt = try await ActionCapabilityPrompt.sampled(view: view)
            #expect(prompt.text.contains("- `GlobalState`") && prompt.text.contains("Value:"))
            let facts = try #require(prompt.samples[global.declaration.path]?.facts)
            #expect(try JSONDecoder().decode([String: String].self, from: facts) == expected)
            var options = ActionCapabilityPrompt.Options()
            options.stateValues = false
            let hidden = try ActionCapabilityPrompt(view: view, options: options)
            #expect(hidden.text.contains("- `GlobalState`") && !hidden.text.contains("Value:"))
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
            path: "", summary: "System", actions: [wait], children: fixture.tree().children, sessionState: global)
        #expect(root.actionCount == 3 && root.stateCount == 3)
        let restricted = try ActionCapabilityMount(root: root)
        let view = restricted.view()
        #expect(view.actionCount == 3 && view.stateCount == 3)
        let ui = try #require(view.children.first)
        #expect(ui.children.isEmpty && !ui.expanded)
        #expect(ui.actionCount == 2 && ui.stateCount == 2)
        let prompt = try restricted.toMarkdown()
        #expect(prompt.contains("Unexpanded. Call `<load path=\"UI\"/>` to load. Actions: 2, States: 2."))
        #expect(!prompt.contains("focus"))
    }

    @Test func unexpandedCountsStayStableAcrossDeepLoadUnloadAndPresentationOptions() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        let initial = try mount.toMarkdown()
        #expect(initial.contains("<load path=\"UI\"/>` to load. Actions: 2, States: 2."))
        try mount.load("UI.Window.resize")
        let partial = try ActionCapabilityPrompt(view: mount.view())
        #expect(partial.text.contains("<load path=\"UI.Window\"/>` to load. Actions: 2, States: 1."))
        #expect(partial.actions == [fixture.resize.path] && partial.states.isEmpty)
        try mount.unload("UI.Window.resize")
        #expect(try mount.toMarkdown() == initial)
        try mount.load("UI")
        let prompt = try mount.toMarkdown(language: "zh-Hans")
        #expect(prompt.contains("<load path=\"UI.Toast\"/>` to load. Actions: 0, States: 1."))
        #expect(prompt.contains("<load path=\"UI.Window\"/>` to load. Actions: 2, States: 1."))
        var options = ActionCapabilityPrompt.Options()
        options.subtreeCounts = false
        #expect(try !mount.toMarkdown(options: options).contains("Actions: "))
        #expect(mount.view().actionCount == 2 && mount.view().stateCount == 2)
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
        #expect(throws: CapabilityTreeError.invalidNode("UI.Window")) {
            try ActionCapabilityNode.modules(for: "UI", actions: [fixture.resize, fixture.resize], states: [])
        }
        #expect(throws: CapabilityTreeError.invalidNode("Other")) {
            try ActionCapabilityNode.modules(for: "Other", actions: [fixture.resize], states: [])
        }
        #expect(throws: CapabilityTreeError.invalidNode("UI")) { try fixture.tree(required: ["Absent"]) }
    }

    @Test func exactLeafLoadsAncestorsAndUnloadingRemovesOnlyThatSubtree() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        let separate = mount
        func reflect(_ mount: ActionCapabilityMount) throws -> ActionCapabilityPrompt {
            try .init(view: mount.view())
        }
        let initial = try reflect(mount)
        #expect(initial.actions.isEmpty && !initial.text.contains("UI.Window"))
        try mount.load("UI")
        let app = try reflect(mount)
        #expect(app.actions.isEmpty && app.text.contains("### UI.Window"))
        #expect(!app.text.contains("Resize guide."))
        try mount.load("UI.Window.resize")
        try mount.load("UI.Window.resize")
        #expect(try reflect(mount).actions == [fixture.resize.path])
        #expect(try reflect(mount).states.isEmpty)
        try mount.load("UI.Window.status")
        #expect(try reflect(mount).states.map(\.declaration.path) == [fixture.status.declaration.path])
        #expect(try reflect(separate).text == initial.text)
        try mount.load("UI.Window")
        #expect(try reflect(mount).actions == [fixture.resize.path, fixture.focus.path])
        try mount.unload("UI.Window.resize")
        #expect(try reflect(mount).actions == [fixture.focus.path])
        try mount.load("UI.Toast")
        try mount.unload("UI.Window")
        let toast = try reflect(mount)
        #expect(toast.actions.isEmpty && toast.states.map(\.declaration.path) == [fixture.notice.declaration.path])
        #expect(!toast.text.contains("Window guide."))
        try mount.unload("UI")
        #expect(try reflect(mount).text == initial.text)
    }

    @Test func promptNestsGuidesParametersAndStateSchemasAtTheirOwner() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        try mount.load("UI.Window.resize")
        try mount.load("UI.Window.status")
        let result = try ActionCapabilityPrompt(
            view: mount.view(
                language: "zh-Hans",
                translations: [fixture.resize.path.description: .init(description: "调整窗口。")]))
        #expect(result.text.contains("# System"))
        #expect(result.text.contains("## UI"))
        #expect(result.text.contains("### UI.Window"))
        #expect(result.text.contains("Invocation: `<UI.Window.resize width="))
        #expect(result.text.contains("- `width` — Measured width."))
        #expect(!result.text.contains("Schema:") && !result.text.contains("Access:"))
        #expect(!result.text.contains("**Children**"))
        #expect(result.actions == [fixture.resize.path])
        #expect(result.states.map(\.declaration.path) == [fixture.status.declaration.path])
        let view = mount.view()
        let bytes = try ActionCapabilityPrompt(view: view).text.utf8.count
        #expect(try ActionCapabilityPrompt(view: view, maximumBytes: bytes).text.utf8.count == bytes)
        #expect(throws: CapabilityTreeError.promptCapacity) {
            try ActionCapabilityPrompt(view: view, maximumBytes: bytes - 1)
        }
    }

    @Test func appRootCanExposeActionsAndDescribeChildrenBeforeTheyAreLoaded() throws {
        let open = ActionDeclaration(
            path: try #require(ActionIdentifier(path: "Web.open")), doc: "",
            parameters: [.init("url")], resultType: "String", resultDoc: "Window reference")
        let inspect = ActionDeclaration(
            path: try #require(ActionIdentifier(path: "Web.Page.inspect")), doc: "Read page")
        let children = try ActionCapabilityNode.modules(
            for: "Web", actions: [open, inspect], states: [],
            localizedSummaries: ["Web.Page": ["en": "Inspect pages", "zh-Hans": "检查网页"]])
        let web = try ActionCapabilityNode(path: "Web", summary: "Browser", children: children)
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [web]))
        try mount.load("Web")
        let prompt = try ActionCapabilityPrompt(view: mount.view(language: "zh-Hans"))
        #expect(prompt.actions == [open.path])
        #expect(prompt.text.contains("### Web.Page"))
        #expect(prompt.text.contains("Return value: String — Window reference"))
        #expect(!prompt.text.contains("Read page"))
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
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [app]))
        let unloaded = try await ActionCapabilityPrompt.sampled(view: mount.view())
        #expect(unloaded.samples.isEmpty)
        try mount.load("Media")
        let prompt = try await ActionCapabilityPrompt.sampled(view: mount.view())
        #expect(
            prompt.text.contains(#"Value: {"id":"clip"}"#)
                && prompt.text.contains("Audio: Media.selection.audio[0] (clip)"))
        #expect(prompt.samples[path]?.audio.first?.data == Data([1]))
        let media = try #require(prompt.multimodalStates.first)
        #expect(media.path == path.description)
        #expect(media.audio.first?.data == Data([1]))
        #expect(prompt.toMarkdown() == prompt.text)
        #expect(!prompt.text.contains(Data([1]).base64EncodedString()))
        #expect(try await mount.context().toMarkdown() == prompt.text)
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
        var mount = try ActionCapabilityMount(root: .init(path: "", summary: "", children: [app]))
        try mount.load("Media")
        let context = try await mount.context()
        let markdown = context.toMarkdown()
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
        let mount = try ActionCapabilityMount(root: .init(path: "", summary: "", states: [reader.bound(to: ())]))
        let task = Task { try await mount.context() }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func markdownOptionsAndUnloadUseTheSameMount() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        let initial = try mount.toMarkdown()
        #expect(initial.contains("<load path=\"UI\"/>"))
        #expect(!initial.contains("### UI.Window"))
        try mount.load("UI.Window")
        var options = ActionCapabilityPrompt.Options()
        options.stateSchema = true
        options.stateAccess = true
        options.invocations = false
        options.stateFieldDescriptions = false
        let expanded = try mount.toMarkdown(options: options)
        #expect(expanded.contains("Schema:") && expanded.contains("Access: Read-only"))
        #expect(!expanded.contains("Invocation:"))
        #expect(expanded.contains("- Fields:") && expanded.contains("- `width`"))
        try mount.unload("UI.Window")
        #expect(try mount.toMarkdown() == initial)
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
        var mount = try ActionCapabilityMount(root: root)
        try mount.load(id.description)
        let prompt = try ActionCapabilityPrompt(view: mount.view())
        #expect(prompt.states.map(\.declaration.path) == [id] && prompt.actions.isEmpty)
        try mount.load("Album.Playback")
        try mount.unload(id.description)
        let remaining = try ActionCapabilityPrompt(view: mount.view())
        #expect(remaining.states.isEmpty && remaining.actions == [action.path])
        #expect(throws: CapabilityTreeError.invalidNode("Album.Playback")) {
            try ActionCapabilityNode.modules(for: "Album", actions: [.init(path: id, doc: "Conflict")], states: [state])
        }
    }

    @Test func unavailablePathsCannotExposeSiblingsOrMutateTheMount() throws {
        let fixture = WindowDirectory()
        var mount = try ActionCapabilityMount(
            root: fixture.tree())
        try mount.load("UI.Window")
        let before = try ActionCapabilityPrompt(view: mount.view())
        #expect(
            before.text.contains("focus") && before.states.map(\.declaration.path) == [fixture.status.declaration.path]
        )
        for path in ["UI.missing", "UI..Window", ".UI", "UI."] {
            #expect(throws: CapabilityTreeError.unknownNode(path)) { try mount.load(path) }
            #expect(throws: CapabilityTreeError.unknownNode(path)) { try mount.unload(path) }
        }
        #expect(try ActionCapabilityPrompt(view: mount.view()).text == before.text)
    }

    @Test func failedControlPreservesBothVisibilityAndGlobalState() throws {
        let fixture = WindowDirectory()
        let command = ActionDeclaration(
            path: .init(domain: "System", module: "", function: "attempt"), doc: "Fixture transaction.")
        let root = try ActionCapabilityNode(
            path: "", summary: "Root.", actions: [command], children: fixture.tree().children,
            mountControls: [
                ActionMountControl(declaration: command) { mount, _ in
                    try mount.load("UI.Window")
                    try mount.setGlobalValue("pending", for: "selection")
                    throw CapabilityTreeError.invalidArguments
                }
            ])
        var mount = try ActionCapabilityMount(
            root: root)
        let before = try ActionCapabilityPrompt(view: mount.view())
        #expect(throws: CapabilityTreeError.invalidArguments) { try mount.perform(command.path, arguments: [:]) }
        #expect(mount.globalValues.isEmpty)
        #expect(try ActionCapabilityPrompt(view: mount.view()).text == before.text)
    }

    @Test func hostStartupCombinesWithCallerStartup() throws {
        let fixture = WindowDirectory()
        let root = try fixture.tree(startup: ["UI.Window"])
        var mount = try ActionCapabilityMount(
            root: root,
            startup: ["UI.Toast"])
        let visible = try ActionCapabilityPrompt(view: mount.view())
        #expect(visible.actions == [fixture.resize.path, fixture.focus.path])
        #expect(
            Set(visible.states.map(\.declaration.path)) == [
                fixture.notice.declaration.path, fixture.status.declaration.path,
            ])
        for path in ["", "UI", "UI.Window", "UI.Window.resize", "UI.Toast"] {
            #expect(throws: CapabilityTreeError.requiredNode(path)) { try mount.unload(path) }
        }
        let restricted = try ActionCapabilityMount(root: root)
        #expect(restricted.view().loaded)
        #expect(
            try ActionCapabilityPrompt(view: restricted.view()).states.map(\.declaration.path) == [
                fixture.status.declaration.path
            ])
        #expect(throws: CapabilityTreeError.unknownNode("UI.Absent")) { try fixture.tree(startup: ["UI.Absent"]) }
    }

    @Test func residencyAndRequiredChildrenSurviveRestoration() throws {
        let fixture = WindowDirectory()
        var resident = try fixture.mount(startup: ["UI.Window"])
        for path in ["", "UI", "UI.Window", "UI.Window.focus"] {
            #expect(throws: CapabilityTreeError.requiredNode(path)) { try resident.unload(path) }
        }
        var required = try ActionCapabilityMount(
            root: fixture.tree(required: ["Window"]))
        try required.load("UI")
        #expect(try ActionCapabilityPrompt(view: required.view()).actions == [fixture.resize.path, fixture.focus.path])
        #expect(throws: CapabilityTreeError.requiredNode("UI.Window")) { try required.unload("UI.Window") }
        try required.unload("UI")
        #expect(try ActionCapabilityPrompt(view: required.view()).actions.isEmpty)
        var reduced = try ActionCapabilityMount(
            root: fixture.tree(), restoring: resident)
        let reflected = try ActionCapabilityPrompt(view: reduced.view())
        #expect(reflected.actions == [fixture.resize.path, fixture.focus.path])
        #expect(reflected.text.contains("resize"))
        #expect(throws: CapabilityTreeError.requiredNode("UI.Window.focus")) {
            try reduced.unload("UI.Window.focus")
        }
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
    var mount = try ActionCapabilityMount(root: root)
    try mount.load("Gallery")
    try mount.load("Notes")
    let context = try await mount.context()
    let text: any ActionTextContext = context
    let media: any ActionMultimodalContext = context
    #expect(text.toMarkdown().contains("Value: \"Caption\""))
    #expect(text.toMarkdown().contains("Gallery.current.image[0]"))
    #expect(media.media.count == 3)
    #expect(Set(media.media.map(\.reference)).count == 3)
    for item in media.media {
        #expect(text.toMarkdown().contains(item.reference))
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
    let restored = try ActionCapabilityMount(root: root, restoring: mount)
    _ = try await restored.context()
    var unloaded = restored
    try unloaded.unload("Gallery")
    try unloaded.unload("Notes")
    let empty = try await unloaded.context()
    let sample = try await unloaded.getState(path: photoPath.description)
    #expect(sample.images.first?.data == Data([7]) && sample.audio.first?.data == Data([8]))
    #expect(try await unloaded.context().media.isEmpty)
    #expect(empty.media.isEmpty)
    #expect(!empty.text.contains("Photo description"))
    let another = try ActionCapabilityMount(root: root, startup: ["Gallery", "Notes"])
    let shared = try await another.context()
    #expect(shared.media.map(\.reference) == context.media.map(\.reference))
}

@Test @MainActor func defaultContextPreservesLargeStateAndExplicitUTF8BudgetStillApplies() async throws {
    let value = String(repeating: "相册", count: 4_000)
    let state = ReadOnlyAppState<Void>(
        path: .init(domain: "Album", module: "", function: "caption"), doc: "Caption", schema: .string
    ) { _ in try ActionStateProjection.snapshot(value) }.bound(to: ())
    let app = try ActionCapabilityNode(path: "Album", summary: "Photos", states: [state])
    let root = try ActionCapabilityNode(path: "", summary: "System", children: [app])
    var mount = try ActionCapabilityMount(root: root)
    try mount.load("Album")
    let markdown = try await mount.context().toMarkdown()
    #expect(markdown.contains(value))
    #expect(try await mount.context(maximumBytes: markdown.utf8.count).toMarkdown() == markdown)
    await #expect(throws: CapabilityTreeError.promptCapacity) {
        try await mount.context(maximumBytes: markdown.utf8.count - 1)
    }
}
