import Foundation
import FunctionContracts

@Node(path: "Delegation", doc: "Delegation")
public final class DelegationActionApp: SelfContainedActionApp {
    static let returningTools: ReturningTools = .all
    static func modules() -> [DelegationActionApp] { [DelegationActionApp()] }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @Action(name: "ask")
    public func ask(
        @Inject(.agent.delegation) _ delegation: any DelegationAccess, question: String
    ) async throws -> DelegationQuestion {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, question.utf8.count <= 2048 else {
            throw ActionArguments.ValidationError.invalidValue("question")
        }
        return try await delegation.ask(question: question)
    }

    @Action(name: "finish", values: ["outcome": DelegationCompletion.Outcome.allCases.map(\.rawValue)])
    public func finish(
        @Inject(.agent.delegation) _ delegation: any DelegationAccess,
        summary: String, outcome: String?, description: String?
    ) async throws -> DelegationCompletion {
        guard let result = DelegationCompletion.Outcome(rawValue: outcome ?? "artifact") else {
            throw ActionArguments.ValidationError.invalidValue("outcome")
        }
        guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            (result != .declined && result != .cancelled) || summary.utf8.count <= 2048
        else { throw ActionArguments.ValidationError.invalidValue("summary") }
        let request = DelegationCompletion(summary: summary, outcome: result, description: description)
        try await delegation.finish(request)
        return request
    }
}
