import AgentCore
import FunctionContracts

/// Startup permission coverage, separate from behavior construction and effect execution.
public enum CapabilityCoverage {
    public static func validate(
        catalog: ActionCatalogSnapshot, capabilities: [CapabilityRegistry], locallyExecutedTools: Set<String> = []
    ) throws {
        guard capabilities.count <= 128, locallyExecutedTools.count <= 128 else { throw HarnessError.queueFull }
        for capability in capabilities {
            for action in capability.actions.map(\.path) + capability.internalActions.map(\.path) {
                guard catalog.descriptor(for: action, route: .action) != nil
                else { throw HarnessError.forbiddenFunction }
            }
            for path in capability.tools.map(\.path) + capability.internalTools.map(\.path) {
                if locallyExecutedTools.contains(path) { continue }
                guard let member = ActionIdentifier(path: path), catalog.descriptor(for: member, route: .tool) != nil
                else { throw HarnessError.forbiddenTool }
            }
        }
    }
}
