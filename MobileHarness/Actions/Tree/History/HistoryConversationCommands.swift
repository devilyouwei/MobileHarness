import Foundation
import FunctionContracts
import StorageCore
import UI

/// History.Conversation function ownership.
public final class HistoryConversationCommands: Sendable {
    private let queries: (any HistoryQueryCapability)?
    private let mutations: (any HistoryMutationCapability)?

    public init(history: (any HistoryQueryCapability)? = nil, mutations: (any HistoryMutationCapability)? = nil) {
        self.queries = history
        self.mutations = mutations
    }

    public func clearLogs(invocation: any FunctionInput)
        async throws
    {
        guard let history = mutations else { throw HistoryQueryError.unavailable }
        let input = invocation.call.parameters["requestID"]
        guard input == nil || BusinessRecordID(rawValue: input ?? "")?.kind == .request else {
            throw ActionArguments.ValidationError.invalidValue("requestID")
        }
        try await history.clearRequestLogs(requestID: input)
    }

    public func startNew(invocation: any FunctionInput)
        async throws -> String
    {
        guard let history = mutations else { throw HistoryQueryError.unavailable }
        try Task.checkCancellation()
        let archived = try await history.startNew()
        try Task.checkCancellation()
        return "{\"archived\":" + (archived.map { "\"" + $0 + "\"" } ?? "null") + "}"
    }

    public func summarize(invocation: any FunctionInput)
        async throws
    {
        guard let history = mutations else { throw HistoryQueryError.unavailable }
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        let rawID = try arguments.requiredString("id", maximumUTF8Bytes: 36)
        guard let id = BusinessRecordID(rawValue: rawID), id.kind == .dialog else {
            throw ActionArguments.ValidationError.invalidValue("id")
        }
        try await history.summarizeArchived(id.rawValue)
        try Task.checkCancellation()
    }

    public func delete(invocation: any FunctionInput) async throws {
        guard let history = mutations else { throw HistoryQueryError.unavailable }
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        let rawID = try arguments.requiredString("id", maximumUTF8Bytes: 36)
        guard let id = BusinessRecordID(rawValue: rawID), id.kind == .dialog else {
            throw ActionArguments.ValidationError.invalidValue("id")
        }
        try await history.deleteArchived(id.rawValue)
        try Task.checkCancellation()
    }

    public func list(invocation: any FunctionInput) async throws
        -> String
    {
        guard let history = queries else { throw HistoryQueryError.unavailable }
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        let offset = try arguments.requiredInt("offset", range: 0...64)
        let limit = try arguments.requiredInt("limit", range: 1...5)
        let result = try await history.list(offset: offset, limit: limit)
        try Task.checkCancellation()
        guard result.utf8.count <= 1800 else { throw HistoryQueryError.resultTooLarge }
        return result
    }

    public func read(invocation: any FunctionInput) async throws
        -> String
    {
        guard let history = queries else { throw HistoryQueryError.unavailable }
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        let rawID = try arguments.requiredString("id", maximumUTF8Bytes: 36)
        let reference = try HistoryConversationReference(rawID)
        let offset = try arguments.requiredInt("offset", range: 0...1_000_000)
        let limit = try arguments.requiredInt("limit", range: 1...2)
        let result = try await history.read(reference: reference, offset: offset, limit: limit)
        try Task.checkCancellation()
        guard result.utf8.count <= 1800 else { throw HistoryQueryError.resultTooLarge }
        return result
    }
}
