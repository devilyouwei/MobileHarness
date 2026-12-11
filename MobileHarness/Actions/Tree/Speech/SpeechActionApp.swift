import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

@Node(path: "Speech", doc: "Speech")
public final class SpeechActionApp: CapabilityModule, CompiledActionApp {

    static func bind(
        speaking: (any SpeakingPolicyAccess)?,
        ui: UIContainer?,
        listening: (any SpeechListeningCapability)?,
        playback: any SpeechPlaybackCapability,
        listeningGesture: (any SpeechListeningGestureCapability)?,
        detection: (any AudioDetectionCapability)?
    ) -> ActionAppBinding {
        .init(
            SpeechActionApp.self,
            [
                SpeechActionApp(
                    speaking: speaking, detection: ui.map { SpeechDetection(ui: $0) },
                    listener: SpeechListener(listening: listening),
                    player: SpeechPlayer(playback: playback),
                    nativeGesture: listeningGesture,
                    nativeDetection: detection)
            ])
    }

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
        nativeDetection: (any AudioDetectionCapability)? = nil
    ) {
        self.policy = speaking
        self.detection = SpeechDetectionNode(source: detection)
        self.listenerSource = listener
        self.playback = SpeechPlaybackNode(source: player)
        self.nativeGesture = nativeGesture
        self.nativeDetection = nativeDetection
    }

    public static var childDefinitions: [ActionNodeDefinition] {
        [SpeechPlaybackNode.nodeDefinition, SpeechDetectionNode.nodeDefinition]
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            function.path == Self.setSpeakingDeclaration.path ? policy != nil : listenerSource != nil
        } + playback.definitions + [
            SpeechListeningOperation.prepareListeningFunction(using: nativeGesture ?? UnavailableListeningGesture()),
            SpeechDetectionOperation.detectionFunction(using: nativeDetection ?? UnavailableAudioDetection()),
        ] + (listenerSource.map { [$0.updateFunction] } ?? [])
    }

    public var appStates: [BoundAppState] {
        nodeStates.compactMap { state in
            if state.declaration.path == Self.speakingState.declaration.path {
                guard let policy else { return nil }
                return policy.speakingPolicyChanges.map { state.observing($0) } ?? state
            }
            return listenerSource == nil ? nil : state
        } + detection.appStates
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
