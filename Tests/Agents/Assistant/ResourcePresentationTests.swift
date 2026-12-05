import Actions
import AgentCore
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageCore
import Testing
import UI

@testable import Agents

private enum PresentationFixtureError: Error { case queryFailure }
private actor PresentedInventoryFixture: ModelResourceInventoryCapability {
    var reads = 0
    var fails = false
    var large = false
    func useLargeInventory() { large = true }
    func failNext() { fails = true }
    func snapshotResources() throws -> [ModelResourceFact] {
        reads += 1
        if fails {
            fails = false
            throw PresentationFixtureError.queryFailure
        }
        if large {
            return (0..<22).map { index in
                .init(
                    id: index == 0 ? "nemotron" : "model\(index)", name: String(repeating: "a", count: 256),
                    revision: String(repeating: "b", count: 512), license: String(repeating: "c", count: 512),
                    bytes: 100, completedBytes: 42, phase: .installed, failure: String(repeating: "d", count: 1024))
            }
        }
        return [.init(id: "nemotron", name: "ASR", bytes: 100, completedBytes: 42, phase: .installed)]
    }
}
@Test(.actionCatalog) @MainActor func inventoryFailureReturnsToCallerAndAFollowingRefreshRecovers() async throws {
    let inventory = PresentedInventoryFixture()
    let runtime = try await resourceRuntime(UnusedModelResourceCapability(), inventory: inventory)
    try await runtime.prepareForInteraction()
    await inventory.failNext()
    await #expect(throws: (any Error).self) { try await runtime.resources.refreshInventory() }
    #expect(runtime.resources.state.error != nil)
    try await runtime.resources.refreshInventory()
    #expect(runtime.resources.state.error == nil)
    #expect(runtime.resources.state.items.map(\.id) == ["nemotron"])
    #expect(await inventory.reads == 2)
    await runtime.shutdown()
}

@Test(.actionCatalog) func resourceQueryReturnsLargeInventoryWithoutPuttingItInCallArguments()
    async throws
{
    let inventory = PresentedInventoryFixture()
    await inventory.useLargeInventory()
    let runtime = try await resourceRuntime(
        UnusedModelResourceCapability(), inventory: inventory)
    let raw = try await runtime.inventory()
    #expect(raw.utf8.count > 48 * 1024)
    #expect(try ModelResourceInventory.decode(raw).items.count == 22)
    #expect(await inventory.reads == 1)
    await runtime.shutdown()
}

private actor SupersededInventoryGate: ModelResourceInventoryCapability {
    let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let released = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private(set) var reads = 0
    func release() { released.continuation.finish() }
    func snapshotResources() async throws -> [ModelResourceFact] {
        reads += 1
        if reads == 1 {
            started.continuation.yield(())
            for await _ in released.stream { break }
            try Task.checkCancellation()
        }
        return [.init(id: "d3-edge", name: "Read result", bytes: 1, completedBytes: 1, phase: .installed)]
    }
}

@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func supersededResourceRefreshFinishesThroughGatewayWithoutErrorPresentation() async throws {
    let inventory = SupersededInventoryGate()
    let runtime = try await resourceRuntime(UnusedModelResourceCapability(), inventory: inventory)
    try await runtime.prepareForInteraction()
    let state = runtime.resources.state
    let refresh = Task { try await runtime.resources.refreshInventory() }
    var starts = await inventory.started.stream.makeAsyncIterator()
    await starts.next()
    let current = state.beginRefresh()
    #expect(state.applySnapshot(.init(items: [], installedGroups: []), generation: current))
    // Simulate returning home while a previous resource refresh is still being read.
    runtime.ui.navigation.presentation.show(nil)
    await inventory.release()
    _ = try await refresh.value
    #expect(state.items.isEmpty && state.error == nil)
    #expect(await runtime.agent.status().queuedInputs == 0)
    _ = try await runtime.resources.refreshInventory()
    #expect(state.items.map(\.id) == ["d3-edge"] && state.error == nil)
    #expect(await inventory.reads == 2)
    await runtime.shutdown()
}
