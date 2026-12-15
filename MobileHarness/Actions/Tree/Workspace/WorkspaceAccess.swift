/// Operations requiring the host's selection and reservation authority.
public enum WorkspaceIntent: Sendable {
    case open(String)
    case create(title: String, entry: String)
    case close(String)
    case render
}

/// The host supplies this grant for one operation. None of these fields are model arguments.
public struct WorkspaceGrant: Sendable {
    public enum Backend: Sendable { case editor, vim }
    public let backend: Backend
    public let workspaceID: String
    public let subtitle: String
    public init(backend: Backend, workspaceID: String, subtitle: String) {
        self.backend = backend
        self.workspaceID = workspaceID
        self.subtitle = subtitle
    }
}

public protocol WorkspaceControlling: AnyObject, Sendable {
    func authorize(_ intent: WorkspaceIntent, input: any FunctionInput) async throws -> WorkspaceGrant
    func attribute(_ workspaceID: String?, input: any FunctionInput) async throws
}

public protocol WorkspaceAssignment: Sendable {
    func authorize(_ intent: WorkspaceIntent) async throws -> WorkspaceGrant
    func attribute(_ workspaceID: String?) async throws
}
