import Actions
import Agents
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageCore
import Testing

@testable import UI

@Test @MainActor func bottomToastSurvivesCaptionUpdatesAndVoiceShutdown() async throws {
    let root = UIContainer()
    try root.start()
    let state = root.home.conversation
    state.isVoiceActive = true
    state.presentTranscript("用户说话")
    state.appendReply("正在回复")
    let notices = root.home.notices
    notices.offerToast(.init(id: "failed", title: "Load", source: "model", message: "Failed"))
    #expect(state.liveTranscript == "用户说话" && state.assistantReply == "正在回复")
    state.beginUserCaption(turnID: "next")
    state.presentTranscript("下一句")
    state.isVoiceActive = false
    #expect(state.liveTranscript.isEmpty && state.assistantReply.isEmpty && !state.transcriptFinalized)
    #expect(notices.visibleNotice?.id == "failed")
    #expect(notices.visibleNotice?.reference == "toast_1")
    notices.notify("Next", tone: .info)
    #expect(notices.visibleNotice?.reference == "toast_2")
    notices.dismissToast(id: "failed")
    #expect(notices.visibleNotice?.reference == "toast_2")
    await root.stop()
    #expect(notices.visibleNotice == nil)
}

@Test @MainActor func replyEndRetainsCaptionsUntilTheirOwnerClearsOrSessionCloses() async throws {
    let state = ConversationState()
    state.isVoiceActive = true
    let effects = HomeEffectsWorkflow()
    effects.bind(state)
    effects.replyDidBegin()
    state.assistantReply = "第一段"
    #expect(state.assistantReplyOpacity == 1)
    state.present(.isReplyActive(false))
    #expect(state.assistantReplyOpacity == 1 && state.assistantReply == "第一段")
    effects.replyDidBegin()
    state.assistantReply = "第二段"
    try await Task.sleep(for: .milliseconds(450))
    #expect(state.assistantReply == "第二段" && state.assistantReplyOpacity == 1)
    state.present(.isReplyActive(false))
    try await Task.sleep(for: .milliseconds(450))
    #expect(state.assistantReply == "第二段" && state.assistantReplyOpacity == 1)
    state.assistantReply = "关闭时的字幕"
    state.present(.isReplyActive(false))
    state.isVoiceActive = false
    effects.replyDidBegin()
    #expect(state.assistantReply.isEmpty)
    state.resetCaptions()
    #expect(state.assistantReply.isEmpty && state.liveTranscript.isEmpty)
    effects.stop()
}

@Test(arguments: ["", "本轮回复"]) @MainActor
func listeningRestorationRetainsFinalUserCaptionEvenWithoutReplyText(reply: String) async {
    let state = ConversationState()
    state.isVoiceActive = true
    state.presentTranscript("本轮用户输入")
    state.finishUserTranscript()
    state.appendReply(reply)
    let effects = HomeEffectsWorkflow()
    effects.bind(state)

    state.present(.isReplyActive(false))

    #expect(state.liveTranscript == "本轮用户输入" && state.transcriptFinalized)
    #expect(state.isVoiceActive && state.assistantReply == reply)
    effects.stopAndWait()
}

@Test @MainActor func listeningRestorationPreservesNextPartialTranscriptThroughReplyCompletion() async throws {
    let state = ConversationState()
    state.isVoiceActive = true
    state.presentTranscript("下一轮正在说话")
    state.appendReply("上一轮回复")
    let effects = HomeEffectsWorkflow()
    effects.bind(state)

    state.present(.isReplyActive(false))
    #expect(state.liveTranscript == "下一轮正在说话" && !state.transcriptFinalized)
    try await Task.sleep(for: .milliseconds(450))
    #expect(state.assistantReply == "上一轮回复")
    #expect(state.liveTranscript == "下一轮正在说话" && !state.transcriptFinalized)
    effects.stopAndWait()
}
