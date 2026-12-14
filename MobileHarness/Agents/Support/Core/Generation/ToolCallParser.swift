import Foundation
import FunctionContracts

/// Consumes a complete model-native tool call; XML actions do not enter this protocol.
public enum ToolCallParser {
    public static func parse(id: String, alias: String, argumentsJSON: Data, capabilities: CapabilityRegistry) throws
        -> NodeInvocation
    {
        try capabilities.resolveTool(alias, scalarArguments: decodeArguments(argumentsJSON), id: id)
    }

    public static func decodeArguments(_ data: Data) throws -> [String: ActionArgumentValue] {
        do { return try JSONDecoder().decode([String: ActionArgumentValue].self, from: data) } catch {
            throw GenerationError.invalidParameters
        }
    }
}
