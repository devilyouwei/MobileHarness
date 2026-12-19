import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import Synchronization
import UI

@State(fields: .reflected)
public struct SpeechStatus: ActionStateReflecting, Sendable, Equatable {
    public var capturing: Bool = false
    public var detecting: Bool = false
    public var recognizing: Bool = false
    public var synthesizing: Bool = false
    public var playing: Bool = false
    public var duplex: String = "unknown"
}

/// Endpoint lifetime is longer than any voice run. Retain only weak links back to run owners.
package final class SpeechEventNodes: Sendable {
    let detection: SpeechDetectionNode
    let recognition: SpeechRecognitionNode
    let synthesis: SpeechSynthesisNode
    let playback: SpeechPlaybackNode
    let runtime: SpeechRuntime
    let nativeFunctions: [ActionFunction]
    private let commands: Result<FunctionRegistry, any Error>
    package init() {
        let runtime = SpeechRuntime()
        self.runtime = runtime
        detection = SpeechDetectionNode(source: nil, runtime: runtime)
        playback = SpeechPlaybackNode(source: nil, runtime: runtime)
        synthesis = SpeechSynthesisNode(runtime: runtime)
        recognition = SpeechRecognitionNode(runtime: runtime)
        let functions = recognition.nodeFunctions + synthesis.nodeFunctions + detection.nodeFunctions
        nativeFunctions = functions
        commands = Result { try FunctionRegistry(definitions: functions) }
    }

    /// Only the voice owner can bind the in-process grant. These handlers manage their own queues
    /// and cannot claim scheduled resources through this direct path.
    func client<N: NodeNamespace>(_ node: N.Type, context: ActionExecutionContext, grant: any Sendable) -> NodeClient<N>
    {
        NodeClient { [commands] request, output in
            let function = try commands.get().definition(for: request.actionPath)
            guard try function.requiredResources(for: request).isEmpty else { throw NodeError.unsupported }
            let invocation = FunctionInvocation(
                call: request, context: context, executionID: UUID().uuidString,
                results: output, attachment: grant)
            return try await FunctionExecutor.perform(invocation, definition: function)
        }
    }
    func setDuplex(_ full: Bool) { runtime.update { $0.duplex = full ? "full" : "half" } }
}

final class SpeechRuntime: Sendable {
    struct Bindings: Sendable {
        weak var root: SpeechActionApp?
        weak var input: SpeechInputSession?
        weak var output: SpeechSynthesisQueue?
        var inputSource: String?
        var ticket = UUID()
        var recognitionTurn: String?
        var listening = SpeechActions.ListeningPolicy(enabled: false, paused: false, revision: 0)
        var status = SpeechStatus()
    }
    let bindings = Mutex(Bindings())
    var listening: SpeechActions.ListeningPolicy { bindings.withLock { $0.listening } }

    /// A native stop invalidates pending gestures even before capture starts.
    @MainActor func retireListening() -> SpeechActions.ListeningPolicy? {
        let (root, policy) = bindings.withLock { state -> (SpeechActionApp?, SpeechActions.ListeningPolicy?) in
            state.ticket = UUID()
            state.recognitionTurn = nil
            guard state.listening.enabled else { return (nil, nil) }
            state.listening = .init(enabled: false, paused: false, revision: state.listening.revision + 1)
            return (state.root, state.listening)
        }
        if let policy { root?.applied(policy) }
        return policy
    }

    @MainActor func commit(_ enabled: Bool?, ticket: UUID? = nil) throws -> SpeechActions.ListeningPolicy {
        let (root, policy) = try bindings.withLock { state in
            if let ticket {
                guard state.ticket == ticket, state.input != nil else { throw ActionHostError.scopeClosed }
            } else {
                state.ticket = UUID()
            }
            let old = state.listening
            let intent = enabled ?? !old.enabled
            let next = SpeechActions.ListeningPolicy(
                enabled: intent, paused: intent && old.paused,
                revision: old.revision + 1)
            state.listening = next
            return (state.root, next)
        }
        root?.applied(policy)
        return policy
    }

    func notify(_ policy: SpeechActions.ListeningPolicy?, userInitiated: Bool) async {
        guard let policy else { return }
        let target = bindings.withLock { $0.listening.revision == policy.revision ? $0.input : nil }
        await target?.listeningChanged(policy, userInitiated: userInitiated)
    }

