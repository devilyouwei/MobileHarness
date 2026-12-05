import Foundation

@MainActor
public final class UIHomeContainer {

    public let requests: UIRequests<HomeInput, Void>
    public let listeningRequests = UIRequests<ListeningInput, Void>(producer: "ui.home.listening", controlOnly: true)

    public let conversation = ConversationState()
    public let notices = HomeNoticeState()
    public var conversationPresentation: any ConversationPresenting { conversation }
    public var effects: any HomeEffectsPresenting { effectOwner }
    public var expressions: any ExpressionPresenting { expressionOwner }
    private let effectOwner: HomeEffectsWorkflow
    private let expressionOwner: ConversationExpressionPresentation
    private let admission: UIPresentationAdmission
    init(admission: UIPresentationAdmission) {
        self.admission = admission
        requests = UIRequests(producer: "ui.home.text") { [conversation] id, input in
            if case .text(let text) = input, !text.isEmpty, text.utf8.count <= 16_384 {
                conversation.beginUserCaption(turnID: id.uuidString)
                conversation.presentTranscript(text)
                conversation.finishUserTranscript()
            }
        }
        conversation.presentationAdmission = admission
        notices.presentationAdmission = admission
        effectOwner = HomeEffectsWorkflow()
        effectOwner.bind(conversation)
        expressionOwner = ConversationExpressionPresentation(state: conversation)
        expressionOwner.presentationAdmission = admission
    }
    public var expressionRendering: ConversationExpressionPresentation.ExpressionSnapshot {
        expressionOwner.expressionSnapshot()
    }
    public var token: UIPresentationToken { admission.token }
    @discardableResult
    public func present(_ update: ConversationUpdate, token: UIPresentationToken) -> Bool {
        guard admission.acceptsLive(token) else { return false }
        conversation.apply(update)
        return true
    }
    public func presentModelPreparation(_ value: HomeModelPreparation) {
        guard admission.acceptsRetained(), value == .inactive || admission.acceptsLive() else { return }
        conversation.modelPreparation = value
        if !value.isLoading { conversation.loadingExpression = false }
    }
    func invalidate() {
        conversation.modelPreparation = .inactive
        conversation.loadingExpression = false
        conversation.replyWaitingRequest = nil
        effectOwner.stop()
        expressionOwner.resetExpression()
        conversation.resetCaptions()
        conversation.isVoiceActive = false
        conversation.isReplyActive = false
        conversation.queuedInputs = 0
        conversation.classifyingInputs = 0
        conversation.listeningAnimationID = nil
        conversation.microphoneSpectrum = [Float](repeating: 0, count: 32)
        conversation.playbackSpectrum = [Float](repeating: 0, count: 32)
        if let notice = notices.visibleNotice { notices.dismissToast(id: notice.id) }
    }
    func stop() async {
        effectOwner.stopAndWait()
        await notices.stopPresentation()
        conversation.modelPreparation = .inactive
        conversation.loadingExpression = false
        conversation.replyWaitingRequest = nil
        conversation.isReady = false
        expressionOwner.resetExpression()
    }
}

/// User intent only. No execution identity, device handle or business routing.
public enum ListeningInput: Sendable, Equatable {
    case setEnabled(Bool)
    case toggle
    case press(Bool)
}

public enum HomeInput: Sendable {
    case text(String)
}
