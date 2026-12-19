# Core tests

These tests cover persistence, container startup, failure, cancellation and cleanup through real interfaces and explicit fixtures. Model and device checks require separate opt-in.

## Files

- [StorageContainerTests.swift](StorageContainerTests.swift)
- [StorageRuntimeTests.swift](StorageRuntimeTests.swift) verifies that reopening the store interrupts pending generation but preserves the active Assistant task.
- [StorageTests.swift](StorageTests.swift)
