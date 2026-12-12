import CallRuntime
import FunctionContracts

/// Both call routes are available for each installed function. Tool feedback policy is independent of routing.
public struct BehaviorProtocolBindings {
    public static func bind(_ function: ActionFunction) throws -> ActionBinding {
        let binding = ActionBinding(
            function: function, protocols: [.action, .tool], executionPolicy: .direct,
            directResultPolicy: toolResultPolicy(for: function.path))
        try binding.validate()
        return binding
    }

    private static let returningTools = CompiledAppIndex.apps.map { (domain: $0.id, policy: $0.returningTools) }

    private static func toolResultPolicy(for path: ActionIdentifier) -> ActionBinding.DirectResultPolicy {
        returningTools.first { $0.domain == path.domain }?.policy.contains(path.function) == true
            ? .returning : .completionOnly
    }
}

enum ReturningTools {
    case all
    case only(Set<String>)
    case except(Set<String>)

    func contains(_ member: String) -> Bool {
        switch self {
        case .all: true
        case .only(let members): members.contains(member)
        case .except(let members): !members.contains(member)
        }
    }
}
