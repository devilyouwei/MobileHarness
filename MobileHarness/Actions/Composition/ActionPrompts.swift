import ExecutionRuntime
import Foundation
import FunctionContracts

public enum ActionPromptError: Error, Equatable {
    case missing(String)
    case unresolvedPlaceholder(String)
}

/// How the Shell schedules Action calls: call forms, Channels, wait, failures and limits.
/// The caller places it directly before the tree it governs.
public struct ActionShellPrompt: Sendable {
    public let markdown: String

    public init(language: String = "en") throws {
        markdown = try ActionPromptSource.render(
            "Shell", language: language,
            values: [
                "pairs": ExecutionLimits.Scheduling.pairedGroupsPerScope,
                "depth": ExecutionLimits.Scheduling.pairedGroupDepth,
                "channelCalls": ExecutionLimits.defaultPendingCallsPerChannel,
                "channels": ExecutionLimits.defaultNamedChannels,
            ])
    }
}

private enum ActionPromptSource {
    /// Exact language with English fallback, like Node Instructions.
    static func render(_ name: String, language: String, values: [String: Int] = [:]) throws -> String {
        let variants = CompiledAppIndex.prompts[name] ?? [:]
        guard var text = variants[language] ?? variants["en"] else { throw ActionPromptError.missing(name) }
        for (key, value) in values {
            text = text.replacingOccurrences(of: "{{" + key + "}}", with: String(value))
        }
        guard !text.contains("{{") else { throw ActionPromptError.unresolvedPlaceholder(name) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
