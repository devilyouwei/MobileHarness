/// A validated request to end a delegation. Its owner still has to settle work and report the result.
public struct DelegationCompletion: Codable, Sendable {
    public enum Outcome: String, CaseIterable, Codable, Sendable {
        case artifact, explanation, declined, cancelled
    }
    public let summary: String
    public let outcome: Outcome
    public let description: String?

    public init(summary: String, outcome: Outcome, description: String?) {
        self.summary = summary
        self.outcome = outcome
        self.description = description
    }
}

public struct DelegationQuestion: Codable, Sendable {
    public let questionID: String
    public let question: String
    public init(questionID: String, question: String) {
        self.questionID = questionID
        self.question = question
    }
}

/// Host checks and reserves an interaction for the authenticated invocation. Never wait for a reply here.
public protocol DelegationControlling: AnyObject, Sendable {
    func requestQuestion(_ question: String, input: any FunctionInput) async throws -> String
    func requestCompletion(_ completion: DelegationCompletion, input: any FunctionInput) async throws
}

public protocol DelegationAccess: Sendable {
    func ask(question: String) async throws -> DelegationQuestion
    func finish(_ completion: DelegationCompletion) async throws
}
