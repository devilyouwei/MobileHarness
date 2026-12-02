# Shared storage mechanisms

StorageCore compiles [Contracts](Contracts/README.md), [Memory](Memory/README.md) and the module's [StorageFailure](../StorageFailure.swift). Contracts define storage values and errors. Memory provides bounded streams, leases and operation admission. Cache, Files and database owners decide when to open, commit and release their resources.

StorageFailureReporter forwards the original operation and cleanup errors through an injected callback. The caller supplies the bounded, nonblocking receiver.

[Storage](../README.md)
