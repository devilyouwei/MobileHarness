public enum ToolRegistrationError: Error, Equatable, Sendable {
    case invalidDefinition(String)
}
public protocol ToolModule: Sendable { var definitions: [ActionBinding] { get } }
