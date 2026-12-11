import Foundation

public enum WriterFailure: String, Error, Sendable {
    case unsupportedModel, invalidOutput, incomplete, capacity, unavailable, cancelled, stalled
}

/// A failure whose recovery also failed; both causes stay visible to the caller.
public struct WriterCleanupFailure: Error, Sendable {
    public let primary: any Error
    public let cleanup: any Error
}

/// A repairable tool failure; `context` carries structured diagnosis for the next model request.
public struct WriterToolFailure: Error, Sendable, CustomStringConvertible {
    public let description: String
    let context: [String: String]
    public init(_ detail: String) {
        description = String(detail.prefix(512))
        context = [:]
    }
    init(_ detail: String, context: [String: String]) {
        description = String(detail.prefix(512))
        self.context = context
    }
}

/// Vim reports an atomic command rejection as an ordinary Action receipt.
struct WriterVimRejection: Decodable {
    let outcome: String
    let errorCode: String
    let message: String
    let reference: String
    let path: String?
    let mode: String

    func failure(command: String, reference: String, dispatched: Bool) -> WriterToolFailure {
        var details = [
            "command": command, "condition": "vimCommandRejected", "errorCode": errorCode,
            "reference": reference, "mode": mode, "executed": String(dispatched),
        ]
        details["path"] = path
        return WriterToolFailure(message, context: details)
    }
}
