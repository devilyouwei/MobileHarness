import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    func workspaceActivity() async throws -> WriterWorkspaceActivity {
        struct OpenState: Decodable {
            let selectedWorkspaceID: String?
            let items: [WriterWorkspaceActivity.OpenWorkspace]
        }
        let tree = capabilityTree
        let facts = try await EditorStatePublication.reading(editorID: AgentTaskScope.writerEditorID) {
            try await tree.node(Nodes.Editor.self).read(Nodes.Editor.States.openWorkspaces).facts
        }
        let state = try JSONDecoder().decode(OpenState.self, from: facts)
        let id = requests.keys.first
        let entered = id.flatMap { delegations[$0]?.enteredWorkspaceID }
        let current = state.items.first { $0.id == entered && $0.id == state.selectedWorkspaceID }
        let phase: WriterWorkspaceActivity.Phase
        if let id {
            if waiting[id] != nil {
                phase = .waiting
            } else if lifecycle == .paused || suspending.contains(id) {
                phase = .paused
            } else {
                phase = current == nil ? .selecting : .working
            }
        } else {
            phase = .idle
        }
        return .init(phase: phase, current: current, open: state.items)
    }
}

/// Read model for the Writer records UI: workspaces, editing history and export.
@MainActor public final class WriterRecords: WriterRecordsControlling {
    private let executions: any WriterExecutionRepository
    private let historyStore: WriterHistoryStore
    private var closed = false
    weak var agent: WriterAgent?
    var language: @Sendable () -> String = { "en" }
    private var copy: AppLanguage { AppLanguage(preferredLanguage: language()) }

    init(executions: any WriterExecutionRepository, historyStore: WriterHistoryStore) {
        self.executions = executions
        self.historyStore = historyStore
    }

    func close() { closed = true }

    public func workspaceActivity() async throws -> WriterWorkspaceActivity {
        guard !closed, let agent else { throw WriterFailure.unavailable }
        return try await agent.workspaceActivity()
    }

    public func clearRequestLogs(requestID: String?) async throws {
        guard !closed else { throw WriterFailure.unavailable }
        try await historyStore.clearRequestLogs(requestID: requestID)
    }
    public func inbox(before: WriterInboxCursor?) async throws -> (items: [WriterInboxItem], next: WriterInboxCursor?) {
        guard !closed else { throw WriterFailure.unavailable }
        let rows = try await historyStore.inbox(before: before.map { ($0.time, $0.id) }, limit: 21)
        let items = rows.prefix(20).map { row in
            WriterInboxItem(
                id: row.id, sender: row.sender, text: row.text,
                date: Date(timeIntervalSince1970: row.created), execution: row.execution)
        }
        let next = rows.count > 20 ? WriterInboxCursor(time: rows[19].created, id: rows[19].id) : nil
        return (items, next)
    }

    public func managementMessages(execution: UInt64, after: UInt64) async throws -> WriterRequestPage {
        guard !closed else { throw WriterFailure.unavailable }
        return messagePage(
            try await historyStore.preflightPreviews(
                requestMessageID: execution, after: after, limit: 21))
    }

