import Foundation

public enum ModelRequestLogUpdate: Sendable {
    case request(method: String, url: String, headers: [String: String], body: Data, at: Date)
    case response(status: Int, headers: [String: String], at: Date)
    case bytes(Data, at: Date)
    case finished(at: Date, error: String?)
}
public struct ModelRequestLog: Sendable {
    public let requestJSON: String
    public let responseJSON: String
    public let format: String
    public let captureState: String
    public let promptAttempts: [ModelRequestPromptAttempt]?
    public init(
        requestJSON: String, responseJSON: String, format: String = "local", captureState: String = "completed",
        promptAttempts: [ModelRequestPromptAttempt]? = nil
    ) {
        self.requestJSON = requestJSON
        self.responseJSON = responseJSON
        self.format = format
        self.captureState = captureState
        self.promptAttempts = promptAttempts
    }
}

public struct ModelRequestPromptAttempt: Codable, Sendable {
    public let index: Int64
    public let format: String
    public let captureState: String
    /// The latest attempt uses the enclosing request log's body.
    public let requestJSON: String?

    public init(index: Int64, format: String, captureState: String, requestJSON: String?) {
        self.index = index
        self.format = format
        self.captureState = captureState
        self.requestJSON = requestJSON
    }
}
