import FunctionContracts
import Testing

@Test @MainActor func stateObservationCoalescesFromMultipleOwnersAndCancels() async throws {
    let first = ActionStateChanges()
    let second = ActionStateChanges()
    let readOnly = ReadOnlyAppState<Void>(
        path: .init(domain: "Example", module: "", function: "passive"), doc: "", schema: .string
    ) { _ in
        Issue.record("Observing called a State reader")
        return .init(facts: .init())
    }
    let one = ReadOnlyAppState<Void>(
        path: .init(domain: "Example", module: "", function: "one"), doc: "", schema: .string, read: readOnly.read
    ).bound(to: ()).observing(first)
    let two = ReadOnlyAppState<Void>(
        path: .init(domain: "Example", module: "", function: "two"), doc: "", schema: .string, read: readOnly.read
    ).bound(to: ()).observing(second)
    let shared = ReadOnlyAppState<Void>(
        path: .init(domain: "Example", module: "", function: "shared"), doc: "", schema: .string, read: readOnly.read
    ).bound(to: ()).observing(first)
    let app = try ActionCapabilityNode(
        path: "Example", summary: "", states: [one, two, shared, readOnly.bound(to: ())])
    let root = try ActionCapabilityNode(path: "", summary: "", children: [app])
    let directory = try ActionCapabilityDirectory(root: root)
    let registry = ActionStateObservationRegistry()
    let missing = ActionIdentifier(domain: "Example", module: "", function: "missing")
    #expect(throws: ActionStateObservationError.unknownState(missing)) {
        try registry.observe([one.declaration.path, missing], in: directory)
    }
    #expect(throws: ActionStateObservationError.stateNotObservable(readOnly.declaration.path)) {
        try registry.observe([readOnly.declaration.path], in: directory)
    }

    let observation = try registry.observe(
        [one.declaration.path, shared.declaration.path, two.declaration.path], in: directory)
    var events = observation.changes.makeAsyncIterator()
    first.publish()
    second.publish()
    first.publish()
    #expect(await events.next() == 3)
    #expect(observation.revision == 3)
    observation.cancel()
    observation.cancel()
    second.publish()
    #expect(observation.isCancelled && observation.revision == 3)
    #expect(await events.next() == nil)

    let stopped = try registry.observe([one.declaration.path], in: directory)
    registry.cancelAll()
    #expect(stopped.isCancelled)
}