    @MainActor func hold(_ paused: Bool) {
        let change = bindings.withLock { state -> (SpeechActionApp?, SpeechActions.ListeningPolicy)? in
            let old = state.listening
            guard old.enabled, old.paused != paused else { return nil }
            state.listening = .init(enabled: true, paused: paused, revision: old.revision)
            return (state.root, state.listening)
        }
        if let (root, policy) = change { root?.applied(policy) }
    }

    var status: SpeechStatus { bindings.withLock { $0.status } }
    func update(_ change: (inout SpeechStatus) -> Void) {
        let publication = bindings.withLock { value -> (SpeechActionApp, SpeechStatus)? in
            let old = value.status
            change(&value.status)
            guard old != value.status, let root = value.root else { return nil }
            return (root, value.status)
        }
        if let (root, value) = publication { root.publish(value) }
    }
    func recordingInput(_ invocation: any FunctionInput, fileID: UUID) throws -> SpeechInputSession {
        try bindings.withLock {
            guard invocation.context.source == $0.inputSource, let input = $0.input,
                let access = invocation.attachment as? SpeechRecordingAccess, access.fileID == fileID
            else { throw ActionHostError.unauthorized }
            return input
        }
    }
    func input(_ invocation: any FunctionInput) throws -> SpeechInputSession {
        try bindings.withLock {
            guard invocation.context.source == $0.inputSource,
                let session = $0.input, invocation.attachment as? SpeechInputSession === session
            else { throw ActionHostError.unauthorized }
            return session
        }
    }
}

@Node(path: "Speech", doc: "Speech")
public final class SpeechActionApp: CapabilityModule, CompiledActionApp {

    static func bind(
        ui: UIContainer?,
        listening: (any SpeechListeningCapability)?,
        playback: any SpeechPlaybackCapability,
        listeningGesture: (any SpeechListeningGestureCapability)?,
        detection: (any AudioDetectionCapability)?, events: SpeechEventNodes? = nil
    ) -> ActionAppBinding {
        .init(
            SpeechActionApp.self,
            [
                SpeechActionApp(
                    detection: ui.map { SpeechDetection(ui: $0) },
                    listener: SpeechListener(listening: listening),
                    player: SpeechPlayer(playback: playback),
                    nativeGesture: listeningGesture,
                    nativeDetection: detection, events: events)
            ])
    }

    private let events: SpeechEventNodes?
    @Event("listeningChanged") private var listeningChanged: Event<SpeechActions.ListeningPolicy>
    @Event("speakingChanged") private var speakingChanged: Event<SpeakingPolicySnapshot>
    @Event("statusChanged", delivery: .latest) private var statusChanged: Event<SpeechStatus>
    func publish(_ status: SpeechStatus) { statusChanged.emit(status) }
    func applied(_ policy: SpeechActions.ListeningPolicy) { listeningChanged.emit(policy) }
    public var appEvents: [BoundNodeEvent] {
        guard let events else { return nodeEvents.filter { $0.path == Speech.Events.speakingChanged.path } }
        return nodeEvents + detection.nodeEvents
            + playback.nodeEvents + events.recognition.nodeEvents
            + events.synthesis.nodeEvents
    }
    @State(name: "status")
    public var status: SpeechStatus { events?.runtime.status ?? .init() }

    private let detection: SpeechDetectionNode
    private let listenerSource: SpeechListener?
    private let playback: SpeechPlaybackNode
    private let nativeGesture: (any SpeechListeningGestureCapability)?
    private let nativeDetection: (any AudioDetectionCapability)?
    init(
        detection: SpeechDetection? = nil,
        listener: SpeechListener? = nil,
        player: SpeechPlayer? = nil,
        nativeGesture: (any SpeechListeningGestureCapability)? = nil,
        nativeDetection: (any AudioDetectionCapability)? = nil, events: SpeechEventNodes? = nil
    ) {
        self.events = events
        self.detection = events?.detection ?? SpeechDetectionNode(source: detection)
        events?.detection.bind(detection)
        self.listenerSource = listener
        self.playback = events?.playback ?? SpeechPlaybackNode(source: player)
        events?.playback.bind(player)
        self.nativeGesture = nativeGesture
        self.nativeDetection = nativeDetection
        events?.runtime.bindings.withLock { $0.root = self }
    }

