import Foundation

public struct WriterArtifactItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let state: String
    public let entry: String
    public init(id: String, title: String, state: String, entry: String) {
        self.id = id
        self.title = title
        self.state = state
        self.entry = entry
    }
}
public struct WriterArtifactFile: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let content: String
    public init(path: String, content: String) {
        self.path = path
        self.content = content
    }
}
public struct WriterArtifactSnapshot: Sendable {
    public let item: WriterArtifactItem
    public let files: [WriterArtifactFile]
    public init(item: WriterArtifactItem, files: [WriterArtifactFile]) {
        self.item = item
        self.files = files
    }
}
@MainActor public protocol WriterArtifactsControlling: AnyObject {
    func read(_ id: String) async throws -> WriterArtifactSnapshot
    func export(_ snapshot: WriterArtifactSnapshot, path: String?, pdf: Bool) async throws -> URL
    func discardExport() async throws
    func preview(_ snapshot: WriterArtifactSnapshot, path: String) async throws -> WriterFilePreview
    func closePreview() async throws
}
public struct WriterWorkspaceActivity: Sendable {
    public enum Phase: Sendable { case idle, selecting, working, waiting, paused }
    public enum Outcome: Sendable { case failed, cancelled }
    public struct OpenWorkspace: Decodable, Identifiable, Sendable {
        public let workspaceID: String
        public let title: String
        public var id: String { workspaceID }
    }

    public let phase: Phase
    public let current: OpenWorkspace?
    public let open: [OpenWorkspace]
    public let outcomes: [String: Outcome]

    public init(phase: Phase, current: OpenWorkspace?, open: [OpenWorkspace], outcomes: [String: Outcome]) {
        self.phase = phase
        self.current = current
        self.open = open
        self.outcomes = outcomes
    }
}

public struct WriterWorkspaceItem: Identifiable, Sendable, Codable {
    public let workspaceID: String
    public var id: String { workspaceID }
    public let title: String
    public let updatedAt: Date
    public var isDeleted = false
    public var startedAt: Date? = nil
    public var requestCount: Int = 0
    public init(workspaceID: String, title: String, updatedAt: Date) {
        self.workspaceID = workspaceID
        self.title = title
        self.updatedAt = updatedAt
    }
}
public struct WriterRequestItem: Identifiable, Sendable {
    public let id: String
    public let position: UInt64
    public let number: Int
    public let delegateID: String
    public let workspaceID: String?
    public let phase: String
    public let path: String?
    public let attempt: Int
    public let date: Date
    public let state: String
    public let title: String
    /// The original text of the delegation that issued this request.
    public var delegationText: String?
    public init(
        id: String, position: UInt64, number: Int, delegateID: String, phase: String, path: String?, attempt: Int,
        date: Date, state: String, title: String = "Writing step", workspaceID: String? = nil
    ) {
        self.id = id
        self.position = position
        self.number = number
        self.delegateID = delegateID
        self.workspaceID = workspaceID
        self.phase = phase
        self.path = path
        self.attempt = attempt
        self.date = date
        self.state = state
        self.title = title
    }
    public var displayTitle: String { title + (attempt > 1 ? " (retry)" : "") }
    public var statusTitle: String { Self.statusTitle(state) }
    package static func statusTitle(_ state: String) -> String {
        switch state {
        case "generating": "Generating"
        case "executing": "Running"
        case "completed": "Completed"
        case "failed": "Failed"
        case "cancelled": "Cancelled"
        case "interrupted": "Interrupted"
        default: "Unknown"
        }
    }
}
/// Consecutive requests issued by one delegation, headed by the delegation's original text.
public struct WriterRequestGroup: Identifiable, Sendable {
    public let id: String
    public let delegateID: String
    public let title: String?
    public let items: [WriterRequestItem]

    /// Splits a position-ordered list wherever the issuing delegation changes.
    public static func consecutive(_ items: [WriterRequestItem]) -> [Self] {
        var groups: [Self] = []
        for item in items {
            if let last = groups.last, last.delegateID == item.delegateID {
                groups[groups.count - 1] = .init(
                    id: last.id, delegateID: last.delegateID, title: last.title, items: last.items + [item])
            } else {
                groups.append(
                    .init(
                        id: item.delegateID + "-" + String(item.position), delegateID: item.delegateID,
                        title: item.delegationText, items: [item]))
            }
        }
        return groups
    }
}
public struct WriterRequestPage: Sendable {
    public let items: [WriterRequestItem]
    public let nextPosition: UInt64?
    public init(items: [WriterRequestItem], nextPosition: UInt64?) {
        self.items = items
        self.nextPosition = nextPosition
    }
}
public struct WriterWorkspacePage: Sendable {
    public let items: [WriterWorkspaceItem]
    public let nextID: String?
    public init(items: [WriterWorkspaceItem], nextID: String?) {
        self.items = items
        self.nextID = nextID
    }
}

