import Actions
import AgentCore
import Foundation
import FunctionContracts
import UI

/// Agent-owned display transport. Business content stays with the role, arbitration stays in UI.
/// One in-flight command and one replaceable latest command; end participates in the same revision fence.
actor AgentIslandPublication {
    nonisolated static let permissions: [InternalTool] = [
        .init(System.UI.Island.Members.present, required: ["activityID", "revision", "content"], optional: []),
        .init(System.UI.Island.Members.end),
    ]
    func bind(consumer: AgentExecutionPort, source: AgentID) {
        bind { call, session in
            guard let raw = call.arguments["revision"], let revision = UInt64(raw) else {
                throw CommunicationError.invalidPayload
            }
            let result = try await consumer.call(
                OutputEnvelope(
                    source: source, context: .init(sessionID: session, source: source.rawValue),
                    output: .nodeRequest(call), sequence: revision), delivery: .internalCompletion)
            if result.isCancellationOnly { throw CancellationError() }
            guard !result.isError, result.tool != nil else {
                throw AgentFailure(
                    component: source.rawValue, operation: "island." + call.path,
                    underlying: NSError(
                        domain: "Island", code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey: result.failure ?? result.tool?.value ?? "Island execution failed"
                        ]))
            }
        }
    }
    typealias Sender = @Sendable (NodeInvocation, String) async throws -> Void
    private let activityID = UUID().uuidString
    private let sessionID = UUID().uuidString
    private var revision: UInt64 = 0
    private var content: IslandContent?
    private var touched = false
    private var pending: (revision: UInt64, call: NodeInvocation)?
    private var sender: Sender?
    private var worker: Task<Void, Never>?
    private var running = false
    private var closed = false
    private(set) var lastFailure: String?

    func bind(_ sender: @escaping Sender) { self.sender = sender }
    func start() {
        guard !closed else { return }
        running = true
        drain()
    }
    func submit(_ content: IslandContent?) {
        guard !closed, content != self.content else { return }
        do {
            guard revision < UInt64.max - 1 else { throw CommunicationError.capacityExceeded }
            let next = revision + 1
            let call: NodeInvocation
            if let content {
                try content.validate()
                let json = String(decoding: try JSONEncoder().encode(content), as: UTF8.self)
                call = System.UI.Island.present(activityID: activityID, revision: String(next), content: json)
                    .identified()
            } else {
                call = System.UI.Island.end(activityID: activityID, revision: String(next)).identified()
            }
            revision = next
            self.content = content
            touched = true
            pending = (revision, call)
            drain()
        } catch { lastFailure = String(String(describing: error).prefix(512)) }
    }
    private func drain() {
        guard running, sender != nil, pending != nil, worker == nil else { return }
        // An update may be submitted by a request handler. Publication starts its own request chain.
        worker = Task.detached(priority: Task.currentPriority) { await self.publish() }
    }
    private func publish() async {
        defer {
            worker = nil
            if running { drain() }
        }
        while running, !Task.isCancelled, let item = pending, let sender {
            do {
                try await sender(item.call, sessionID)
                if pending?.revision == item.revision { pending = nil }
                lastFailure = nil
            } catch {
                if Task.isCancelled { return }
                lastFailure = String(String(describing: error).prefix(512))
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }
    func stop() async {
        guard !closed else { return }
        closed = true
        running = false
        worker?.cancel()
        await worker?.value
        pending = nil
        // Join one final registered end call before producer permissions are retired.
        // The Actions engine owns its bounded call deadline; shutdown never starts another retry worker.
        if touched, let sender {
            revision += 1
            do {
                try await sender(
                    System.UI.Island.end(activityID: activityID, revision: String(revision)).identified(), sessionID)
                lastFailure = nil
            } catch { lastFailure = String(String(describing: error).prefix(512)) }
        }
        self.sender = nil
    }
}
