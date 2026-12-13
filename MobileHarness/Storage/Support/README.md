# Shared storage mechanisms

StorageCore compiles [Contracts](Contracts/README.md), [StorageOperationGate](StorageOperationGate.swift) and the module's [StorageFailure](../StorageFailure.swift). Contracts define storage values and errors. The gate limits admission and joins database work during shutdown. Files and database owners decide when to open, commit and release their resources.

StorageFailureReporter forwards the original operation and cleanup errors through an injected callback. The caller supplies the bounded, nonblocking receiver.

[Storage](../README.md)
