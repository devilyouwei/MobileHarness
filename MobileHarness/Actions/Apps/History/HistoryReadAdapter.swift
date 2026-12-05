import Foundation
import FunctionContracts
import UI

public enum HistoryReadAdapter {
    public static func fullReadFunction(using reads: any HistoryFullReadCapability) -> ActionFunction {
        let path = HistoryActionApp.nodeDefinition.member("readFull")
        let doc: ActionDocTable = "History"
        return ActionFunction(
            path: path, displayName: ActionLocalization.title(path: path, table: doc),
            kind: .finite, completion: ActionLocalization.completion(path: path, table: doc),
            timeout: .seconds(120),
            handler: { invocation in
                try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
                guard let request = invocation.attachment as? HistoryReadInvocation else {
                    throw HistoryQueryError.missingConversation
                }
                try await request.accept(invocation)
                do {
                    let query: HistoryReadQuery
                    switch request.input {
                    case .refresh: query = .snapshot
                    case .conversation(let id): query = .conversation(id)
                    case .message(let id): query = .message(id)
                    case .page(let id, let after, let taskID): query = .page(id: id, after: after, taskID: taskID)
                    case .archives(let before): query = .archives(before: before)
                    default: throw HistoryQueryError.missingConversation
                    }
                    let result = try await reads.read(query)
                    try Task.checkCancellation()
                    try result.validate()
                    let reply: HistoryReply
                    switch result {
                    case .snapshot(let value): reply = .snapshot(value)
                    case .conversation(let value):
                        reply = .conversation(try HistoryPresentationAdapter.conversation(value))
                    case .archives(let values):
                        reply = .archives(
                            try values.map(HistoryPresentationAdapter.conversation))
                    }
                    try await request.complete(reply)
                } catch {
                    await request.fail(error)
                    throw error
                }
            })
    }
}
