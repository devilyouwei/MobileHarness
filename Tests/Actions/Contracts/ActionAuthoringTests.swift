import Actions
import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import StorageCache
import StorageCore
import StorageFiles
import Testing

@testable import Agents

private actor SpeechEntryProbe {
    private(set) var ids: [SpeechPlaybackSource] = []
    func accept(_ id: SpeechPlaybackSource) { ids.append(id) }
}
private func authoringInvocation(_ parameters: [String: String]) -> ActionInvocation {
    ActionInvocation(
        source: .assistant,
        input: AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("test")),
        call: ActionCall(
            actionPath: ActionPath(domain: "Speech", module: "Playback", function: "speak"), channel: "Voice",
            parameters: parameters))
}

@Test(.actionCatalog) func speechEntryRejectsInvalidTransportBeforeInvokingPlayback() async throws {
    let probe = SpeechEntryProbe()
    let id = UUID().uuidString
    for parameters in [
        [:], ["fileID": id, "audioID": id], ["fileID": "invalid"], ["audioID": "invalid"],
        ["audioID": id, "text": "hidden synthesis"],
        ["audioID": String(repeating: "a", count: 37)],
    ] {
        await #expect(throws: SpeechActionError.missingAudio) {
            try await SpeechActions.speak(invocation: authoringInvocation(parameters)) { id, _ in await probe.accept(id)
            }
        }
    }
    #expect(await probe.ids.isEmpty)
    try await SpeechActions.speak(invocation: authoringInvocation(["audioID": id])) { id, _ in
        await probe.accept(id)
    }
    try await SpeechActions.speak(invocation: authoringInvocation(["fileID": id])) { source, _ in
        await probe.accept(source)
    }
    #expect(await probe.ids == [.cached(id), .file(try #require(UUID(uuidString: id)))])
}

@Test func persistentAudioPlaysFromTheBeginningOnEachCall() async throws {
    let files = try MemoryFileStore()
    let id = UUID()
    let samples = Data(repeating: 0x30, count: 65540)
    try await PersistentAudioFile(samples: samples, sampleRate: 24000).write(id, to: files)
    let player = SpeechPlayback(store: AudioCache())
    for _ in 0..<2 {
        try await player.play(fileID: id, files: files, invocation: authoringInvocation(["fileID": id.uuidString])) {
            stream, _ in
            var bytes = Data()
            while let frame = try await stream.next() {
                #expect(frame.format.sampleRate == 24000)
                bytes.append(frame.data)
            }
            #expect(bytes == samples)
        }
    }
}

private enum AuthoringFailure: Error { case device }
@Test(.actionCatalog) func speechEntryPreservesDependencyFailureAndPostEffectCancellation() async throws {
    let invocation = authoringInvocation(["audioID": UUID().uuidString])
    await #expect(throws: AuthoringFailure.self) {
        try await SpeechActions.speak(invocation: invocation) { _, _ in throw AuthoringFailure.device }
    }
    let probe = SpeechEntryProbe()
    let task = Task {
        try await SpeechActions.speak(invocation: invocation) { id, _ in
            await probe.accept(id)
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await probe.ids.count == 1)
}

private struct UnifiedAuthoringToolModule: ToolModule {
    let definitions: [ActionBinding]
}

private enum UnifiedAuthoringFixture {
    @Action(
        domain: "Fixture", module: "Control", title: "Shared native value",
        resources: [.init(rawValue: "fixtureResource")], timeout: .seconds(2))
    public static func shared() {}
}

@Test(.actionCatalog) func unifiedActionAttributeExecutesOneNativeHandlerThroughBothProtocols() async throws {
    let definition = ActionBinding(
        function: UnifiedAuthoringFixture.sharedDefinition(completing: { invocation in
            .value(try ActionArguments(invocation.call.parameters).requiredString("value", maximumUTF8Bytes: 32))
        }), protocols: [.action, .tool], executionPolicy: .direct, directResultPolicy: .returning
    )
    let actionRegistry = try ActionRegistry(definitions: [definition])
    let nativeRegistry = try ToolRegistry(modules: [UnifiedAuthoringToolModule(definitions: [definition])])
    let input = AgentInput(
        id: UUID().uuidString, sessionID: UUID().uuidString, payload: .event("authoring"))
    let invocation = ActionInvocation(
        source: .assistant, input: input,
        call: ActionCall(
            actionPath: .init(domain: "Fixture", module: "Control", function: "shared"), channel: "Fixture",
            parameters: ["value": "same outcome"]))
    let scheduled = try await ActionExecutor(registry: actionRegistry).execute(invocation)
    let native = try #require(
        try await ToolExecutor(registry: nativeRegistry).execute(
            ToolRequest(
                id: UUID().uuidString, toolPath: "Fixture.Control.shared",
                arguments: ["value": "same outcome"]),
            context: invocation.context))
    #expect(scheduled == .value("same outcome"))
    #expect(native.completion == scheduled && native.value == "same outcome")
    #expect(definition.protocols == [.action, .tool])
    #expect(definition.resources == [.init(rawValue: "fixtureResource")])
    #expect(definition.timeout == .seconds(2))
}

private actor ListeningEntryProbe: SpeechListeningCapability {
    private(set) var enabled: [Bool] = []
    let failure: Bool
    init(failure: Bool = false) { self.failure = failure }
    func setListening(enabled: Bool, invocation: any FunctionInput) throws {
        if failure { throw AuthoringFailure.device }
        self.enabled.append(enabled)
    }
    func updateListening(
        enabled: Bool, paused: Bool, revision: UInt64, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput
    ) throws { throw AuthoringFailure.device }
}

@Test(.actionCatalog) func listeningActionsRejectPolicyArgumentsAndPreserveFailuresAndCancellation() async throws {
    let probe = ListeningEntryProbe()
    for parameters in [["enabled": "true"], ["revision": "1"], ["paused": "false"]] {
        await #expect(throws: ActionArguments.ValidationError.self) {
            try await SpeechActions.startListening(invocation: authoringInvocation(parameters), using: probe)
        }
        await #expect(throws: ActionArguments.ValidationError.self) {
            try await SpeechActions.stopListening(invocation: authoringInvocation(parameters), using: probe)
        }
    }
    #expect(await probe.enabled.isEmpty)
    let input = authoringInvocation([:])
    try await SpeechActions.startListening(invocation: input, using: probe)
    try await SpeechActions.stopListening(invocation: input, using: probe)
    #expect(await probe.enabled == [true, false])
    await #expect(throws: AuthoringFailure.self) {
        try await SpeechActions.stopListening(invocation: input, using: ListeningEntryProbe(failure: true))
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await SpeechActions.startListening(invocation: input, using: probe)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await probe.enabled == [true, false])
}
