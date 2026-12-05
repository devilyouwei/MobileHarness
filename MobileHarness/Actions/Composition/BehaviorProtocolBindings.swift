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

    private static func toolResultPolicy(for path: ActionIdentifier) -> ActionBinding.DirectResultPolicy {
        switch (path.domain, path.function) {
        case ("Album", "list"), ("Artifacts", _), ("Web", _), ("UI", _), ("Settings", _),
            ("NexArm", "control"), ("Expression", "setLoading"):
            return .returning
        case ("History", let name)
        where ["clearLogs", "startNew", "summarize", "delete", "list", "read"].contains(name):
            return .returning
        case ("Camera", let name) where name != "performAlbum":
            return .returning
        default:
            return .completionOnly
        }
    }
}
