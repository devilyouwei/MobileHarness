# Actions test support

## Execution and isolation

Scheduled fixtures reuse an ExecutionOwner when jobs belong to the same operation. enqueueFixture acquires the current lease with that handle. ResolvedCallSupport supplies synthetic NodeInvocation values for uninstalled or malformed fixture paths. Direct fixtures carry optional round correlation without opening a batch. Each Tool runs in a bounded test invocation context which closes on return or failure. Normalizing a random ID preserves the original FunctionRequest and its scalar types.

Ordinary tests may run concurrently. Timing-sensitive and native presentation suites run separately; their failures remain visible. Tests use explicit endpoints and synthetic media where real hardware is outside the tested boundary.

## Files

- [ActionCatalogFixture.swift](ActionCatalogFixture.swift) installs the Actions declarations and their localized metadata for catalog assertions.
- [ActionTestRegistry.swift](ActionTestRegistry.swift) supplies scheduled and direct fixtures for injected handlers. They use the production function contracts and executor. Mutable handler registration exists only in test hosts.
- [BehaviorContractFixtures.swift](BehaviorContractFixtures.swift) supplies invocation adapters, partial host assemblies and typed UI effect substitutes. NexArm fixtures take the bound definitions from a concrete App and install only their intended functions. ClosureExpressionPort, ClosureAvatarUpdates and ClosureFeedbackPort inject typed effects and report unconfigured operations. UnusedProviderSettings and UnusedResourceInventory fail if a test crosses its declared boundary.
- [ResolvedCallSupport.swift](ResolvedCallSupport.swift) supplies test-owned call resolution helpers.
