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
        #expect(try mount.treeMarkdown().contains("Unexpanded. Actions: 1, States: 1."))
        try mount.load("Notes")
        let prompt = try ActionTreePrompt(view: mount.view())
        #expect(prompt.actions == [read.path] && prompt.states.map(\.declaration.path) == [titles.declaration.path])
        #expect(prompt.markdown.contains("## Notes\n") && !prompt.markdown.contains("### Notes."))
        #expect(prompt.markdown.contains("<Notes.read/>") && prompt.markdown.contains("Check titles before reading."))
        try mount.unload("Notes.read")
        let remaining = try ActionTreePrompt(view: mount.view())
        #expect(remaining.markdown == prompt.markdown)
        #expect(mount.view().actionCount == 1 && mount.view().stateCount == 1)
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
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [app]))
        let initial = try mount.treeMarkdown()
        try mount.load("Editor")
        let parent = try ActionTreePrompt(view: mount.view())
        #expect(parent.actions == [open.path] && parent.states.isEmpty)
        #expect(parent.markdown.contains("### Editor.Files\n"))
        #expect(parent.markdown.contains("Actions: 1, States: 0."))
        #expect(!parent.markdown.contains("Read before editing"))
        try mount.load("Editor.Files")
        let child = try ActionTreePrompt(view: mount.view())
        #expect(child.actions == [open.path, read.path])
        let view = mount.view()
        #expect(Set(view.toolContexts().keys) == [open.path.description, read.path.description])
        #expect(Set(view.toolContexts(under: "Editor.Files").keys) == [read.path.description])
        #expect(child.markdown.contains("Read before editing"))
        try mount.unload("Editor.Files")
        #expect(try mount.treeMarkdown() == parent.markdown)
        try mount.load("Editor.Files.viewLines")
        #expect(try ActionTreePrompt(view: mount.view()).actions == [open.path, read.path])
        try mount.unload("Editor")
        #expect(try ActionTreePrompt(view: mount.view()).actions == [read.path])
        try mount.load("Editor.Files.viewLines")
        #expect(try ActionTreePrompt(view: mount.view()).actions == [read.path])
        try mount.unload("Editor.Files")
        #expect(try ActionTreePrompt(view: mount.view()).actions == [read.path])
        try mount.unload("Editor.Files.viewLines")
        #expect(try mount.treeMarkdown() == initial)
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
        let initial = try mount.treeMarkdown()
        #expect(initial.contains("Actions: 1, States: 5."))
        try mount.load("Settings")
        let parent = try ActionTreePrompt(view: mount.view())
        #expect(parent.actions.isEmpty && parent.states.count == 2)
        #expect(parent.markdown.contains("### Settings.Bluetooth\n"))
        #expect(
            parent.markdown.contains("### Settings.Models\n") && parent.markdown.contains("### Settings.Provider\n"))
        try mount.load("Settings.Models")
        #expect(try mount.treeMarkdown().contains("- `Settings.Models.inventory`"))
        #expect(!(try mount.treeMarkdown()).contains("- `Settings.Provider.confirmed`"))
        try mount.unload("Settings.Models")
        #expect(parent.markdown.contains("Actions: 1, States: 1."))
        try mount.load("Settings.Bluetooth")
        let child = try ActionTreePrompt(view: mount.view())
        #expect(child.actions == [control.path] && child.states.count == 3)
        try mount.unload("Settings.Bluetooth")
        #expect(try mount.treeMarkdown() == parent.markdown)
        try mount.unload("Settings")
        #expect(try mount.treeMarkdown() == initial)
        try mount.load("Settings.Bluetooth.connection")
        let exact = try ActionTreePrompt(view: mount.view())
        #expect(exact.actions.isEmpty && exact.states.map(\.declaration.path) == [states[3].declaration.path])
        try mount.unload("Settings.Bluetooth")
        #expect(try mount.treeMarkdown() == exact.markdown)
        try mount.unload("Settings.Bluetooth.connection")
        #expect(try mount.treeMarkdown() == initial)
        var stateOnly = try ActionCapabilityMount(root: root)
        try stateOnly.load("Settings.Bluetooth")
        #expect(try ActionTreePrompt(view: stateOnly.view()).states.count == 1)
        #expect(try stateOnly.treeMarkdown().contains("- `Settings.Bluetooth.connection`"))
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
        #expect(!(try mount.treeMarkdown()).contains("**Instructions**"))
        try mount.load("Notes")
        let chinese = try mount.treeMarkdown(language: "zh-Hans")
        #expect(chinese.contains("编辑前先读取。") && !chinese.contains("Read before editing."))
        #expect(!chinese.contains("Keep the fresh reference."))
        #expect(try mount.treeMarkdown(language: "fr").contains("Read before editing."))
        try mount.load("Notes.Files")
        let child = try mount.treeMarkdown(language: "zh-Hans")
        #expect(child.contains("编辑前先读取。") && child.contains("Keep the fresh reference."))
        try mount.unload("Notes.Files")
        #expect(try mount.treeMarkdown(language: "zh-Hans") == chinese)
        var options = ActionTreePrompt.Options()
        options.instructions = false
        #expect(!(try mount.treeMarkdown(options: options)).contains("**Instructions**"))
        try mount.unload("Notes")
        #expect(!(try mount.treeMarkdown()).contains("**Instructions**"))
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
            path: "", summary: "System", actions: [wait], children: fixture.tree().children, sessionState: global)
        #expect(root.actionCount == 3 && root.stateCount == 3)
        let restricted = try ActionCapabilityMount(root: root)
        let view = restricted.view()
        #expect(view.actionCount == 3 && view.stateCount == 3)
        let ui = try #require(view.children.first)
        #expect(ui.children.isEmpty && !ui.expanded)
        #expect(ui.actionCount == 2 && ui.stateCount == 2)
        let prompt = try restricted.treeMarkdown()
        #expect(prompt.contains("Unexpanded. Actions: 2, States: 2."))
        #expect(!prompt.contains("focus"))
    }

    @Test func unexpandedCountsStayStableAcrossDeepLoadUnloadAndPresentationOptions() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        let initial = try mount.treeMarkdown()
        #expect(initial.contains("Unexpanded. Actions: 2, States: 2."))
        try mount.load("UI.Window.resize")
        let partial = try ActionTreePrompt(view: mount.view())
        #expect(partial.markdown.contains("Unexpanded. Actions: 2, States: 1."))
        #expect(partial.actions == [fixture.resize.path] && partial.states.isEmpty)
        try mount.unload("UI.Window.resize")
        #expect(try mount.treeMarkdown() == initial)
        try mount.load("UI")
        let prompt = try mount.treeMarkdown(language: "zh-Hans")
        #expect(prompt.contains("Unexpanded. Actions: 0, States: 1."))
        #expect(prompt.contains("Unexpanded. Actions: 2, States: 1."))
        var options = ActionTreePrompt.Options()
        options.subtreeCounts = false
        #expect(try !mount.treeMarkdown(options: options).contains("Actions: "))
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

    @Test func exactLeafLoadsAncestorsAndUnloadingReleasesOnlyThatSelection() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        let separate = mount
        func reflect(_ mount: ActionCapabilityMount) throws -> ActionTreePrompt {
            try .init(view: mount.view())
        }
        let initial = try reflect(mount)
        #expect(initial.actions.isEmpty && !initial.markdown.contains("UI.Window"))
        try mount.load("UI")
        let app = try reflect(mount)
        #expect(app.actions.isEmpty && app.markdown.contains("### UI.Window"))
        #expect(!app.markdown.contains("Resize guide."))
        try mount.load("UI.Window.resize")
        try mount.load("UI.Window.resize")
        #expect(try reflect(mount).actions == [fixture.resize.path])
        #expect(try reflect(mount).states.isEmpty)
        try mount.load("UI.Window.status")
        #expect(try reflect(mount).states.map(\.declaration.path) == [fixture.status.declaration.path])
        #expect(try reflect(separate).markdown == initial.markdown)
        try mount.load("UI.Window")
        #expect(try reflect(mount).actions == [fixture.resize.path, fixture.focus.path])
        try mount.unload("UI.Window.resize")
        #expect(try reflect(mount).actions == [fixture.resize.path, fixture.focus.path])
        try mount.load("UI.Toast")
        try mount.unload("UI.Window")
        let toast = try reflect(mount)
        #expect(
            toast.actions.isEmpty
                && Set(toast.states.map(\.declaration.path)) == [
                    fixture.notice.declaration.path, fixture.status.declaration.path,
                ])
        #expect(!toast.markdown.contains("Window guide."))
        try mount.unload("UI")
        try mount.unload("UI.Toast")
        try mount.unload("UI.Window.status")
        #expect(try reflect(mount).markdown == initial.markdown)
    }

    @Test func promptNestsGuidesParametersAndStateSchemasAtTheirOwner() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        try mount.load("UI.Window.resize")
        try mount.load("UI.Window.status")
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
        #expect(result.actions == [fixture.resize.path])
        #expect(result.states.map(\.declaration.path) == [fixture.status.declaration.path])
        let view = mount.view()
        let bytes = try ActionTreePrompt(view: view).markdown.utf8.count
        #expect(try ActionTreePrompt(view: view, maximumBytes: bytes).markdown.utf8.count == bytes)
        #expect(throws: CapabilityTreeError.promptCapacity) {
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
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [web]))
        try mount.load("Web")
        let prompt = try ActionTreePrompt(view: mount.view(language: "zh-Hans"))
        #expect(prompt.actions == [open.path])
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
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "System", children: [app]))
        let unloaded = try await ActionTreePrompt.sampled(view: mount.view())
        #expect(unloaded.samples.isEmpty)
        try mount.load("Media")
        let prompt = try await ActionTreePrompt.sampled(view: mount.view())
        #expect(
            prompt.markdown.contains(#"Value: {"id":"clip"}"#)
                && prompt.markdown.contains("Audio: Media.selection.audio[0] (clip)"))
        #expect(prompt.samples[path]?.audio.first?.data == Data([1]))
        let media = try #require(prompt.media.first)
        #expect(media.reference == path.description + ".audio[0]")
        guard case .audio(let clip) = media.content else { throw CapabilityTreeError.unknownNode("audio") }
        #expect(clip.data == Data([1]))
        #expect(!prompt.markdown.contains(Data([1]).base64EncodedString()))
        #expect(try await mount.treePrompt().markdown == prompt.markdown)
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
        var mount = try ActionCapabilityMount(root: .init(path: "", summary: "", children: [app]))
        try mount.load("Media")
        #expect(try mount.treeMarkdown().contains("- `id`"))
        let snapshot = try await mount.treeSnapshot()
        let selection = ActionCapabilityMount.TreeSelection.subtrees(["Media"])
        let text = try snapshot.markdown(selection)
        #expect(!text.contains("- `id`"))
        #expect(text.contains("- `next`") && text.contains("- `count` — Current count."))
        #expect(try snapshot.measure(selection).utf8Bytes == text.utf8.count)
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
        let context = try await mount.treePrompt()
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
        let mount = try ActionCapabilityMount(root: .init(path: "", summary: "", states: [reader.bound(to: ())]))
        let task = Task { try await mount.treePrompt() }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func markdownOptionsAndUnloadUseTheSameMount() throws {
        let fixture = WindowDirectory()
        var mount = try fixture.mount()
        let initial = try mount.treeMarkdown()
        #expect(initial.contains("## UI\n"))
        #expect(!initial.contains("### UI.Window"))
        try mount.load("UI.Window")
        var options = ActionTreePrompt.Options()
        options.stateSchema = true
        options.stateAccess = true
        options.invocations = false
        options.stateFieldDescriptions = false
        let expanded = try mount.treeMarkdown(options: options)
        #expect(expanded.contains("Schema:") && expanded.contains("Access: Read-only"))
        #expect(!expanded.contains("<UI.Window.resize"))
        #expect(expanded.contains("- Fields:") && expanded.contains("- `width`"))
        try mount.unload("UI.Window")
        #expect(try mount.treeMarkdown() == initial)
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
        let prompt = try ActionTreePrompt(view: mount.view())
        #expect(prompt.states.map(\.declaration.path) == [id] && prompt.actions.isEmpty)
        try mount.load("Album.Playback")
        try mount.unload(id.description)
        let remaining = try ActionTreePrompt(view: mount.view())
        #expect(remaining.states.map(\.declaration.path) == [id] && remaining.actions == [action.path])
        #expect(throws: CapabilityTreeError.invalidNode("Album.Playback")) {
            try ActionCapabilityNode.modules(for: "Album", actions: [.init(path: id, doc: "Conflict")], states: [state])
        }
    }

    @Test func unavailablePathsCannotExposeSiblingsOrMutateTheMount() throws {
        let fixture = WindowDirectory()
        var mount = try ActionCapabilityMount(
            root: fixture.tree())
        try mount.load("UI.Window")
        let before = try ActionTreePrompt(view: mount.view())
        #expect(
            before.markdown.contains("focus")
                && before.states.map(\.declaration.path) == [fixture.status.declaration.path]
        )
        for path in ["UI.missing", "UI..Window", ".UI", "UI."] {
            #expect(throws: CapabilityTreeError.unknownNode(path)) { try mount.load(path) }
            #expect(throws: CapabilityTreeError.unknownNode(path)) { try mount.unload(path) }
        }
        #expect(try ActionTreePrompt(view: mount.view()).markdown == before.markdown)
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
        let before = try ActionTreePrompt(view: mount.view())
        #expect(throws: CapabilityTreeError.invalidArguments) { try mount.perform(command.path, arguments: [:]) }
        #expect(mount.globalValues.isEmpty)
        #expect(try ActionTreePrompt(view: mount.view()).markdown == before.markdown)
    }

    @Test func hostStartupCombinesWithCallerStartup() throws {
        let fixture = WindowDirectory()
        let root = try fixture.tree(startup: ["UI.Window"])
        var mount = try ActionCapabilityMount(
            root: root,
            startup: ["UI.Toast"])
        let visible = try ActionTreePrompt(view: mount.view())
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
            try ActionTreePrompt(view: restricted.view()).states.map(\.declaration.path) == [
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
        #expect(try ActionTreePrompt(view: required.view()).actions == [fixture.resize.path, fixture.focus.path])
        #expect(throws: CapabilityTreeError.requiredNode("UI.Window")) { try required.unload("UI.Window") }
        try required.unload("UI")
        #expect(try ActionTreePrompt(view: required.view()).actions.isEmpty)
        var reduced = try ActionCapabilityMount(
            root: fixture.tree(), restoring: resident)
        let reflected = try ActionTreePrompt(view: reduced.view())
        #expect(reflected.actions == [fixture.resize.path, fixture.focus.path])
        #expect(reflected.markdown.contains("resize"))
        #expect(throws: CapabilityTreeError.requiredNode("UI.Window.focus")) {
            try reduced.unload("UI.Window.focus")
        }
    }

    @Test func boundedMountEvictsColdSelectionsAndPreservesIndependentChildren() throws {
        let fixture = WindowDirectory()
        let root = try fixture.tree(startup: ["UI.Toast"])
        var mount = try ActionCapabilityMount(root: root, maximumDynamicLoads: 2)
        try mount.load("UI")
        try mount.load("UI.Window")
        mount.publishContext()
        mount.recordHit(try #require(mount.hit(for: fixture.focus.path)))
        let snapshot = mount.view()

        try mount.load("UI.Window.status")
        let app = try #require(mount.view().children.first)
        #expect(!app.expanded)
        #expect(mount.view().loadedDeclarations.contains { $0.path == fixture.focus.path })
        #expect(try ActionTreePrompt(view: mount.view()).states.count == 2)
        #expect(snapshot.children.first?.expanded == true)

        for _ in 0..<7 { mount.publishContext() }
        #expect(mount.view().loadedDeclarations.contains { $0.path == fixture.focus.path })
        mount.publishContext()
        #expect(mount.view().loadedDeclarations.isEmpty)
        #expect(
            try ActionTreePrompt(view: mount.view()).states.map(\.declaration.path) == [
                fixture.notice.declaration.path
            ])
        try mount.load("UI.Window")
        #expect(mount.view().loadedDeclarations.contains { $0.path == fixture.focus.path })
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
        var mount = try ActionCapabilityMount(
            root: .init(path: "", summary: "", children: [notes]), maximumDynamicLoads: 8)
        let initial = try await mount.treePrompt().markdown
        try mount.load("Notes")
        try mount.load("Notes.Files")
        let both = try await mount.treePrompt().markdown
        #expect(
            both.contains("<Notes.open/>") && both.contains("Sample for Notes.title") && both.contains("Parent guide."))
        for _ in 0..<7 { mount.publishContext() }
        mount.recordHit(try #require(mount.hit(for: read.path)))
        var explicit = mount

        mount.publishContext()
        let automatic = try await mount.treePrompt().markdown
        #expect(automatic.contains("## Notes\n\nNote tools.\nUnexpanded."))
        #expect(
            !automatic.contains("Notes.open") && !automatic.contains("Notes.title")
                && !automatic.contains("Parent guide."))
        #expect(automatic.contains("### Notes.Files\n") && automatic.contains("<Notes.Files.read/>"))
        #expect(automatic.contains("Sample for Notes.Files.name") && automatic.contains("File guide."))
        #expect(mount.view().loadedDeclarations.map(\.path) == [read.path])

        try explicit.unload("Notes")
        #expect(try await explicit.treePrompt().markdown == automatic)
        #expect(explicit.view().loadedDeclarations.map(\.path) == [read.path])
        try explicit.unload("Notes.Files")
        #expect(try await explicit.treePrompt().markdown == initial)
        #expect(explicit.view().loadedDeclarations.isEmpty)
        try explicit.load("Notes")
        #expect(explicit.view().loadedDeclarations.map(\.path) == [open.path])
    }

    @Test func defaultCapacityRanksActualHits() throws {
        let declarations = try (1...9).map { number in
            ActionDeclaration(path: try #require(ActionIdentifier(path: "Node\(number).run")), doc: "")
        }
        let nodes = try declarations.map { declaration in
            try ActionCapabilityNode(
                path: declaration.path.nodePath, summary: "", children: [.init(action: declaration)])
        }
        let root = try ActionCapabilityNode(path: "", summary: "", children: nodes)
        var mount = try ActionCapabilityMount(
            root: root, maximumDynamicLoads: ActionCapabilityMount.defaultMaximumDynamicLoads)
        for index in 1...8 { try mount.load("Node\(index)") }
        mount.publishContext()
        let old = try #require(mount.hit(for: declarations[0].path))
        mount.recordHit(old)
        try mount.load("Node9")
        let paths = mount.view().loadedDeclarations.map { $0.path.nodePath }
        #expect(paths.count == 8)
        #expect(paths.contains("Node1") && !paths.contains("Node2"))
        var reloaded = try ActionCapabilityMount(root: root, maximumDynamicLoads: 2)
        reloaded.publishContext()
        try reloaded.load("Node1")
        let previous = try #require(reloaded.hit(for: declarations[0].path))
        try reloaded.unload("Node1")
        try reloaded.load("Node1")
        try reloaded.load("Node2")
        reloaded.recordHit(previous)
        try reloaded.load("Node3")
        #expect(reloaded.view().loadedDeclarations.map(\.path.nodePath) == ["Node2", "Node3"])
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
    let tree = try await mount.treePrompt()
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
    let restored = try ActionCapabilityMount(root: root, restoring: mount)
    _ = try await restored.treePrompt()
    var unloaded = restored
    try unloaded.unload("Gallery")
    try unloaded.unload("Notes")
    let empty = try await unloaded.treePrompt()
    let sample = try await unloaded.getState(path: photoPath.description)
    #expect(sample.images.first?.data == Data([7]) && sample.audio.first?.data == Data([8]))
    #expect(try await unloaded.treePrompt().media.isEmpty)
    #expect(empty.media.isEmpty)
    #expect(!empty.markdown.contains("Photo description"))
    let another = try ActionCapabilityMount(root: root, startup: ["Gallery", "Notes"])
    let shared = try await another.treePrompt()
    #expect(shared.media.map(\.reference) == tree.media.map(\.reference))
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
    let markdown = try await mount.treePrompt().markdown
    #expect(markdown.contains(value))
    #expect(try await mount.treePrompt(maximumBytes: markdown.utf8.count).markdown == markdown)
    await #expect(throws: CapabilityTreeError.promptCapacity) {
        try await mount.treePrompt(maximumBytes: markdown.utf8.count - 1)
    }
}

