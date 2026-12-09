/// Native role lifecycle/accounting facts. Public State reflection belongs to Actions Diagnostics.
public struct AgentRoleActivity: Sendable {
    public let id: String
    public let phase: String?
    public let queuedInputs: Int?
    public let processedInputs: Int?
    public let installed: Bool
    public let closed: Bool
}
