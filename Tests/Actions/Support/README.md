# Actions test support

## Execution and isolation

Ordinary tests may run concurrently. Timing-sensitive and native presentation suites run separately; their failures remain visible. Tests use explicit endpoints and synthetic media where real hardware is outside the tested boundary.

## Files

- [ActionCatalogFixture.swift](ActionCatalogFixture.swift) installs bundled metadata for catalog assertions.
- [ActionTestRegistry.swift](ActionTestRegistry.swift) supplies test-owned registry construction.
- [BehaviorContractFixtures.swift](BehaviorContractFixtures.swift) supplies invocation adapters, partial host assemblies and typed UI effect substitutes. NexArm fixtures take the bound definitions from a concrete App and install only their intended functions. ClosureExpressionPort, ClosureAvatarUpdates and ClosureFeedbackPort inject typed effects and report unconfigured operations. UnusedProviderSettings and UnusedResourceInventory fail if a test crosses its declared boundary.
- [ResolvedCallSupport.swift](ResolvedCallSupport.swift) supplies test-owned call resolution helpers.
