import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import ModelKit
import Synchronization
import Testing

@testable import Actions
@testable import Agents

/// Test-only deterministic capability; production Assistant always requires an injected model.
struct FixedTextChat: ChatCapability {
    var text = "Test reply"
    var usage: ChatTokenUsage?
    var availability: CapabilityAvailability { .available }
    func chat(_ request: ChatRequest) throws -> InferenceSession<ChatEvent> {
        let pair = InferenceSession<ChatEvent>.make(
            context: request.context, limits: try StreamLimits(), estimatedBytes: { $0.estimatedBytes })
        try pair.emitter.yield(.text(text))
        if let usage { try pair.emitter.yield(.usage(usage)) }
        try pair.emitter.yield(.finished(.stop))
        pair.emitter.finish()
        return pair.session
    }
}

struct FixtureCameraFact: Codable, Sendable {
    var enabled = false
    var running = false
    var selectedFacing = "front"
    var busy = false
    var needsSettings = false
    var displayedMediaID: String?
    var savedMediaID: String?

}
final class FixtureFactCell<Value: Sendable>: Sendable {
    private let memory: Mutex<Value>
    init(_ value: Value) { memory = Mutex(value) }
    func read() -> Value { memory.withLock { $0 } }
    func update(_ change: (inout Value) -> Void) { memory.withLock { change(&$0) } }
}
final class PublicStateFixtureOwner: Sendable {
    let camera: FixtureFactCell<FixtureCameraFact>
    let application = FixtureFactCell(["scene": "active", "modelPreparation": "idle"])
    init(ready: Bool = false) { camera = FixtureFactCell(FixtureCameraFact(enabled: ready, running: ready)) }
    func promptRegistry() throws -> AgentPromptRegistry { try fixturePromptRegistry(states: states()) }
    func states() -> [BoundAppState] {
        [
            fixtureState("Camera.presentation", schema: .object([])) { [camera] in camera.read() },
            fixtureState("Speech.listening", schema: .object([])) {
                SpeechActions.ListeningPolicy(enabled: false, paused: false, revision: 0)
            },
            fixtureState("Device.clock", schema: .map(.string)) {
                ["localDateTime": "2026-10-25T12:00:00+08:00", "weekday": "Sunday", "timeZone": "Asia/Shanghai"]
            },
            fixtureState("Device.battery", schema: .number) { 0.75 },
            ReadOnlyAppState<Void>(
                path: ActionIdentifier(path: "Camera.preview")!, doc: "Current synthetic capture.",
                schema: .array(.image)
            ) { [camera] _ in
                guard let id = camera.read().displayedMediaID else { return .init(facts: Data("[]".utf8)) }
                return .init(
                    facts: try JSONEncoder().encode([id]),
                    images: [
                        .init(
                            id: id, mimeType: "image/png", width: 1, height: 1,
                            data: try #require(
                                Data(
                                    base64Encoded:
                                        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOY0FAAAAMkAYF793FNAAAAAElFTkSuQmCC"
                                )))
                    ])
            }.bound(to: ()),
        ]
    }
}
func publicPromptRegistry() throws -> AgentPromptRegistry { try PublicStateFixtureOwner().promptRegistry() }

/// Uses the compiled App declarations, with in-memory effects supplied by each fixture.
func fixtureActionAssembly(
    states: [BoundAppState] = [], overrides: [ActionFunction] = [],
    perform: @escaping ActionCompletionHandler = { _ in .completed }
) throws -> BehaviorAssembly {
    let fallbackStates: [BoundAppState] = [
        try #require(SpeechActionApp().appStates.first { $0.declaration.path == Speech.States.speaking.path }),
        fixtureState("Device.clock", schema: .map(.string)) {
            ["localDateTime": "2026-10-25T12:00:00+08:00", "weekday": "Sunday", "timeZone": "Asia/Shanghai"]
        },
    ]
    let declared = Set(states.map(\.declaration.path))
    let installedStates = states + fallbackStates.filter { !declared.contains($0.declaration.path) }
    let contextPaths = Set(SystemActionApp.contextCommands.map(\.path))
    let implementations = Dictionary(uniqueKeysWithValues: overrides.map { ($0.path, $0) })
    let functions = CapabilityModules.declarations.filter { !contextPaths.contains($0.path) }.map { declaration in
        implementations[declaration.path]
            ?? ActionFunction(
                path: declaration.path, declaration: declaration, displayName: declaration.path.description,
                kind: .finite, completion: "Synthetic test result.", completing: perform)
    }
    return try BehaviorAssembly(
        capabilityModules: [FixtureActionModule(definitions: functions, appStates: installedStates)])
}

