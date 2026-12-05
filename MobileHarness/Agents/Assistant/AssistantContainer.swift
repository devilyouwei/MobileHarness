#if os(iOS)
    import Foundation
    import Observation
    import UI
    import FunctionContracts

    @available(iOS 27, *)
    @MainActor @Observable
    public final class AssistantContainer {
        public func activity() async -> AgentRoleActivity {
            let status = await session?.agent.status()
            return .init(
                id: "assistant", phase: status?.lifecycle.rawValue, queuedInputs: status?.queuedInputs,
                processedInputs: status?.processedInputs, installed: session != nil, closed: closed)
        }

        @ObservationIgnored private var session: AssistantExecutionSession?
        @ObservationIgnored private var closed = false
        private let home: UIHomeContainer
        init(home: UIHomeContainer) { self.home = home }
        public var conversation: ConversationState { home.conversation }
        func setInputAvailable(_ value: Bool) { home.requests.setAvailable(value) }
        func install(_ session: AssistantExecutionSession) throws {
            guard !closed else { throw AgentContainerError.stopped }
            guard self.session == nil else { throw AgentContainerError.busy }
            self.session = session
        }
        func start() async throws {
            guard !closed else { throw AgentContainerError.stopped }
            guard let session else { throw AgentContainerError.unavailable }
            try await session.start()
        }
        func setForeground(_ value: Bool) async throws {
            guard !closed else { throw AgentContainerError.stopped }
            guard let session else { return }
            try await session.setForeground(value)
        }
        func stop() async throws {
            closed = true
            await session?.shutdown()
            if let failure = await session?.cleanupFailure { throw failure }
        }
    }
#endif
