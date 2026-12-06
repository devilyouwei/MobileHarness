import AgentCore
import Foundation
import FunctionContracts
import Gateway
import UI

extension VisionPerceptionAgent {
    func startUIInputs() async throws {
        if let uiAlbum {
            let source = await uiAlbum.requests
            let task = try await consumeUI(source, sessionID: sessionID) { agent, value, context in
                try await agent.handleAlbum(value, context: context)
            }
            uiInputs.append(task)
        }
        guard let uiCamera else { return }
        let source = await uiCamera.requests
        let task = try await consumeUI(source, sessionID: sessionID) { agent, value, context in
            try await agent.handleUI(value, context: context)
        }
        uiInputs.append(task)
    }
    func stopUIInputs() async {
        await uiInputs.retire(for: descriptor.id)()
    }
}
