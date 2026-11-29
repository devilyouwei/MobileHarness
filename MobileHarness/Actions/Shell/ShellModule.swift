import FunctionContracts

@ActionCatalog
public struct ShellModule: CapabilityModule {
    public init() {}

    public var definitions: [ActionFunction] {
        [ShellActions.waitDefinition(handler: { try await ShellActions.wait(invocation: $0) })]
    }
}
