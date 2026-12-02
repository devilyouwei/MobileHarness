# StorageCache — Scoped PCM Handles


Share bounded, single-use PCM streams between independent synthesis and playback owners.

## Ownership and boundaries

Compiled in StorageCache; depends only on StorageCore. The store owns bytes/handles and exact caller identity, without ModelKit, PlatformKit, scheduling or inference. Producer completion differs from player drain.

## External relationships and data flow

Runtime arrows show data or capability calls; dashed arrows show injection.

```mermaid
flowchart LR
 Producer[Speech synthesis owner] -->|register, begin, append, complete| Store[AudioCache]
 Player[Actions playback owner] -->|checkout, next, release| Store
 Scope[Agents session cleanup] -->|cancel or shutdown| Store
 Store --> Stream[BoundedMemoryStream]
 Store --> Lease[MemoryLeaseStore]
```

## Values and ownership

`AudioFormat` supports 8…192 kHz, 1…8 channels and Int16/Float32 encoding. Frames are nonempty, aligned, bounded to 1 MiB and sequenced. Callers convert backend/platform values into these independent types.

`AudioCache.Owner` is source/session/input, mapped to namespace `speech.pcm`. Default store capacity is 32, each stream allows 8 MiB and 2048 items. Queue/ready TTL and reader timeout default to nil: the owning input/session must retire handles. Terminal failures retain at most 128 tombstones without TTL; input/session retirement removes them.

`register` installs cancellation ownership, `begin` starts producer use, `checkout` admits one matching reader, and `release` retires it after playback. `complete` finishes the stream but does not prove hardware drain. Exact-owner checks prevent cross-turn reads. Scope cancellation/shutdown joins cancellation hooks and fails waiting reads; failure translation preserves producer errors.

## Stream behavior

Append rejects capacity overflow; it has no producer backpressure wait. One `next` waiter is allowed. Finish drains queued PCM then returns nil; failure/cancellation drops queued bytes and wakes the reader with the original error. Playback and inference deadlines belong to their owners. The standalone `AudioStream` initializer defaults to 1 MiB, while the shared store explicitly supplies 8 MiB.

Single-checkout handles, bounded PCM, owner-scoped cleanup and error retention.

## Related design

[Parent design](../README.md)

## Lifecycle-owned conversation and audio

Handles remain valid until completion, release, cancellation or an actual error. The stream enforces its PCM capacity. Its owner joins synthesis and playback work.

Audio continues using common bounded memory/lease contracts; no SQLite, file backend or third-party package dependency is introduced.

## Cache container

CacheContainer reuses AudioCache by session. Closing admission rejects new handles and reads. Shutdown callers join the same cleanup task. Each AudioFrame retains its original CacheBuffer.

## Failure reporting

AudioCache reports stream failures through the injected StorageFailureReporter and preserves the original error.

Normal release retires the stream. Later reads and appends on that handle fail. Cancellation and stream failure retain their own outcomes.

Public operations report admission failures at their boundary, once per failed operation.
