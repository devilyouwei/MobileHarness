# Inference Data, Sessions and Resource Admission

InferenceAdmission closes synchronously and advances the generation. Suspension cancels and joins loads and leases while retaining loaded weights. Shutdown is terminal. InferenceSession delivers its failure once to its observer, including an observer installed after failure.

## Summary

Model-neutral media/request identity, single-consumer streams and adapter-facing managed resource handles.

## Ownership and boundaries

Core owns no capture, files/network, provider selection or business state. ModelContext is defined here and controlled by Management through its narrow SPI; adapters acquire/release leases and implement finite cooperative native work.

## External relationships and data flow

The diagram shows runtime calls and data flow, not compilation dependencies.

```mermaid
flowchart LR
 Provider[Provider worker] -->|Acquire and release matching lease| Resource[ModelResource]
 Provider -->|Emit or terminate| Emitter[InferenceEmitter]
 Emitter --> Session[InferenceSession]
 Session -->|Events and terminal outcome| Consumer[Capability consumer]
 Consumer -->|Cancel| Session
 Session -->|Termination callback| Control[Provider cancellation owner]
 Control -->|Signal cancellation| Provider
```

## Stream admission

InferenceContext carries opaque requestID/scopeID values. Core never interprets an application scope or selects a provider.

StreamLimits defaults to capacity 64/maximumEventBytes 4096. Positive finite capacity×bytes is overflow-checked; nil capacity permits unbounded event count; maximumEventBytes=nil removes the single-event byte ceiling independently of count admission. Negative byte estimates remain invalid. InferenceEmitter.yield rejects a full buffer; it never silently drops. yieldSuspending lets one serialized producer wait for capacity and wakes on consume/cancel/termination; it does not wait when capacity is nil. A second producer capacity waiter fails.

InferenceEvents permits one iterator. Check failure/cancellation before and after awaiting next; terminal error prevents delivery of buffered events. Normal finish drains accepted events. Cancel, consumer cancellation or handle destruction triggers a fast nonblocking adapter termination callback; consumers breaking early must cancel explicitly. Byte estimates are payload accounting, not measured total process memory.

## Managed resource lifetime

A ModelContext owns at most one ModelResource. Concurrent loads share a task within maximumLoadWaiters. ModelLoadGate enforces maximumConcurrentLoads. Resources default to exclusive leases. A concurrent resource tracks leases by ID and drains them all before unload. One waiter's cancellation leaves other waiters intact.

Unload gates new load/acquire and waits for active lease cleanup; completion releases usage, not weights. Shutdown additionally cancels registered active work and is terminal. Atomic memory pressure eviction skips loading/active/closing resources. Maintenance SPI gates retained handles through unload/disk removal; partial barriers release on failure.

## Data and error contracts

AudioFormat/AudioFrame validates model PCM and metadata, separate from PlatformKit/Storage values. ImageFrame accepts tightly packed upright RGB8 or retained read-only BGRA NativeImageBuffer with quarter-turn orientation, at most 4096 per dimension/4,194,304 pixels. The producer must not mutate retained storage. Encoded-image decoding/model tensors remain outside Core.

ModelResourceState is residency (unloaded/loading/ready/unloading/closed or unmanaged), not availability. CapabilityError/Availability provide neutral typed diagnostics; consumers localize and choose recovery.

## Shared worker cancellation

InferenceTaskControl provides install/cancel/finish for one worker per request across Gemma, MOSS, Kokoro and OpenAI. Duplicate installation cancels the rejected worker and throws CapabilityError.inputBusy. Cancellation is idempotent, reaches late installation and runs outside the mutex. Finish releases the task reference and prevents a fast worker's late installation from retaining it again. Providers own joined cleanup and lease release; HTTP registration/cancellation remains OpenAI-owned. No worker queue or forced native interruption is introduced.

## Initialization and layer isolation

ModelLoadGate requires an explicit positive maximumConcurrentLoads. ModelContext requires an injected gate and positive maximumLoadWaiters; invalid configuration throws CapabilityError.invalidRequest. Context creation and resource acquisition do not choose production defaults. Owning runtimes share a gate when cross-resource admission is needed. Core sources typecheck together independently of the Language/Speech/Vision contract sources, Management and provider implementations.

## Related design

[Parent design](../README.md)

[ModelFailure](../../ModelFailure.swift) preserves the underlying error and the source location where it was wrapped. InferenceAdmissionError distinguishes unavailable and stopped resources.

Loading callbacks track actual waits for an uncached resource. A cached load returns immediately. A failed shared load reports the original error to its waiters.

## Passive inference activity

ModelContext's management SPI reads an existing resource's inferenceActive flag. The flag follows its authoritative active lease, including acquire/cleanup barriers; it creates no resource and performs no load. Resource phase and lease activity are separate observations.

InferenceSession.phase exposes queued/running/finished/failed/cancelled; emitter marks execution start. Chat adapters bind waitForCompletion to their native worker cleanup. Cancelling a stream suppresses delivery immediately, while its owner can join actual provider exit before releasing serial execution.

`InferenceSession.acceptedEventCount` reports cumulative output events accepted by its bounded queue. A consumer can compare its processed count to this value when making a decision that depends on observing all output emitted so far.

InferenceSession.withCleanup scopes event consumption and joins native cleanup on success, parse/storage errors, early return and cancellation. An already drained normal terminal remains finished; cancelling unconsumed buffered output still suppresses its delivery.

## External state listeners

SignalListener.swift defines ModelKit-owned SignalListener and StateSignalListener for passive SDK facts. Artifact revisions are latest-value, generation-bound, single-consumer subscriptions; source capacity is 16. cancel/join detach only the observer and do not unload a model or cancel downloads. ApplicationControl owns the observation task, cancels/joins it across foreground replacement, and then closes the handle. ModelKit imports no UI/Agents contract for this path.

## Invocation metadata

`InferenceMetadata.swift` defines the neutral identity, timing and usage values. Each `InferenceSession` exposes its read-only metadata snapshot. Provider and forwarding sessions can share one request-local recorder through the adapter SPI. A prepared or queued session can carry identity before execution. Timing starts beyond the preparation boundary. Terminal metadata is available after joining cleanup, and partial evidence stays readable on failure or cancellation. Optional fields express missing observations.

A consumer that cannot wait for a load uses `ModelResource.acquireIfReady()`.
It checks admission and residency atomically, and acquires a lease only when the
resource is immediately usable.

Cancelling unload is nonterminal. It cancels the load task, invokes admitted lease cancellation callbacks, handles callbacks installed during the transition, and joins release before clearing residency.
