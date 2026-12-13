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
    package init() {
        let runtime = SpeechRuntime()
        self.runtime = runtime
        detection = SpeechDetectionNode(source: nil, runtime: runtime)
        playback = SpeechPlaybackNode(source: nil, runtime: runtime)
        synthesis = SpeechSynthesisNode(runtime: runtime)
        recognition = SpeechRecognitionNode(runtime: runtime)
    }
    func setDuplex(_ full: Bool) { runtime.update { $0.duplex = full ? "full" : "half" } }
}

final class SpeechRuntime: Sendable {
    struct Bindings: Sendable {
        weak var root: SpeechActionApp?
        weak var input: SpeechInputSession?
        weak var output: SpeechSynthesisQueue?
        var inputSource: String?
        var session: String?
        var status = SpeechStatus()
    }
    let bindings = Mutex(Bindings())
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
    func input(_ invocation: any FunctionInput) throws -> SpeechInputSession {
        try bindings.withLock {
            guard invocation.context.source == $0.inputSource,
                invocation.context.sessionID == $0.session, let session = $0.input
            else { throw ActionHostError.unauthorized }
            return session
        }
    }
}

@Node(path: "Speech", doc: "Speech")
public final class SpeechActionApp: CapabilityModule, CompiledActionApp {

    static func bind(
        speaking: (any SpeakingPolicyAccess)?,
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
                    speaking: speaking, detection: ui.map { SpeechDetection(ui: $0) },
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
        guard let events else { return [] }
        return nodeEvents + detection.nodeEvents + playback.nodeEvents + events.recognition.nodeEvents
            + events.synthesis.nodeEvents
    }
    @State(name: "status")
    var status: SpeechStatus { events?.runtime.status ?? .init() }

    private let policy: (any SpeakingPolicyAccess)?
    private let detection: SpeechDetectionNode
    private let listenerSource: SpeechListener?
    private let playback: SpeechPlaybackNode
    private let nativeGesture: (any SpeechListeningGestureCapability)?
    private let nativeDetection: (any AudioDetectionCapability)?
    init(
        speaking: (any SpeakingPolicyAccess)? = nil,
        detection: SpeechDetection? = nil,
        listener: SpeechListener? = nil,
        player: SpeechPlayer? = nil,
        nativeGesture: (any SpeechListeningGestureCapability)? = nil,
        nativeDetection: (any AudioDetectionCapability)? = nil, events: SpeechEventNodes? = nil
    ) {
        self.events = events
        self.policy = speaking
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
            function.path == Self.setSpeakingDeclaration.path ? policy != nil : listenerSource != nil
        } + playback.definitions
            + (events.map { $0.recognition.nodeFunctions + $0.synthesis.nodeFunctions + detection.nodeFunctions } ?? [])
            + [
                SpeechListeningOperation.prepareListeningFunction(
                    using: nativeGesture ?? UnavailableListeningGesture()),
                SpeechDetectionOperation.detectionFunction(using: nativeDetection ?? UnavailableAudioDetection()),
            ] + (listenerSource.map { [$0.updateFunction] } ?? [])
    }

    public var appStates: [BoundAppState] {
        nodeStates.compactMap { state in
            if state.declaration.path == Self.statusState.declaration.path { return events == nil ? nil : state }
            if state.declaration.path == Self.speakingState.declaration.path {
                guard let policy else { return nil }
                return policy.speakingPolicyChanges.map { state.observing($0) } ?? state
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
        name: "speaking",
        type: .object([
            .init(name: "enabled", doc: "", type: .boolean),
            .init(name: "wakeCondition", doc: "", type: .optional(.string)),
        ]))
    public func speaking() async throws -> MultimodalContextSnapshot {
        guard let policy else { throw ActionExecutionError.invalidInvocation }
        return try await ActionStateProjection.snapshot(policy.speakingPolicy())
    }

    @Action(
        name: "setSpeaking", parameters: [.init("enabled", type: .boolean), .init("wakeCondition", required: false)])
    public func setSpeaking(_ input: any FunctionInput) async throws {
        guard let policy else { throw ActionExecutionError.invalidInvocation }
        let args = ActionArguments(input.call.parameters)
        let enabled = try args.argument("enabled", as: Bool.self)
        let condition = try SpeakingPolicyTransition.wakeCondition(
            input.call.parameters["wakeCondition"], enabled: enabled)
        try await policy.setSpeaking(enabled: enabled, wakeCondition: condition, input: input)
        speakingChanged.emit(.init(enabled: enabled, wakeCondition: condition))
    }

    @State(
        name: "listening",
        type: .object([
            .init(name: "enabled", doc: "", type: .boolean),
            .init(name: "paused", doc: "", type: .boolean),
            .init(name: "revision", doc: "", type: .integer),
        ]))
    public func listening() async throws -> MultimodalContextSnapshot {
        guard let listenerSource else { throw SpeechActionError.listeningUnavailable }
        return try await ActionStateProjection.snapshot(listenerSource.listeningPolicy())
    }

    @Action(
        name: "setListening", parameters: [.init("enabled", type: .boolean)], kind: .finite, timeout: .seconds(90))
    public func setListening(invocation: any FunctionInput) async throws {
        guard let listenerSource else { throw SpeechActionError.listeningUnavailable }
        try await listenerSource.setListening(invocation)
    }
}

private struct UnavailableListeningGesture: SpeechListeningGestureCapability {
    func prepareListening(pressed: Bool, invocation: any FunctionInput) throws {
        throw SpeechActionError.listeningUnavailable
    }
}
private struct UnavailableAudioDetection: AudioDetectionCapability {
    func runDetection(invocation: any FunctionInput) throws { throw SpeechActionError.listeningUnavailable }
}
