import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageCore
import Testing
import UI

@testable import Agents

private actor HostResourceFixture: ModelResourceCapability {
    var calls: [String] = []
    func configureSpeech(recognition: Bool, synthesis: Bool) async throws { calls.append("speech") }
    func download(_ id: String, endpoint: String, allowsCellular: Bool) async throws { calls.append("download") }
    func cancel(_ id: String) async throws { calls.append("cancel") }
    func remove(_ id: String) async throws { calls.append("remove") }
}
@Test(.actionCatalog) func resourceCommandConsumesDirectCompletionWithoutFeedbackSubscription() async throws {
    let native = HostResourceFixture()
    let runtime = try await resourceRuntime(
        native, nonReturningPaths: ["Settings.Models.download"])
    try await runtime.perform(.download(id: "model", endpoint: "https://example.com", allowsCellular: false))
    #expect(await native.calls == ["download"])
    #expect(!runtime.agent.descriptor.executionContracts.contains(ExecutionFeedback.toolResultContract))
    await runtime.shutdown()
}
@Test(.actionCatalog) func resourceHostDispatchFailsWithoutReplayingNativeEffect() async throws {
    let native = HostResourceFixture()
    let runtime = try await resourceRuntime(
        native, missingPaths: ["Settings.Models.download"])
    do {
        try await runtime.perform(.download(id: "model", endpoint: "https://example.com", allowsCellular: false))
        Issue.record("Dispatch to a missing Tool must fail")
    } catch ApplicationControlIntentFailure.execution(let message) {
        #expect(message.contains("Unknown tool"))
    }
    #expect(await native.calls.isEmpty)
    try await runtime.perform(.cancel("model"))
    #expect(await native.calls == ["cancel"])
    #expect(await runtime.agent.status().queuedInputs == 0)
    await runtime.shutdown()
}
private actor HostPreferencesFixture: ModelResourcePreferencesCapability {
    var malformed = true
    func restoreSource() async throws -> ModelResourcePreferences {
        ModelResourcePreferences(endpoint: malformed ? "" : "https://example.com")
    }
    func saveSource(_ preferences: ModelResourcePreferences) async throws -> ModelResourcePreferences { preferences }
    func repair() { malformed = false }
}
@Test(.actionCatalog) func resourceHostMalformedFeedbackReleasesGateBeforeNextRequest() async throws {
    let native = HostResourceFixture()
    let preferences = HostPreferencesFixture()
    let runtime = try await resourceRuntime(native, preferences: preferences)
    do {
        _ = try await runtime.preferences(.restoreSource)
        Issue.record("Malformed preference feedback must fail")
    } catch ApplicationControlIntentFailure.execution(let message) {
        #expect(!message.isEmpty)
    }
    #expect(await native.calls.isEmpty)
    await preferences.repair()
    _ = try await runtime.preferences(.restoreSource)
    #expect(await native.calls == ["speech"])
    #expect(await runtime.agent.status().queuedInputs == 0)
    await runtime.shutdown()
}

private actor HeldHostBinding: ModelResourceCapability {
    nonisolated let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    var waiter: CheckedContinuation<Void, Never>?
    var count = 0
    func configureSpeech(recognition: Bool, synthesis: Bool) async throws {
        count += 1
        entered.continuation.yield(())
        await withCheckedContinuation { waiter = $0 }
    }
    func release() {
        waiter?.resume()
        waiter = nil
    }
    func download(_ id: String, endpoint: String, allowsCellular: Bool) async throws { throw CancellationError() }
    func cancel(_ id: String) async throws { throw CancellationError() }
    func remove(_ id: String) async throws { throw CancellationError() }
}
@Test(.actionCatalog) func resourceUIQueuesBindingWithoutReleasingActiveOwner() async throws {
    let native = HeldHostBinding()
    let runtime = try await resourceRuntime(native)
    var entries = native.entered.stream.makeAsyncIterator()
    let original = Task { try await runtime.perform(.configureSpeech(recognition: true, synthesis: false)) }
    _ = await entries.next()
    let next = Task { try await runtime.perform(.configureSpeech(recognition: false, synthesis: true)) }
    #expect(await native.count == 1)
    await native.release()
    try await original.value
    _ = await entries.next()
    #expect(await native.count == 2)
    await native.release()
    try await next.value
    #expect(await runtime.agent.status().queuedInputs == 0)
    await runtime.shutdown()
}

@Test(.actionCatalog) func resourceUIPauseClosesAdmissionAfterFailedRequest() async throws {
    let native = HostResourceFixture()
    let runtime = try await resourceRuntime(
        native, missingPaths: ["Settings.Models.download"])
    await #expect(throws: ApplicationControlIntentFailure.self) {
        try await runtime.perform(.download(id: "model", endpoint: "https://example.com", allowsCellular: false))
    }
    try await runtime.agent.pause()
    await #expect(throws: UIRequestError.unavailable) { try await runtime.perform(.cancel("model")) }
    #expect(await runtime.agent.status().lifecycle == .paused)
    #expect(await runtime.agent.status().queuedInputs == 0)
    #expect(await native.calls.isEmpty)
    await runtime.shutdown()
}
