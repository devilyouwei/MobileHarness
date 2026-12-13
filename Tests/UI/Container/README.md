# Container tests

These tests use production interfaces and explicit test doubles to verify presentation state, native entry points, failures, cancellation and cleanup. Real-model and device tests require explicit opt-in.

## File ownership

- [IslandIntegrationTests.swift](IslandIntegrationTests.swift) covers Island activity integration, including the leading interruption icon and preservation of collapsed and expanded task states.
- [UIContainerTests.swift](UIContainerTests.swift) covers the UI container.
