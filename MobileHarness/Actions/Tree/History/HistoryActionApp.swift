import Foundation
import FunctionContracts
import StorageCore
import UI

@Node(path: "History", doc: "History")
public final class HistoryActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .only(["clearLogs", "startNew", "summarize", "delete", "list", "read"])

    static func bind(
        history: any HistoryQueryCapability,
        historyMutations: any HistoryMutationCapability,
        ui: UIContainer?,
        fullHistory: (any HistoryFullReadCapability)?
    ) -> ActionAppBinding {
        .init(
            HistoryActionApp.self,
            [
                HistoryActionApp(
                    conversation: HistoryConversationCommands(history: history, mutations: historyMutations),
                    view: ui.map { HistoryView(ui: $0) },
                    nativeFullReads: fullHistory)
            ])
    }

    private let conversationSource: HistoryConversationCommands?
    private let viewSource: HistoryView?
    private let nativeFullReads: (any HistoryFullReadCapability)?
    init(
        conversation: HistoryConversationCommands? = nil,
        view: HistoryView? = nil,
        nativeFullReads: (any HistoryFullReadCapability)? = nil
    ) {
        self.conversationSource = conversation
        self.viewSource = view
        self.nativeFullReads = nativeFullReads
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { conversationSource != nil || $0.path == Self.readFullDeclaration.path }
    }

    @Action(name: "readFull", native: true, timeout: .seconds(120))
    public func readFull(_ input: any FunctionInput) async throws {
        try await HistoryReadAdapter.perform(input, using: nativeFullReads ?? UnavailableHistoryRead())
    }

    public var appStates: [BoundAppState] { viewSource == nil ? [] : nodeStates }

    @State(name: "presentation", type: HistoryViewFacts.stateSchema)
    public func presentation() async throws -> MultimodalContextSnapshot {
        guard let source = viewSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(name: "clearLogs", parameters: [.init("requestID", required: false)])
    public func clearLogs(invocation: any FunctionInput) async throws {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        try await source.clearLogs(invocation: invocation)
    }

    @Action(name: "startNew")
    public func startNew(invocation: any FunctionInput) async throws -> String {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.startNew(invocation: invocation)
    }

    @Action(name: "summarize", parameters: [.init("id")], timeout: .seconds(60))
    public func summarize(invocation: any FunctionInput) async throws {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        try await source.summarize(invocation: invocation)
    }

    @Action(name: "delete", parameters: [.init("id")])
    public func delete(invocation: any FunctionInput) async throws {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        try await source.delete(invocation: invocation)
    }

    @Action(
        name: "list",
        parameters: [.init("offset", type: .string, required: true), .init("limit", type: .string, required: true)])
    public func list(invocation: any FunctionInput) async throws -> String {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.list(invocation: invocation)
    }

    @Action(
        name: "read",
        parameters: [
            .init("id", type: .string, required: true), .init("offset", type: .string, required: true),
            .init("limit", type: .string, required: true),
        ])
    public func read(invocation: any FunctionInput) async throws -> String {
        guard let source = conversationSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.read(invocation: invocation)
    }

}

private struct UnavailableHistoryRead: HistoryFullReadCapability {
    func read(_ query: HistoryReadQuery) throws -> HistoryReadResult { throw HistoryQueryError.unavailable }
}
