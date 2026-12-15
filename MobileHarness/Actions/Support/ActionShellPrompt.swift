import ExecutionRuntime
import Foundation

public enum ActionPromptError: Error, Equatable {
    case missing(String)
    case unresolvedPlaceholder(String)
}

/// How the Shell schedules Action calls: call forms, Channels, wait, failures and limits.
/// The caller places it directly before the tree it governs.
public struct ActionShellPrompt: Sendable {
    public let markdown: String

    public init(language: String = "en") throws {
        let variants = CompiledAppIndex.prompts["Shell"]
        guard var text = variants?[language] ?? variants?["en"] else { throw ActionPromptError.missing("Shell") }
        let limits = [
            "pairs": ExecutionLimits.Scheduling.pairedGroupsPerScope,
            "depth": ExecutionLimits.Scheduling.pairedGroupDepth,
            "rootCalls": ExecutionLimits.rootChannelCapacity,
            "channelCalls": ExecutionLimits.businessChannelCapacity,
            "channels": ExecutionLimits.defaultNamedChannels,
        ]
        for (key, value) in limits {
            text = text.replacingOccurrences(of: "{{" + key + "}}", with: String(value))
        }
        guard !text.contains("{{") else { throw ActionPromptError.unresolvedPlaceholder("Shell") }
        markdown = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