    public static var childDefinitions: [ActionNodeDefinition] {
        [
            SpeechPlaybackNode.nodeDefinition, SpeechDetectionNode.nodeDefinition,
            SpeechRecognitionNode.nodeDefinition, SpeechSynthesisNode.nodeDefinition,
        ]
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "setListening", "update": return listenerSource != nil
            default: return true
            }
        } + playback.definitions + (events?.nativeFunctions ?? [])
    }

    @Action(name: "prepare", native: true, kind: .state, timeout: .seconds(5))
    public func prepare(_ input: any FunctionInput, pressed: Bool) async throws {
        guard let nativeGesture else { throw SpeechActionError.listeningUnavailable }
        try await nativeGesture.prepareListening(pressed: pressed, invocation: input)
    }

    @Action(name: "runDetection", native: true, timeout: .seconds(120))
    public func runDetection(_ input: any FunctionInput) async throws {
        try ActionArguments(input.call).validateAllowedKeys([])
        guard let nativeDetection else { throw SpeechActionError.listeningUnavailable }
        try await nativeDetection.runDetection(invocation: input)
    }

    @Action(
        name: "update", native: true,
        parameters: [
            .init("intent"), .init("ticket"),
            .init("cue", required: false), .init("volume", type: .number, required: false),
            .init("hapticStyle", required: false), .init("hapticIntensity", type: .number, required: false),
        ], timeout: .seconds(90))
    public func update(_ input: any FunctionInput) async throws {
        guard let listenerSource else { throw SpeechActionError.listeningUnavailable }
        try await listenerSource.update(input)
    }

    public var appStates: [BoundAppState] {
        nodeStates.compactMap { state in
            if state.declaration.path == Self.statusState.declaration.path { return events == nil ? nil : state }
            if state.declaration.path == Self.speakingState.declaration.path {
                return state
            }
            return listenerSource == nil ? nil : state
        }
            + (events == nil
                ? detection.appStates.filter { $0.declaration.path.function == "status" } : detection.appStates)
            + (events.map {
                $0.recognition.nodeStates.filter {
                    $0.declaration.path != SpeechRecognitionNode.transcriptState.declaration.path
                } + $0.synthesis.nodeStates + playback.nodeStates
            } ?? [])
    }

    @State(
        name: "speaking", scope: .shared,
        type: .object([
            .init(name: "enabled", doc: "", type: .boolean),
            .init(name: "wakeCondition", doc: "", type: .optional(.string)),
        ]))
    public let speaking: StateField<SpeakingPolicySnapshot> = .init { .init(enabled: true, wakeCondition: nil) }

    @Action(name: "setSpeaking")
    public func setSpeaking(
        _ state: ActionStateContext, enabled: Bool, wakeCondition: String?
    ) async throws {
        let condition = try SpeakingPolicyTransition.wakeCondition(wakeCondition, enabled: enabled)
        try await applySpeaking(state, enabled: enabled, condition: condition)
    }

    @MainActor private func applySpeaking(_ state: ActionStateContext, enabled: Bool, condition: String?) async throws {
        let input = try state.input()
        let key = Requests.States.speaking
        guard let directory = input.stateDirectory, let gate = try SpeechGate.installed(in: directory, key: key) else {
            throw NodeError.unavailable
        }
        let changed = try await gate.change(state, key: key) { previous in
            SpeakingPolicyTransition.project(enabled: enabled, condition: condition, previous: previous)
        }
        if let changed { speakingChanged.emit(changed) }
    }

    @State(
        name: "listening", scope: .shared,
        type: .object([
            .init(name: "enabled", doc: "", type: .boolean),
            .init(name: "paused", doc: "", type: .boolean),
            .init(name: "revision", doc: "", type: .integer),
        ]))
    public func listening() async throws -> SpeechActions.ListeningPolicy {
        guard let listenerSource else { throw SpeechActionError.listeningUnavailable }
        return try await listenerSource.listeningPolicy()
    }

    @Action(
        name: "setListening", parameters: [.init("enabled", type: .boolean)], kind: .finite, timeout: .seconds(90))
    public func setListening(invocation: any FunctionInput) async throws {
        guard let listenerSource else { throw SpeechActionError.listeningUnavailable }
        try await listenerSource.setListening(invocation)
    }
}