/// Page-local snapshots survive child navigation; only a successful explicit refresh replaces them.
package struct WriterRecordPages<Item: Identifiable & Sendable, Cursor: Hashable & Sendable>: Sendable {
    package init() {}
    package private(set) var items: [Item] = []
    package private(set) var next: Cursor?
    package private(set) var hasLoaded = false
    package var paging = HistoryPageLoading<Cursor>()
    package mutating func apply(_ incoming: [Item], next: Cursor?, reset: Bool) throws {
        try Task.checkCancellation()
        if reset {
            items = incoming
            paging = .init()
        } else {
            for item in incoming {
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    items[index] = item
                } else {
                    items.append(item)
                }
            }
        }
        self.next = next
        hasLoaded = true
    }
    package mutating func replaceHead(_ incoming: [Item], replacing count: Int) throws {
        try Task.checkCancellation()
        items.replaceSubrange(..<count, with: incoming)
    }
    package mutating func update(_ item: Item) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
    }
}
public struct WriterRequestFinalization: Sendable {
    public enum State: String, Sendable { case completed, failed }
    public let state: State
    public let result: String?
    public let error: String?
    public init(state: State, result: String?, error: String?) {
        self.state = state
        self.result = result
        self.error = error
    }
}
public struct WriterRequestDetails: Sendable {
    public let summary: WriterRequestItem
    public private(set) var request: HistoryModelRequest?
    public let fallbackInput: String
    public private(set) var toolSources: [String: String]
    public let finalization: WriterRequestFinalization?
    public init(
        summary: WriterRequestItem, request: HistoryModelRequest?, fallbackInput: String, toolSources: [String: String],
        finalization: WriterRequestFinalization?
    ) {
        self.summary = summary
        self.request = request
        self.fallbackInput = fallbackInput
        self.toolSources = toolSources
        self.finalization = finalization
    }
    public mutating func clearLogs() {
        if let request {
            self.request = WriterRecordPresentation.clearingLogs(request)
            if request.inputMessages == nil { toolSources = [:] }
        }
    }
}
public struct WriterDelegationItem: Identifiable, Sendable {
    public let id: String
    public let position: UInt64
    public let goal: String
    public let input: String
    public let sourceAgent: String
    public let sourceContext: String?
    public var waiting: String? = nil
    public let date: Date
    public let state: String
    public let result: String?
    public let failure: String?
    /// Workspaces the delegation worked in, in first-use order.
    public let workspaces: [WriterWorkspaceItem]
    public var stateTitle: String {
        switch state {
        case "waiting_input": return "Waiting for input"
        case "cancelling": return "Finishing"
        case "cleanup_failed": return "Cleanup failed"
        default: return WriterRequestItem.statusTitle(state)
        }
    }
    public init(
        id: String, position: UInt64, goal: String, input: String, sourceAgent: String, sourceContext: String?,
        date: Date, state: String, result: String?, failure: String?, workspaces: [WriterWorkspaceItem]
    ) {
        self.id = id
        self.position = position
        self.goal = goal
        self.input = input
        self.sourceAgent = sourceAgent
        self.sourceContext = sourceContext
        self.date = date
        self.state = state
        self.result = result
        self.failure = failure
        self.workspaces = workspaces
    }
}
public struct WriterDelegationPage: Sendable {
    public let items: [WriterDelegationItem]
    public let next: UInt64?
    public let total: Int
    public init(items: [WriterDelegationItem], next: UInt64?, total: Int) {
        self.items = items
        self.next = next
        self.total = total
    }
}
@MainActor public protocol WriterRecordsControlling: AnyObject {
    func workspaceActivity() async throws -> WriterWorkspaceActivity
    func delegationCount() async throws -> Int
    func delegations(before: UInt64?) async throws -> WriterDelegationPage
    func delegation(_ id: String) async throws -> WriterDelegationItem
    func preflight(_ id: String, after: UInt64) async throws -> WriterRequestPage
    func workspaces(before: String?) async throws -> WriterWorkspacePage
    func workspace(_ id: String) async throws -> WriterWorkspaceItem
    func requests(workspaceID: String, after: UInt64) async throws -> WriterRequestPage
    func requests(workspaceID: String, before: UInt64?) async throws -> WriterRequestPage
    func requestDetail(_ id: String) async throws -> WriterRequestDetails
    func shareWorkspace(_ id: String) async throws -> String
    func clearRequestLogs(requestID: String?) async throws
}
public struct WriterFilePreview: Sendable {
    public let url: URL
    public let root: URL
    public init(url: URL, root: URL) {
        self.url = url
        self.root = root
    }
}
public enum WriterRecordPresentation {
    public static func contentPath(_ request: HistoryModelRequest) -> String? {
        guard let path = request.producerMetadata?["path"],
            !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return path
    }
    public static func tools(_ request: HistoryModelRequest) throws -> [HistoryFunctionRegistration]? {
        guard let metadata = request.decisionMetadata else { return nil }
        return try ConversationHistoryPresentation.functionCatalog(metadata.catalogJSON).tools
    }
    public static func promptMessages(_ request: HistoryModelRequest) -> [HistoryMessage] {
        guard request.logsCleared != true else { return [] }
        for source in [request.requestParametersJSON, request.requestJSON] {
            if let json = HistoryRecordedImages.messagesJSON(source),
                let messages = try? JSONDecoder().decode([HistoryMessage].self, from: Data(json.utf8))
            {
                return messages
            }
        }
        return []
    }
    /// The current input is the user/tool suffix after the latest model response, not earlier history.
    public static func inputMessages(_ messages: [HistoryMessage]) -> [HistoryMessage] {
        let start = messages.lastIndex(where: { $0.role == .assistant }).map { $0 + 1 } ?? 0
        return messages.dropFirst(start).filter { $0.role == .user || $0.role == .tool }
    }
    public static func requestInputs(_ request: HistoryModelRequest) -> [HistoryMessage] {
        request.inputMessages ?? inputMessages(promptMessages(request))
    }
    private struct DraftChange: Decodable {
        let path: String
        let firstChangedLine: String
        let beforeBytes: String
        let afterBytes: String
        let status: String
    }
    package static func inputSummary(_ content: String, isTool: Bool) -> String {
        if isTool, content.utf8.count <= 16_384,
            let changes = try? JSONDecoder().decode([DraftChange].self, from: Data(content.utf8)),
            !changes.isEmpty, changes.allSatisfy({ $0.status == "draft edited; render before finish" })
        {
            let summary = changes.prefix(2).map {
                "\($0.path) · Draft changed, pending render\n\($0.beforeBytes) → \($0.afterBytes) bytes · First changed line \($0.firstChangedLine)"
            }.joined(separator: "\n")
            return changes.count <= 2 ? summary : summary + "\n\(changes.count) files"
        }
        let excerpt = content.prefix(240)
        return String(excerpt) + (excerpt.endIndex == content.endIndex ? "" : "…")
    }
    package static func toolState(_ calls: [HistoryToolCall]) -> HistoryToolCall.State? {
        [.failed, .cancelled, .received, .completed].first { state in calls.contains { $0.state == state } }
    }
    package static func toolStateTitle(_ state: HistoryToolCall.State) -> String {
        switch state {
        case .received: "Pending"
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }
    static func clearingLogs(_ request: HistoryModelRequest) -> HistoryModelRequest {
        HistoryModelRequest(
            producerMetadata: request.producerMetadata, inputMessages: request.inputMessages, logsCleared: true,
            messageID: request.messageID, isObservation: request.isObservation,
            historyOrder: request.historyOrder, id: request.id, date: request.date, input: request.input,
            requestJSON: "[]", historyTaskID: request.historyTaskID, decisionMetadata: request.decisionMetadata,
            modelRequestStartedAt: nil, firstTokenLatency: nil, firstTokenAt: nil, response: request.response,
            toolCalls: request.toolCalls, tokenUsage: nil, state: request.state, finishReason: nil, error: nil)
    }

    public static func firstToken(_ request: HistoryModelRequest) -> String {
        guard let latency = request.firstTokenLatency, latency.isFinite, latency >= 0 else {
            return "Time to first token: Unknown"
        }
        return "Time to first token: \(String(format: "%.3f", latency)) sec"
    }
    public static func requestDuration(_ request: HistoryModelRequest, at now: Date) -> String {
        let end = request.modelRequestCompletedAt ?? (request.state == .generating ? now : nil)
        guard let end else { return "Total duration: Unknown" }
        let elapsed = max(0, end.timeIntervalSince(request.modelRequestStartedAt ?? request.date))
        return "Total duration: \(String(format: "%.3f", elapsed)) sec"
    }
}

extension WriterRecordsControlling {
    public func clearRequestLogs(requestID: String?) async throws { throw HistoryDetailError.unavailable }
}
