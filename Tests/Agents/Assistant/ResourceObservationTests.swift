import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import PlatformKit
import StorageCore
import Synchronization
import Testing
import UI

@testable import Agents

private actor ObservationInventory: ModelResourceInventoryCapability {
    var reads = 0
    var progress: Int64 = 10
    func setProgress(_ value: Int64) { progress = value }
    func snapshotResources() -> [ModelResourceFact] {
        reads += 1
        return [.init(id: "nemotron", name: "ASR", bytes: 100, completedBytes: progress, phase: .downloading)]
    }
}
@Test(.actionCatalog, .timeLimit(.minutes(1))) @MainActor
func roleOwnedArtifactSubscriptionUsesObservationProvenanceAndPresentsEachRevision() async throws {
    let ui = UIContainer()
    try ui.start()
    let changes = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let resumedChanges = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let sources = Mutex([
        ModelKit.StateSignalListener(
            producer: "fixture.resources", generation: UUID(), stream: changes.stream,
            detach: { changes.continuation.finish() }),
        ModelKit.StateSignalListener(
            producer: "fixture.resources", generation: UUID(), stream: resumedChanges.stream,
            detach: { resumedChanges.continuation.finish() }),
    ])
    let applied = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    var snapshots = applied.stream.makeAsyncIterator()
    ui.modelResources.state.didApplySnapshot = { applied.continuation.yield(()) }
    defer { applied.continuation.finish() }
    let failures = Mutex<[String]>([])
    let inventory = ObservationInventory()
    let runtime = try await resourceRuntime(
        UnusedModelResourceCapability(), inventory: inventory,
        uiResources: ui.modelResources,
        resourceChanges: {
            try sources.withLock {
                guard !$0.isEmpty else { throw UIRequestError.unavailable }
                return $0.removeFirst()
            }
        },
        observationFailure: { error in failures.withLock { $0.append(String(describing: error)) } })
    try await runtime.prepareForInteraction()
    await runtime.agent.setResourceObservationForeground(true)
    changes.continuation.yield(1)
    _ = await snapshots.next()
    #expect(await inventory.reads == 1)
    #expect(ui.modelResources.state.items.first?.progress == 0.1)
    #expect(failures.withLock { $0.isEmpty })
    await inventory.setProgress(80)
    changes.continuation.yield(2)
    _ = await snapshots.next()
    #expect(await inventory.reads == 2)
    #expect(ui.modelResources.state.items.first?.progress == 0.8)
    #expect(failures.withLock { $0.isEmpty })
    try await runtime.agent.pause()
    try await runtime.agent.resume()
    resumedChanges.continuation.yield(1)
    _ = await snapshots.next()
    #expect(await inventory.reads == 3)
    #expect(ui.modelResources.state.items.first?.progress == 0.8)
    #expect(failures.withLock { $0.isEmpty })
    await runtime.shutdown()
    changes.continuation.finish()
    resumedChanges.continuation.finish()
    await ui.stop()
}
