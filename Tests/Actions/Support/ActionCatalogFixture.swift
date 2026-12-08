import Testing

@testable import Actions
@testable import Agents

struct ActionCatalogFixture: TestTrait, TestScoping {
    private static let installation = Result {
        try AgentConfigurations.installDeclarations(
            CapabilityModules.declarations, localTools: AgentContracts.localTools,
            translations: ActionLocalization.translations(
                for: CapabilityModules.declarations))
    }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void)
        async throws
    {
        try Self.installation.get()
        try await function()
    }
}
extension Trait where Self == ActionCatalogFixture {
    static var actionCatalog: Self { Self() }
}

@Suite(.serialized) struct LiveRuntimeTests {}

/// Writer tests exercise both phases using the packaged workspace and file declarations.
func writerFixtureDirectory() throws -> ActionCapabilityDirectory {
    try ActionCapabilityDirectory(root: CapabilityModules.tree(for: fixtureActionAssembly()))
}