@Test func actionAdmissionKeepsOnlyTheOriginalSessionsLoadedSelection() throws {
    let path = try #require(ActionIdentifier(path: "Example.run"))
    let load = ActionDeclaration(path: .init(domain: "", module: "", function: "load"), doc: "")
    let root = try ActionCapabilityNode(
        path: "", summary: "", actions: [load],
        children: [.init(path: "Example", summary: "", children: [.init(action: .init(path: path, doc: ""))])],
        mountControls: [.init(declaration: load) { mount, _ in try mount.load("Example") }])
    let context = ActionCapabilitySessions()
    let access = ActionCapabilitySessions.Configuration(startup: [])
    try context.registerAppStates(in: root)
    let first = "first"
    let second = "second"
    for session in [first, second] {
        try context.open(session: session)
        _ = try context.mountedApps(session: session, role: "test", access: access, operation: load.path)
        for _ in 1...7 { _ = try context.prepareMount(session: session, role: "test", access: access) }
    }
    func request(_ session: String) throws -> ScheduledAction {
        try ScheduledAction(
            envelope: .init(
                schedulingScope: .group("input"),
                context: .init(source: "test", sessionID: session, inputID: "input")), call: .init(actionPath: path))
    }
    let admitted = try #require(context.admission(for: request(first)))
    let rejected = try #require(context.admission(for: request(second)))
    admitted()
    for session in [first, second] {
        let view = try #require(
            try context.prepareMount(session: session, role: "test", access: access)
        ).view
        #expect(view.loadedDeclarations.contains { $0.path == path } == (session == first))
    }
    context.close(session: second)
    try context.open(session: second)
    _ = try context.mountedApps(session: second, role: "test", access: access, operation: load.path)
    rejected()
    for _ in 1...7 { _ = try context.prepareMount(session: second, role: "test", access: access) }
    let reopened = try #require(
        try context.prepareMount(session: second, role: "test", access: access)
    ).view
    #expect(!reopened.loadedDeclarations.contains { $0.path == path })
}

