import Foundation
import FunctionContracts
import UI

@Node(path: "Avatar", doc: "Avatar")
public final class AvatarActionApp: CapabilityModule, CompiledActionApp {
    static func bind(
        presentation: any AvatarPresentationCapability,
        ui: UIContainer?,
        feedback: (any UIFeedbackCapability)?
    ) -> ActionAppBinding {
        .init(
            AvatarActionApp.self,
            [
                AvatarActionApp(
                    captions: CaptionControl(updates: presentation),
                    conversation: ui.map { AvatarConversation(ui: $0) },
                    feedback: FeedbackControl(feedback: feedback),
                    gaze: GazeControl(updates: presentation),
                    voice: VoiceIndicator(updates: presentation))
            ])
    }

    private let captionsSource: CaptionControl?
    private let conversationSource: AvatarConversation?
    private let feedbackSource: FeedbackControl?
    private let gazeSource: GazeControl?
    private let voiceSource: VoiceIndicator?
    init(
        captions: CaptionControl? = nil,
        conversation: AvatarConversation? = nil,
        feedback: FeedbackControl? = nil,
        gaze: GazeControl? = nil,
        voice: VoiceIndicator? = nil
    ) {
        self.captionsSource = captions
        self.conversationSource = conversation
        self.feedbackSource = feedback
        self.gazeSource = gaze
        self.voiceSource = voice
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "beginReplyTurn", "setTranscript", "finishTranscript", "print": return captionsSource != nil
            case "playCue", "vibrate": return feedbackSource != nil
            case "moveEyes": return gazeSource != nil
            case "setVoiceState": return voiceSource != nil
            default: return false
            }
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "conversation": return conversationSource != nil
            default: return false
            }
        }
    }

    @State(name: "conversation", type: AvatarConversationFacts.stateSchema)
    public func conversation() async throws -> MultimodalContextSnapshot {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(
        name: "playCue",
        parameters: [
            .init(
                "cue", type: .string, required: false, values: ["wake", "confirm", "cancel", "error", "soft", "save"]),
            .init("volume", type: .number, required: false),
        ], kind: .finite, timeout: .seconds(5))
    public func playCue(invocation: any FunctionInput) async throws {
        guard let source = feedbackSource else { throw ActionExecutionError.invalidInvocation }
        try await source.playCue(invocation: invocation)
    }

    @Action(
        name: "vibrate",
        parameters: [
            .init("style", type: .string, required: false, values: ["light", "medium", "heavy", "rigid", "soft"]),
            .init("intensity", type: .number, required: false), .init("count", type: .integer, required: false),
            .init("intervalMS", type: .integer, required: false),
        ], kind: .finite, timeout: .seconds(5))
    public func vibrate(invocation: any FunctionInput) async throws {
        guard let source = feedbackSource else { throw ActionExecutionError.invalidInvocation }
        try await source.vibrate(invocation: invocation)
    }

    @Action(name: "moveEyes", parameters: [.init("x", type: .number), .init("y", type: .number)], timeout: .seconds(5))
    public func moveEyes(invocation: any FunctionInput) async throws {
        guard let source = gazeSource else { throw ActionExecutionError.invalidInvocation }
        try await source.moveEyes(invocation: invocation)
    }

    @Action(name: "beginReplyTurn", timeout: .seconds(5))
    public func beginReplyTurn(invocation: any FunctionInput) async throws {
        guard let source = captionsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.beginReplyTurn(invocation: invocation)
    }

    @Action(name: "setTranscript", parameters: [.init("text")], timeout: .seconds(5))
    public func setTranscript(invocation: any FunctionInput) async throws {
        guard let source = captionsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.setTranscript(invocation: invocation)
    }

    @Action(name: "finishTranscript", timeout: .seconds(5))
    public func finishTranscript(invocation: any FunctionInput) async throws {
        guard let source = captionsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.finishTranscript(invocation: invocation)
    }

    @Action(name: "print", parameters: [.init("text")], timeout: .seconds(5))
    public func print(invocation: any FunctionInput) async throws {
        guard let source = captionsSource else { throw ActionExecutionError.invalidInvocation }
        try await source.print(invocation: invocation)
    }

    @Action(
        name: "setVoiceState", parameters: [.init("state", values: ["listening", "hearing", "processing"])],
        timeout: .seconds(5))
    public func setVoiceState(invocation: any FunctionInput) async throws {
        guard let source = voiceSource else { throw ActionExecutionError.invalidInvocation }
        try await source.setVoiceState(invocation: invocation)
    }

}
