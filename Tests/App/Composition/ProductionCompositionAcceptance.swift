#if APP_COMPOSITION_ACCEPTANCE && os(iOS)
    @testable import Actions
    import AgentCore
    import Agents
    import AppLifecycle
    import Foundation
    import Gateway
    import SwiftUI
    import UI

    private enum CompositionAcceptanceFailure: Error { case assertion(String) }

    @main @MainActor
    struct ProductionCompositionAcceptance: App {
        @State private var status = "Running production composition acceptance"
        var body: some Scene {
            WindowGroup {
                Text(status).task {
                    let output = URL.documentsDirectory.appendingPathComponent("composition-acceptance.json")
                    do {
                        let inventory = try await verify()
                        status = "passed"
                        try JSONSerialization.data(withJSONObject: ["result": "passed", "inventory": inventory])
                            .write(to: output, options: .atomic)
                    } catch {
                        status = "failed: \(error)"
                        try? JSONSerialization.data(withJSONObject: ["result": "failed", "error": "\(error)"])
                            .write(to: output, options: .atomic)
                    }
                }
            }
        }

        private func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw CompositionAcceptanceFailure.assertion(message) }
        }

        private func verifySurfaceLifecycle() throws {
            let navigation = NavigationState()
            let windows = WindowState()
            let execution = WindowExecutionService(state: windows, lifecycles: [:])
            let scope = AppSurfaceInstallation(navigation: navigation, windows: windows, execution: execution)
            guard let route = AppDestination(rawValue: "appPage:Fixture.Document") else {
                throw CompositionAcceptanceFailure.assertion("Invalid fixture route")
            }
            let kind = WindowContent(rawValue: "fixture")
            let menu = SettingsPageEntry.Label(icon: "doc", accessibilityID: "fixture.document") { _ in "Document" }
            func contribute(_ scope: AppSurfaceInstallation) throws {
                try scope.page(route, menu: menu) { Text("Document") }
                try scope.window(kind) { _ in AnyView(Text("Document")) }
            }
            let disabled = ActionAppBinding(EditorActionApp.self, []).installingSurfaces(contribute)
            try require(disabled.surfaceInstaller == nil, "A disabled App contributed native surfaces")
            let binding = AgentTaskActionApp.bind().installingSurfaces(contribute)
            do {
                try AppSurfaceInstallation.installAll(
                    bindings: [binding, binding], modules: [], navigation: navigation, windows: windows,
                    execution: execution)
                throw CompositionAcceptanceFailure.assertion("Accepted duplicate surface contributors")
            } catch ActionCapabilityError.invalidNode(let id) {
                try require(id == AgentTaskActionApp.id, "Misidentified the duplicate surface owner")
            }
            try require(navigation.settingsPages.isEmpty, "Duplicate owner left a menu entry")
            try scope.install(contribute)
            try scope.retire()
            try windows.register(kind) { _ in AnyView(EmptyView()) }
            do {
                try scope.install(contribute)
                throw CompositionAcceptanceFailure.assertion("Accepted a duplicate window renderer")
            } catch WindowError.busy {}
            try require(navigation.settingsPages.isEmpty, "Partial installation left a menu entry")
            try windows.unregister(kind)
            try scope.install(contribute)
            navigation.show(route)
            try require(navigation.path == [.settings, route], "Contributed page lost its parent")
            do {
                try scope.retire()
                throw CompositionAcceptanceFailure.assertion("Retired a visible page")
            } catch WindowError.busy {}
            try require(navigation.settingsPages.map(\.id) == [route], "Busy retirement changed the menu")
            navigation.show(nil)
            try scope.retire()
            try require(navigation.settingsPages.isEmpty, "Retired menu entry remained")
            try scope.install(contribute)
            try scope.retire()
        }

        private func verifyAgentScope(_ services: ServiceFactories.Services, isolatedRoot: URL) async throws {
            let isolated = ServiceFactories.make(root: isolatedRoot)
            let first = services.agents
            let second = isolated.agents
            let reused = services.registry.agents { second }
            func children(_ root: AgentContainer) -> [ObjectIdentifier] {
                [
                    ObjectIdentifier(root.assistant), ObjectIdentifier(root.applicationControl),
                    ObjectIdentifier(root.memory), ObjectIdentifier(root.writer),
                    ObjectIdentifier(root.visionPerception), ObjectIdentifier(root.speechPerception),
                ]
            }
            try require(first === reused && first !== second, "Agent root identity differs from its factory scope")
            let roles = children(first)
            try require(roles == children(reused) && Set(roles).count == 6, "Invalid scoped Agent role identity")
            try require(Set(roles).isDisjoint(with: children(second)), "Independent Agent roots share role instances")
            try require(
                !first.isAvailable && !first.speechPerception.isReady && !second.isAvailable,
                "Cold Agent roots unexpectedly ready")

            isolated.actionAssembly.agents = nil
            let standalone = try ApplicationLifecycle(services: ModuleRegistration.actionServices(isolated))
            do {
                try await standalone.start()
                try require(
                    isolated.actions.state == .running && isolated.gateway.state == .cold && !second.isAvailable,
                    "Actions startup required a caller")
                let speech = try isolated.actions.root.node(Speech.self)
                try await speech.call(Speech.setSpeaking(enabled: false))
                try require(try await !speech.read(Speech.States.speaking).enabled, "Standalone State update failed")
            } catch {
                try await standalone.stop()
                throw error
            }
            try await standalone.stop()
            try require(isolated.actions.state == .stopped, "Standalone Actions did not stop")
            try require(isolated.gateway.state == .cold, "Standalone shutdown touched Gateway")
        }

        private func inventory(_ actions: ActionsContainer) throws -> [String: [String]] {
            var nodes = [String]()
            var commands = [String]()
            var states = [String]()
            func collect(_ node: ActionCapabilityNode) {
                let localActions = node.actions.map { $0.path.description }
                let localStates = node.states.map { $0.declaration.path.description }
                commands += localActions
                states += localStates
                if !node.path.isEmpty && !localActions.contains(node.path) && !localStates.contains(node.path) {
                    nodes.append(node.path)
                }
                for child in node.children { collect(child) }
            }
            collect(try actions.installedTree().directory.root)
            let installed = try actions.catalog().entries.map { $0.path.description }
            return [
                "node": nodes.sorted(), "action": commands.sorted(), "state": states.sorted(),
                "host": Set(installed).subtracting(commands).sorted(),
            ]
        }

        private func verifyProvider(_ services: ServiceFactories.Services) async throws {
            let path = "Settings.Provider.saveSettings"
            let directory = try services.actions.installedTree().directory
            let provider = ActionCapabilitySelection(["Settings.Provider"])
            let context = try await directory.snapshot(provider).prompt
            let text = context.markdown
            try require(text.contains("- `<" + path + " "), "Expanded Provider omitted saveSettings")
            try require(text.contains("- `Settings.Provider.confirmed`"), "Expanded Provider omitted confirmed")
            let catalog = try CapabilityRegistry(
                actions: directory.project(provider).declarations.map {
                    .init(alias: $0.path.description, declaration: $0)
                })
            var trace = GenerationTrace(capabilities: catalog)
            try trace.append(#"<Settings.Provider.saveSettings requestID="probe"/>"#)
            trace.finish()
            guard trace.calls.count == 1, let call = trace.calls.first,
                call.actionPath.description == path, call.parameters == ["requestID": "probe"], catalog.permits(call)
            else { throw CompositionAcceptanceFailure.assertion("Model call failed to resolve") }
            let bindings = try services.actions.catalog().entries.filter { $0.path == call.actionPath }
            let protocols = Set(bindings.flatMap(\.protocols))
            try require(protocols == [.action, .tool], "Provider save missing an execution route")
            try context.manifest.verify(call.functionRequest, scope: call.scope)
            let beforeSave = try await directory.snapshot(.init()).prompt
            try require(!beforeSave.markdown.contains("- `<" + path + " "), "Provider loaded before native save")
            let requests = services.uiContainer.settings.requests
            guard case .draft(var draft) = try await requests.submit(.restore) else {
                throw CompositionAcceptanceFailure.assertion("Provider restore returned no draft")
            }
            draft.writerThinking.toggle()
            guard case .completed = try await requests.submit(.save(draft)),
                case .draft(let saved) = try await requests.submit(.restore),
                saved.writerThinking == draft.writerThinking
            else { throw CompositionAcceptanceFailure.assertion("Internal Provider save did not persist the change") }
            let actual = try await directory.snapshot(.init()).prompt
            try require(!actual.markdown.contains("- `<" + path + " "), "Native save expanded the host prompt")
        }

        private func verify() async throws -> [String: [String]] {
            let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            guard let defaults = UserDefaults(suiteName: "composition-acceptance.\(UUID().uuidString)") else {
                throw CompositionAcceptanceFailure.assertion("Cannot create isolated preferences")
            }
            var created: ServiceFactories.Services?
            let composition = AppComposition(languageSettings: ApplicationLanguageSettings(defaults: defaults)) {
                language in
                let services = ServiceFactories.make(root: root, language: language)
                created = services
                return services
            }
            guard let services = created else { throw CompositionAcceptanceFailure.assertion("Missing factory scope") }
            do {
                try verifySurfaceLifecycle()
                try await verifyAgentScope(services, isolatedRoot: root.appendingPathComponent("isolated"))
                composition.setForeground(true)
                // The UI bootstrap must use the same production ModuleRegistration graph.
                try await composition.features.prepare { _ in }
                try require(composition.features.startupIssue == nil, "Bootstrap failed")
                try require(
                    services.gateway.isAvailable && services.actions.state == .running, "Business roots not running")
                try require(services.registry.gateway() === services.gateway, "Gateway scope mismatch")
                try require(services.registry.ui() === services.uiContainer, "UI scope mismatch")
                try require(
                    composition.features.navigation === services.uiContainer.navigation.state, "Navigation not wired")
                let windows = services.uiContainer.windows
                let probe = WindowContent(rawValue: "acceptance-probe")
                try windows.register(probe) { _ in AnyView(EmptyView()) }
                try windows.unregister(probe)
                for kind in [
                    WindowContent.camera, .web, .artifact, EditorPresentation.windowContent,
                    VimPresentation.windowContent,
                ] {
                    do {
                        try windows.register(kind) { _ in AnyView(EmptyView()) }
                        try windows.unregister(kind)
                        throw CompositionAcceptanceFailure.assertion("Missing production renderer: \(kind.rawValue)")
                    } catch WindowError.busy {}
                }
                let navigation = composition.features.navigation
                let menus = navigation.settingsPages.map(\.id)
                try require(
                    menus == [.album, .assistantHistory, .writerHistory], "Unexpected contributed Settings rows")
                navigation.show(.album)
                try require(navigation.path == [.settings, .album], "Album lost its Settings parent")
                do {
                    try navigation.unregisterPage(.album)
                    throw CompositionAcceptanceFailure.assertion("Removed the active Album destination")
                } catch PresentationCaptureError.busy {}
                navigation.show(nil)
                // Goes through the installed UI request consumer and actual settings persistence.
                let tree = try inventory(services.actions)
                try await verifyProvider(services)
                guard case .snapshot = try await services.uiContainer.modelResources.requests.submit(.refresh) else {
                    throw CompositionAcceptanceFailure.assertion("Model resource refresh returned no snapshot")
                }
                try require(composition.features.navigation.path.isEmpty, "Business requests changed the native route")
                composition.features.navigation.show(.settings)
                try require(composition.features.navigation.path == [.settings], "Navigation receipt missing")
                composition.setForeground(false)
                composition.setForeground(true)
                try await composition.features.prepare { _ in }
                _ = try await services.uiContainer.settings.requests.submit(.restore)
                try await composition.stop()
                try require(
                    services.gateway.state == .stopped && services.actions.state == .stopped, "Roots did not stop")
                try require(!services.uiContainer.isAvailable, "UI remains available after stop")
                do {
                    _ = try await services.uiContainer.settings.requests.submit(.restore)
                    throw CompositionAcceptanceFailure.assertion("Stopped request channel accepted work")
                } catch is UIRequestError {}
                try await composition.stop()
                return tree
            } catch {
                try await composition.stop()
                throw error
            }
        }
    }
#endif
