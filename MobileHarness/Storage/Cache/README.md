# Bounded in-memory cache

CacheContainer owns a shared byte budget, named buffer ports, per-session audio caches and a separate camera image cache. A CacheLease keeps an immutable CacheBuffer alive through synchronous reads. Removing its key leaves its bytes charged until the last lease releases them.

The default byte store admits 256 objects and 64 MiB, with up to 256 leases per object. Capacity exhaustion rejects the request. At most 64 audio scopes can be open. Reusing an active scope returns its existing [audio cache](Audio/README.md). Closure fences new operations before joining streams and releasing held resources.

## Passive state reads

CacheContainer.stateSnapshot returns StorageCore.StorageStateSnapshot directly, with all budgets, handle counts and closure in Runtime and a matching snapshot.stateDescriptor. BufferCache.runtimeStatistics is the low-level locked observation used to compose the container State; it is not another container State format. It neither acquires a buffer lease nor creates an audio scope. Retained bytes include live leased storage, so removing a key does not imply memory release.

CacheContainer.swift owns the Cache entry/lifecycle and namespaces; BufferCache.swift owns immutable buffers and leases.

## Session image cache

[`Image/`](Image/)

[PreviewImageCache.swift](Image/PreviewImageCache.swift) owns one reopenable scope with a single capture reservation and up to 20 immutable originals. It validates scope, ID, bytes and dimensions. Publish commits the new image and any oldest-entry eviction atomically. Failure before publish preserves existing entries. The independent 112 MiB budget allows up to 4 MiB per original, up to 1 MiB per analysis copy and one 4 MiB reservation.

A mutex serializes cache operations. Read returns original bytes, mark changes disposition metadata, and selection release removes analysis bytes. Session end clears entries and reservations. Root close seals the cache. The caller owns numbering, selection, session timing and any durable save.