    public func edits(workspaceID: String, query: String, before: WriterEditCursor?) async throws -> WriterEditPage {
        guard !closed else { throw WriterFailure.unavailable }
        let rows = try await historyStore.edits(
            workspace: workspaceID, query: query,
            before: before.map { ($0.time, $0.scope) }, limit: 21)
        let items = try rows.prefix(20).map { row -> WriterEditBlock in
            let task = row.task
            guard let status = HistoryTaskStatus(rawValue: task.status.rawValue) else {
                throw RecordStorageError.invalidRecord
            }
            return WriterEditBlock(
                id: row.scope, taskID: task.id, input: row.input, requirements: task.requirements,
                status: status, outcome: task.summary ?? task.reason,
                started: task.createdAt, finished: task.finishedAt, count: row.messageCount)
        }
        let next = rows.count > 20 ? WriterEditCursor(time: rows[19].sortTime, scope: rows[19].scope) : nil
        return WriterEditPage(items: items, next: next)
    }
    public func editMessages(workspaceID: String, scope: Int64, after: UInt64) async throws -> WriterRequestPage {
        guard !closed else { throw WriterFailure.unavailable }
        let rows = try await historyStore.editPreviews(workspace: workspaceID, scope: scope, after: after, limit: 21)
        return messagePage(rows)
    }
    private func messagePage(_ rows: [WriterMessagePreview]) -> WriterRequestPage {
        let copy = copy
        let items = rows.prefix(20).map { row in
            let label = WriterRequestNaming.summary(
                phase: row.metadata["phase"] ?? "Follow-up input", path: row.metadata["path"], calls: row.toolCalls,
                domain: row.metadata["controlDomain"], language: copy)
            return WriterRequestItem(
                id: row.id, position: row.position, number: row.ordinal, delegateID: row.metadata["delegateID"] ?? "",
                phase: copy.text(row.metadata["phase"] ?? "Follow-up input"),
                path: row.metadata["path"],
                attempt: Int(row.metadata["attempt"] ?? "1") ?? 1, date: row.date,
                state: WriterRequestNaming.state(
                    request: row.state, calls: row.toolCalls, pending: row.metadata["toolsPending"] == "true"),
                title: label)
        }
        return .init(items: items, nextPosition: rows.count > 20 ? items.last?.position : nil)
    }
    public func workspaces(before: String?) async throws -> WriterWorkspacePage {
        guard !closed else { throw WriterFailure.unavailable }
        let cursor = try before.map { try BusinessRecordID.number($0, kind: .workspace) }
        var values: [WriterWorkspaceItem] = []
        let rows = try await executions.workspaces(agent: "writer", before: cursor, limit: 21)
        for record in rows.prefix(20) {
            values.append(try await enrichedItem(record))
        }
        return .init(items: values, nextID: rows.count > 20 ? values.last?.id : nil)
    }
    private static func item(_ record: WriterWorkspaceRecord) -> WriterWorkspaceItem {
        WriterWorkspaceItem(
            workspaceID: record.workspaceID, title: record.title,
            updatedAt: record.contentUpdatedAt ?? record.updatedAt)
    }
    private func enrichedItem(_ record: WriterWorkspaceRecord) async throws -> WriterWorkspaceItem {
        var item = Self.item(record)
        item.isDeleted = record.status == "deleted"
        if let count = record.requestCount {
            item.startedAt = record.createdAt
            item.requestCount = count
        } else {
            item.startedAt = try await historyStore.ownerMetadata(record.workspaceID).createdAt
            item.requestCount = try await historyStore.requestCount(record.workspaceID)
        }
        return item
    }
    public func workspace(_ id: String) async throws -> WriterWorkspaceItem {
        guard !closed else { throw WriterFailure.unavailable }
        let record = try await executions.workspace(id, agent: "writer")
        return try await enrichedItem(record)
    }
    public func requestDetail(_ id: String) async throws -> WriterRequestDetails {
        guard !closed else { throw WriterFailure.unavailable }
        guard let turn = try await historyStore.message(id).turns.first,
            var selected = turn.modelRequests?.first
        else { throw WriterHistoryError.missingTurn }
        selected.responseEventsJSON = nil
        let request =
            BusinessRecordID(rawValue: id)?.kind == .request
            ? try JSONDecoder().decode(HistoryModelRequest.self, from: JSONEncoder().encode(selected)) : nil
        let inputs = request.map(WriterRecordPresentation.requestInputs) ?? []
        let context = try await historyStore.detailContext(id, toolCallIDs: inputs.compactMap(\.toolCallID))
        let calls = selected.toolCalls.map {
            WriterToolPreview(name: $0.name, argumentsJSON: $0.argumentsJSON, state: $0.state.rawValue)
        }
        let metadata = selected.producerMetadata
        let phase =
            metadata?["phase"] ?? selected.decisionMetadata?.mode ?? (request == nil ? "Input" : "Model request")
        let path = metadata?["path"]
        let summary = WriterRequestItem(
            id: id, position: selected.historyOrder, number: context.ordinal,
            delegateID: selected.decisionMetadata?.delegateID ?? "", phase: copy.text(phase),
            path: path,
            attempt: Int(metadata?["attempt"] ?? "1") ?? 1, date: selected.date,
            state: WriterRequestNaming.state(request: selected.state.rawValue, calls: calls),
            title: request == nil
                ? copy.text("User input")
                : WriterRequestNaming.summary(
                    phase: phase, path: path, calls: calls, domain: metadata?["controlDomain"], language: copy),
            workspaceID: selected.decisionMetadata?.workspaceID)
        let finalization = turn.generationRounds?.first { $0.id == selected.id }.flatMap(Self.finalization)
        return .init(
            summary: summary, request: request, fallbackInput: selected.input.isEmpty ? turn.user : selected.input,
            toolSources: context.toolSources, finalization: finalization)
    }
    private static func finalization(_ round: ModelGenerationRound) -> WriterRequestFinalization? {
        guard let fields = try? JSONDecoder().decode([String: String].self, from: Data(round.resultsJSON.utf8)),
            fields["origin"] == "writer.runtime", fields["operation"] == "finalize",
            let state = fields["status"].flatMap(WriterRequestFinalization.State.init(rawValue:))
        else { return nil }
        return .init(state: state, result: fields["result"], error: fields["error"])
    }
    public func shareWorkspace(_ id: String) async throws -> String {
        guard !closed else { throw WriterFailure.unavailable }
        let item = try await workspace(id)
        var cursor: WriterEditCursor?
        var executionIDs = Set<String>()
        var scoped: [(position: UInt64, message: WriterHistorySnapshot)] = []
        var bytes = 0
        repeat {
            let blocks = try await edits(workspaceID: id, query: "", before: cursor)
            for block in blocks.items {
                var after: UInt64 = 0
                repeat {
                    try Task.checkCancellation()
                    let page = try await historyStore.editPreviews(
                        workspace: id, scope: block.id, after: after, limit: 50)
                    for row in page {
                        try Task.checkCancellation()
                        let full = try await historyStore.message(row.id)
                        bytes += try JSONEncoder().encode(full).count
                        guard bytes <= 32 * 1024 * 1024 else { throw WriterFailure.capacity }
                        scoped.append((row.position, full))
                        if let execution = row.metadata["delegateID"] { executionIDs.insert(execution) }
                    }
                    guard page.count == 50, let next = page.last?.position else { break }
                    guard next > after else { throw WriterFailure.invalidOutput }
                    after = next
                } while true
            }
            cursor = blocks.next
        } while cursor != nil
        let messages = scoped.sorted { $0.position < $1.position }.map(\.message)
        let delegations = try await executions.requests(id, agent: "writer").filter { executionIDs.contains($0.id) }
        struct Export: Encodable {
            let workspace: WriterWorkspaceItem
            let delegations: [WriterRequestRecord]
            let messages: [WriterHistorySnapshot]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Export(workspace: item, delegations: delegations, messages: messages))
        guard data.count <= 32 * 1024 * 1024 else { throw WriterFailure.capacity }
        return String(decoding: data, as: UTF8.self)
    }
}
