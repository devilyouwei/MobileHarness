# Shared storage contracts

StorageCore compiles identity, durability, fingerprints, classified snapshots and structured errors. StorageOwner identifies a namespace, source, session and input. BusinessRecordID validates and formats IDs. The owning repository allocates them.

StorageError covers operation admission, capacity, closure and scope ownership. RecordStorageError distinguishes an unpublished port, a closed scope and a failed write precondition. StorageFailure retains the component, operation, original error, source location and any cleanup failures. The injected reporter forwards that evidence to the host. A cancellation with a cleanup failure remains observable.

[Support](../README.md)

## Classified Storage State

StorageCore owns shared storage errors, native database phases and neutral storage interfaces. It contains no public State envelope, path catalog or model reflection. DatabaseStorage.phase is an observational native lifecycle property. Actions' Diagnostics.Storage owns the public State projection over typed root statistics.
