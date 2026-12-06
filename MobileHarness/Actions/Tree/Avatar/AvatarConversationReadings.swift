import Foundation
import FunctionContracts
import UI

final class AvatarConversation: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.home
            let s = source.conversation
            return try ActionStateProjection.snapshot(
                AvatarConversationFacts(
                    voicePhase: s.voicePhase.rawValue,
                    voiceActive: s.isVoiceActive,
                    replyActive: s.isReplyActive,
                    queuedInputs: s.queuedInputs,
                    classifyingInputs: s.classifyingInputs,
                    ready: s.isReady,
                    available: s.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct AvatarConversationFacts: ActionStateReflecting {
    let voicePhase: String
    let voiceActive: Bool
    let replyActive: Bool
    let queuedInputs: Int
    let classifyingInputs: Int
    let ready: Bool
    let available: Bool
}
