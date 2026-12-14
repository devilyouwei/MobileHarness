import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import Testing
import UI

@testable import Actions
@testable import Agents

private struct WindowToolsFixture: FixtureRoutes { let definitions: [ActionBinding] }
@MainActor private func waitForWindowGateway(_ predicate: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !predicate() {
        guard ContinuousClock.now < deadline else { throw WindowError.unavailable }
        await Task.yield()
    }
}
@Test(.actionCatalog) @MainActor func windowButtonsUseApplicationControlAndDirectActions() async throws {
    let ui = UIContainer()
    try ui.start()
    ui.windows.layout(width: 390, height: 750)
    let opening = Task { try await ui.windows.present(content: .init(rawValue: "test"), title: "Test") }
    try await waitForWindowGateway { !ui.windows.windows.isEmpty }
    let item = try #require(ui.windows.windows.first)
    ui.windows.complete(item.id, revision: item.revision, generation: ui.windows.generation, success: true)
    let id = try await opening.value
    let service = WindowExecutionService(state: ui.windows, lifecycles: [:])
    let bindings = try UIActionApp(windows: HomeWindows(controls: service)).definitions.map(
        BehaviorProtocolBindings.bind)
    let manager = AgentManager()
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication, configurations: AgentConfigurations.all())
    let input = AgentPeerTransport(manager: manager, policy: policy)
    let output = await AgentOutputRouter(
        manager: manager, requests: input,
        tools: try DirectFixture(modules: [WindowToolsFixture(definitions: bindings)]),
        actions: ChannelScheduler(registry: try ScheduledFixture(definitions: bindings)), policy: policy, sink: { _ in }
    )
    let host = ApplicationControlExecutionSession(
        manager: manager, output: output,
        agent: try ApplicationControlAgent(
            sessionID: UUID().uuidString, uiWindows: ui.windows,
            context: AgentContextRepository(
                agent: .applicationControl, scope: UUID().uuidString, state: ApplicationControlContextState())))
    try await host.prepareForInteraction()
    let minimized = Task { try await ui.windows.requests.submit(.init(id: id, command: .minimize)) }
    try await waitForWindowGateway { (try? ui.windows.find(id).mode) == .minimized }
    let receipt = try ui.windows.find(id)
    ui.windows.complete(id, revision: receipt.revision, generation: ui.windows.generation, success: true)
    try await minimized.value
    let closing = Task { try await ui.windows.requests.submitControl(.init(id: id, command: .close)) }
    try await waitForWindowGateway { (try? ui.windows.find(id).phase) == .closing }
    let exit = try ui.windows.find(id)
    ui.windows.complete(id, revision: exit.revision, generation: ui.windows.generation, success: true)
    try await closing.value
    #expect(ui.windows.windows.isEmpty)
    await host.shutdown()
    await service.stop()
    await ui.stop()
}
@Test(.actionCatalog) func startupUIProvidesWindowCommandsBeforeOtherAppsAreLoaded() throws {
    let base = try fixtureAssistantRegistry()
    let expanded = try fixtureAssistantRegistry(loading: ["Camera", "Settings.Bluetooth"])
    let initialWindowCommands = base.actions.filter { $0.path.domain == "UI" }
    #expect(initialWindowCommands.contains { $0.alias == "UI.move" })
    #expect(initialWindowCommands.contains { $0.alias == "UI.window" })
    #expect(
        Set(initialWindowCommands.map(\.alias)) == Set(expanded.actions.filter { $0.path.domain == "UI" }.map(\.alias)))
    #expect(!base.actions.contains { $0.path.domain == "Camera" })
}

@Test(.actionCatalog) func cameraAppSchedulesItsCaptureAndPerceptionCommandsOnCamera() throws {
    let camera = try fixtureAssistantRegistry(loading: ["Camera"])
    for name in ["openVision", "closeVision", "flipVision", "retryVision"] {
        let action = try #require(camera.actions.first { $0.alias == "Camera." + name })
        #expect(action.path.description == "Camera." + name)
        #expect(action.path.nodePath == "Camera")
    }
    let capture = try #require(camera.actions.first { $0.alias == "Camera.open" })
    #expect(capture.path.nodePath == "Camera")
    #expect(camera.actions.contains { $0.alias == "Camera.takePhoto" })
}

@Test(.actionCatalog) func albumNodeExposesCollectedMediaAndWindowActions() throws {
    let registry = try fixtureAssistantRegistry(loading: ["Album"])
    let album = registry.actions.filter { $0.path.domain == "Album" }
    #expect(
        Set(album.map(\.alias)) == [
            "Album.list", "Album.open", "Album.openPhoto", "Album.playVideo", "Album.zoomPhoto",
            "Album.pause", "Album.resume", "Album.back",
        ])
    #expect(album.allSatisfy { $0.path.nodePath == "Album" })
}
