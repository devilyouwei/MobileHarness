# Shared storage contracts

StorageCore compiles identity, durability, fingerprints, classified snapshots and structured errors. StorageOwner identifies a namespace, source, session and input. BusinessRecordID validates and formats IDs. The owning repository allocates them.

RecordStorageError distinguishes an unpublished port, a closed scope and a failed write precondition. StorageFailure retains the component, operation, original error, source location and any cleanup failures. The injected reporter forwards that evidence to the host. A cancellation with a cleanup failure remains observable.

[Support](../README.md)

## Classified Storage State

[StorageStateSnapshot.swift](StorageStateSnapshot.swift) defines the Codable/Sendable path, Business, Runtime, health/issues, path-only child references, collection time and descriptor metadata used directly by all Storage containers and the database port. It is shared within StorageCore so Cache/Files/Database never depend on the root Storage target. Value includes exact UInt64 counters, scalar/structured data and null unknowns. The contract contains no consumer-specific visibility rule or mutable state.

All Container/node reads use stateSnapshot() async throws. Reference is Codable path-only metadata; Reader is an unencoded weak-owner capability for exact lookup, and Descriptor.children contains indices rather than descendant descriptors.

WorkspaceID validates the canonical workspace_N reference and derives the confined writer/workspace_N storage path. It formats identities without allocating them. Workspace and Assistant Task numbers are independently committed by their owning repositories; UUIDs are reserved for execution/evidence identities. Dialog history has a readable dialog_N reference and a separate persisted UUID trace identity.