private struct FixtureActionModule: CapabilityModule {
    let definitions: [ActionFunction]
    let appStates: [BoundAppState]
}

func fixtureAssistantRegistry(loading paths: [String] = []) throws -> CapabilityRegistry {
    let directory = try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
    let startup = try AgentConfigurations.promptConfiguration(named: "Assistant").startup
    let view = try directory.project(ActionCapabilitySelection(startup + paths))
    let catalog = try CapabilityRegistry(
        actions: view.declarations.map { .init(alias: $0.path.description, declaration: $0) })
    return try AssistantAgent.runtimeCapabilities(catalog)
}

/// Required apps are presented to every role, standing in for a host that always shows them.
func fixturePromptRegistry(states: [BoundAppState] = [], requiredApps: Set<String> = []) throws
    -> AgentPromptRegistry
{
    let assembly = try fixtureActionAssembly(states: states)
    let context = try AgentPromptRegistry(
        fixtureCapabilityTree(
            ActionCapabilityDirectory(root: CapabilityModules.tree(for: assembly, requiredApps: requiredApps))))
    return context
}

/// Synthetic App states use the production Actions tree rather than independent Agent producers.
func fixtureState<Value: Encodable & Sendable>(
    _ path: String, schema: ActionStateSchema,
    read: @escaping @Sendable () throws -> Value
) -> BoundAppState {
    let state = ReadOnlyAppState<Void>(
        path: ActionIdentifier(path: path)!, doc: "Synthetic test observation.", schema: schema
    ) {
        _ in
        .init(facts: try JSONEncoder().encode(read()))
    }.bound(to: ())
    return Value.self == SpeakingPolicySnapshot.self ? state.reading { try read() } : state
}
func fixtureAppContext(states: [BoundAppState]) throws -> AgentPromptRegistry {
    var states = states
    if !states.contains(where: { $0.declaration.path.description == "Speech.speaking" }) {
        states.append(
            fixtureState("Speech.speaking", schema: .object([])) {
                SpeakingPolicySnapshot(enabled: true, wakeCondition: nil)
            })
    }
    let apps = Set(states.map { $0.declaration.path.domain }).sorted()
    let children = try apps.map { app in
        try ActionCapabilityNode(
            path: app, summary: "Synthetic " + app,
            children: ActionCapabilityNode.modules(
                for: app, actions: [], states: states.filter { $0.declaration.path.domain == app }))
    }
    let context = try AgentPromptRegistry(
        fixtureCapabilityTree(
            ActionCapabilityDirectory(
                root: .init(path: "", summary: "System", children: children, requiredChildren: Set(apps)))))
    return context
}

/// Synthetic directories have no host lifecycle. Activate their installation for typed reads.
func fixtureCapabilityTree(_ directory: ActionCapabilityDirectory) -> CapabilityTree {
    let tree = CapabilityTree(
        directory: directory,
        invoke: { request, output, _, _ in
            try await fixtureSpeakingAction(request, in: directory, results: output)
        })
    tree.activate()
    return tree
}

/// Execute the actual Speech handler in synthetic directories without a scheduler.
@discardableResult
func fixtureSpeakingAction(
    _ request: FunctionRequest, in directory: ActionCapabilityDirectory,
    results: any FunctionReporting = ActionReportStore(), envelope: OutputEnvelope? = nil
) async throws -> ActionCompletion {
    guard request.actionPath == SpeechActionApp.setSpeakingDeclaration.path,
        let function = SpeechActionApp().definitions.first(where: { $0.path == request.actionPath })
    else { throw NodeError.unsupported }
    let context = envelope?.executionContext ?? ActionExecutionContext(source: "", sessionID: "", inputID: "host")
    var input = FunctionInvocation(
        call: request, context: context, executionID: UUID().uuidString,
        results: results,
        executionOwner: envelope.map {
            ExecutionOwner(
                endpoint: $0.source.rawValue,
                incarnation: "fixture", sessionID: $0.sessionID)
        })
    input.stateDirectory = directory
    let state = ActionStateContext(input)
    input.stateContext = state
    defer { state.close() }
    return try await FunctionExecutor.perform(input, definition: function)
}