@Test func configurationValidatesDynamicMountCapacity() throws {
    let decoder = JSONDecoder()
    let standard = try decoder.decode(ActionCapabilitySessions.Configuration.self, from: Data(#"{"startup":[]}"#.utf8))
    let configured = try decoder.decode(
        ActionCapabilitySessions.Configuration.self, from: Data(#"{"startup":[],"maximumDynamicLoads":3}"#.utf8))
    #expect(standard.pressureTieBreak == .recency)
    let weighted = try decoder.decode(
        ActionCapabilitySessions.Configuration.self,
        from: Data(#"{"startup":[],"pressureTieBreak":"promptBytes"}"#.utf8))
    #expect(weighted.pressureTieBreak == .promptBytes)
    for value in ["null", #""unknown""#] {
        let input = Data(("{\"startup\":[],\"pressureTieBreak\":" + value + "}").utf8)
        #expect(throws: DecodingError.self) {
            try decoder.decode(ActionCapabilitySessions.Configuration.self, from: input)
        }
    }
    #expect(standard.maximumDynamicLoads == 8)
    #expect(configured.maximumDynamicLoads == 3)
    for raw in ["0", "129", "null"] {
        #expect(throws: (any Error).self) {
            try decoder.decode(
                ActionCapabilitySessions.Configuration.self,
                from: Data(#"{"startup":[],"maximumDynamicLoads":"#.utf8)
                    + Data(raw.utf8) + Data("}".utf8))
        }
    }
}

@Test func repeatedLoadRefreshesUsageWithoutAnAgentRound() throws {
    let fixture = WindowDirectory()
    var mount = try ActionCapabilityMount(root: fixture.tree(), maximumDynamicLoads: 2)
    try mount.load("UI.Window")
    for _ in 0..<7 { mount.publishContext() }
    try mount.load("UI.Window")
    for _ in 0..<7 { mount.publishContext() }
    #expect(mount.view().loadedDeclarations.contains { $0.path == fixture.focus.path })
    mount.publishContext()
    #expect(!mount.view().loadedDeclarations.contains { $0.path == fixture.focus.path })
}

/// Replay identical requests with fixed State values. Only explicit loads can reintroduce an evicted path.
@Test @MainActor func promptWeightReplayMeasuresBytesAndReloads() async throws {
    let load = ActionDeclaration(path: .init(domain: "", module: "", function: "load"), doc: "")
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
    let root = try ActionCapabilityNode(
        path: "", summary: "", actions: [load], children: nodes,
        mountControls: [
            .init(declaration: load) { mount, args in
                guard let path = args["path"] else { throw CapabilityTreeError.invalidArguments }
                try mount.load(path)
            }
        ])
    func replay(_ policy: ActionCapabilityMount.PressureTieBreak, revisit: String, hit: String? = nil) async throws
        -> (meanBytes: Double, shortReloads: Int)
    {
        let sessions = ActionCapabilitySessions()
        let access = ActionCapabilitySessions.Configuration(
            startup: [], maximumDynamicLoads: 2, pressureTieBreak: policy)
        try sessions.registerAppStates(in: root)
        try sessions.open(session: "s")
        var sizes: [Int] = []
        var lastEviction: [String: Int] = [:]
        var reloads = 0
        func loadPath(_ path: String) throws {
            func expanded() throws -> Set<String> {
                let view = try #require(try sessions.mountedApps(session: "s", role: "r", access: access))
                return Set(view.children.filter(\.expanded).map(\.path))
            }
            let before = try expanded()
            if let prior = lastEviction.removeValue(forKey: path), sizes.count - prior <= 8 { reloads += 1 }
            _ = try sessions.perform(load.path, arguments: ["path": path], session: "s", role: "r", access: access)
            for evicted in before.subtracting(try expanded()) { lastEviction[evicted] = sizes.count }
        }
        func publish() async throws {
            let snapshot = try #require(try sessions.prepareMount(session: "s", role: "r", access: access))
            let tree = try await sessions.treePrompt(session: "s", role: "r", snapshot: snapshot)
            sizes.append(tree.markdown.utf8.count)
        }
        try loadPath("A")
        try loadPath("B")
        try await publish()
        if let hit {
            let request = try ScheduledAction(
                envelope: .init(
                    schedulingScope: .group("g"),
                    context: .init(source: "r", sessionID: "s", inputID: "g")),
                call: .init(actionPath: try #require(ActionIdentifier(path: hit + ".run"))))
            let recordHit = try #require(sessions.admission(for: request))
            recordHit()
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

@Test func incomingChildRetainsItsOwnLargePromptWhenChoosingAWeightedVictim() throws {
    let parent = try ActionCapabilityNode(
        path: "A", summary: "",
        children: [
            .init(path: "A.B", summary: "", instructions: ["en": String(repeating: "b", count: 4000)])
        ], requiredChildren: ["B"])
    let sibling = try ActionCapabilityNode(
        path: "C", summary: "", instructions: ["en": String(repeating: "c", count: 500)])
    var mount = try ActionCapabilityMount(
        root: .init(path: "", summary: "", children: [parent, sibling]),
        maximumDynamicLoads: 2, pressureTieBreak: .promptBytes)
    try mount.load("A")
    try mount.load("C")
    try mount.load("A.B")
    let text = try mount.treeMarkdown()
    #expect(text.contains(String(repeating: "b", count: 4000)))
    #expect(text.contains(String(repeating: "c", count: 500)) == false)
    #expect(mount.view().children.first { $0.path == "A" }?.expanded == true)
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
    let sessions = ActionCapabilitySessions()
    try sessions.registerAppStates(in: root)
    try sessions.open(session: "chat")
    let loaded = try #require(
        try sessions.prepareMount(
            session: "chat", role: "one",
            access: .init(startup: ["A.B"]), language: "zh-Hans"))
    _ = try sessions.prepareMount(session: "chat", role: "two", access: .init(startup: []))
    let first = try await sessions.treeSnapshot(session: "chat", role: "one", snapshot: loaded)
    let other = try await sessions.treeSnapshot(session: "chat", role: "two")
    #expect(try first.markdown(.subtrees(["A.B"])).contains("子节点"))
    #expect(throws: CapabilityTreeError.unknownNode("A.B")) { try other.markdown(.subtrees(["A.B"])) }
    await #expect(throws: ActionCapabilitySessionError.closed) {
        try await sessions.treeSnapshot(session: "chat", role: "two", snapshot: loaded)
    }
    for limit: Int? in [nil, 2] {
        var tree = try ActionCapabilityMount(root: root, maximumDynamicLoads: limit)
        try tree.load("A")
        try tree.load("A.B")
        let snapshot = try await tree.treeSnapshot(language: "zh-Hans")
        try tree.unload("A")
        let counts = await reads.snapshot()
        let tools = snapshot.view.toolContexts()
        let tool = try #require(tools["A.B.lookup"])
        #expect(Set(tools.keys) == Set(snapshot.view.loadedDeclarations.map { $0.path.description }))
        for path in ["", "A", "A.B", "A.B.lookup"] {
            #expect(Set(snapshot.view.toolContexts(under: path).keys) == [tool.path.description])
        }
        for path in ["A.B.look", "A.B.name", "C", "Unknown"] {
            #expect(snapshot.view.toolContexts(under: path).isEmpty)
        }
        #expect(other.view.toolContexts(under: "A").isEmpty)
        #expect(snapshot.tree.actions == [tool.path])
        #expect(snapshot.markdown().contains(tool.description))
        #expect(tool.parameters.required == ["query"])
        let limit = try #require(tool.parameters.properties["limit"])
        #expect(limit.accepts(.integer(1)) && limit.accepts(.string("2")) && !limit.accepts(.integer(3)))
        #expect(snapshot.view.instructions(under: "A") == ["Parent procedure"])
        #expect(snapshot.view.instructions(under: "A.B").isEmpty)
        let stateID = try #require(ActionIdentifier(path: "A.B.name"))
        #expect(snapshot.tree.samples[stateID]?.images.first?.id == "pic")
        let child = try snapshot.markdown(.subtrees(["A.B"]))
        #expect(child.contains("子节点") && child.contains("多字节") && child.contains("A.B.name.image[0]"))
        #expect(!child.contains("Parent procedure"))
        let parent = try snapshot.markdown(.subtrees(["A"]))
        #expect(try snapshot.markdown(.subtrees(["A.B", "A", "A.B"])) == parent)
        let collapsed = try snapshot.markdown(.subtrees(["C"]))
        #expect(collapsed.contains("Unexpanded.") && !collapsed.contains("Hidden"))
        #expect(try snapshot.markdown(.subtrees(["C", "A.B"])) == child + "\n" + collapsed)
        #expect(try snapshot.markdown(.subtrees([])).isEmpty)
        #expect(throws: CapabilityTreeError.unknownNode("C.Hidden")) {
            try snapshot.markdown(.subtrees(["C.Hidden"]))
        }
        let release = ActionCapabilityMount.TreeSelection.removingLoads(["A"])
        let remaining = try snapshot.markdown(release)
        #expect(!remaining.contains("Parent procedure") && !remaining.contains("A.title"))
        #expect(remaining.contains(child) && remaining.contains("## A\n\nParent\nUnexpanded."))
        for query: ActionCapabilityMount.TreeSelection in [
            .all, .subtrees(["C", "A.B"]), .subtrees(["A.title"]), release,
            .removingLoads(["A", "A.B", "A"]),
        ] {
            #expect(try snapshot.measure(query).utf8Bytes == snapshot.markdown(query).utf8.count)
        }
        #expect(try snapshot.markdown(.subtrees([""])) == snapshot.markdown())
        #expect(try snapshot.markdown(.removingLoads([])) == snapshot.markdown())
        try tree.unload("A.B")
        #expect(try snapshot.markdown(.removingLoads(["A", "A.B"])) == tree.treeMarkdown(language: "zh-Hans"))
        #expect(await reads.snapshot() == counts)
    }
}
