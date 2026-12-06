import Foundation
import FunctionContracts

public enum SpeakingPolicyTransition {
    public static let literalPrefix = "literal:"

    public static func wakeCondition(_ value: String?, enabled: Bool) throws -> String? {
        guard let condition = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard !enabled, !condition.isEmpty, condition.utf8.count <= 512, condition != literalPrefix else {
            throw ActionArguments.ValidationError.invalidValue("wakeCondition")
        }
        return condition
    }

    public static func project(
        enabled: Bool, condition: String?, previous: SpeakingPolicySnapshot
    ) -> SpeakingPolicySnapshot {
        .init(
            enabled: enabled,
            wakeCondition: enabled ? nil : condition ?? (previous.enabled ? nil : previous.wakeCondition))
    }
}
