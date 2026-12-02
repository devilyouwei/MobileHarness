# Private role context and state

AgentContextRepository owns the role's mutable AgentContext. Each transaction takes a FIFO slot, copies the current value, applies the mutation, increments its revision and validates the result. It installs the new value only after the optional persistence hook succeeds. Up to sixteen callers can wait. Model and device work run outside this critical section.

```mermaid
flowchart LR
    Input["Role mutation"] --> Slot["Acquire transaction slot"]
    Slot --> Edit["Copy, update and validate"]
    Edit --> Commit["Optional persistence hook"]
    Commit --> Replace["Replace private context"]
    Replace --> Snapshot["Read decision snapshot"]
```

<a id="agent-state-variables"></a>

## State variables and Skill retention

AgentTaskSkillState tracks loaded roots, dependencies and use by in-flight decisions. A used Skill renews its retention count. Completed user decisions age unused Skills. Eviction selects eligible least-recently-used roots and preserves active dependencies. State variables and trigger declarations live in AgentStateVariables and AgentStateTriggers. The role owns its task semantics and durable history.

[AgentStateVariables](AgentStateVariables.swift) validates declared types and access before a write. The prompt renderer reads the committed values. The default Skill policy allows three non-base Skills and 24 KiB of expanded content. Up to 32 in-flight decisions can protect their selected Skills from eviction.

## Task and Skill lifecycle

A goal record is opened by the `task` trigger with an already committed Task ID. The Chat worker validates a candidate, inserts running in SQLite, binds memory, and explicitly closes a failed binding. Recent Skill counters/Decision-use sets, goal registries/views, queues and awaiting-feedback stages remain memory-only. For full-duplex or trusted host clearing, the Context transaction validates the candidate, commits the business record and publishes terminal goal and history state together. Non-duplex model-driven completion marks the goal finishing and settles when its decision joins. A failed or interrupted finish returns the goal to waitingUser.

Goal entry preserves ordinary background context and complete current-goal evidence. Only terminal goals compress their process at the first source position; sources remain queryable. Clearing `task` ends the decision. Camera/media access does not require a goal.

## Container context read path

AgentStateContext owns a single exact-path resolver and session generations, never facts or a Task mirror. App supplies the classified node reader; AgentStateBindings adapts the complete Business dictionary. Skill.useStates alone selects sources on each request. No path or field list is duplicated in Assistant. Nested Business arrays/objects remain intact; Runtime, health/issues, metadata and child indices are excluded. Reads never traverse children or start devices.

A missing, unreadable or malformed node has no meaningful value (null, or only nulls): it is omitted from the model context entirely (no null, placeholder or diagnostic is injected), and the State log shows the variable as empty. Sources encode only their value, with no availability wrapper. Exception messages and producer diagnostics are not copied. Other selected sources continue. Cancellation, context closure, generation changes and byte/count limits remain fatal. The adapter bounds raw nodes at 256 KiB. Context admits 32 names and 64 sessions, with 8 KiB per source and 16 KiB in total. Sources are read sequentially outside the lock and generation is checked after collection. Empty selection performs no reads. There is no polling, caching or retry.

Explicit register(source:) remains available for standalone typed hosts/test fixtures (256 entries); those ports own their serialization/failure semantics. Production installs only the unified resolver. Closing removes both ports and resolver. This mechanism does not decide Skill scope or execution permission.

## Private Task and Skill projection

AgentContextRepository remains the private actor-owned source for the role's AgentContext. Chat takes one committed value for the request's Skill IDs, effective function catalog, teaching and AgentTaskSkillState.contextSnapshot(session:). Business reads happen afterward and do not extend the private transaction lock.

The system prompt includes instructions and authorized actions from the loaded Skills. The Agent's own variables, including the current goal (`task`), form the `## AGENT STATE` section (see [Agent state variables](#state-variables-and-skill-retention)). Task IDs, task arrays, runtime delegation registries/views, grants, input bindings and retention counters are not serialized into either block. The loaded Skill list is the role's effective capability set.

Private Skill transitions, retained history and actual execution outcomes can change later requests, but collecting context does not perform a transition. Goal creation/terminal records are separately committed through the injected Task repository; production does not persist or restore a whole active AgentContext snapshot. Message placement and history/feedback composition belong in [Assistant](../../Assistant/README.md#request-state-assembly), and the cross-module overview belongs in the [overall design](../../../README.md#container-state-read-path).

### Current facts before explicit queries

BasicInteraction uses sufficient CURRENT STATE facts directly before function/Skill selection. The role-owned application summary, passive platform.* facts and selected UI/business snapshots are read for each actual request; reading an observed value does not force its native producer to update. Query Actions provide missing/stale details only under their specific contracts. They may share an owner with State without creating duplicate state. No generic environment query is exposed or registered. Queries cannot override unknown/unavailable readiness, initiate undeclared probes or replace actual effect feedback. The context builder does not suppress model calls automatically; normal catalog/authorization validation rejects removed addresses.

## Reflexivity disclosure boundary

The producer classifies its own complete node data; Assistant chooses Business fields only after the exact Skill selection. Child indices and runtime reader references are separate from state values. Internal programs can explicitly traverse indices through App diagnostics and choose different data; their traversal/summary is never inherited by Assistant. Changes to Task/Skill/catalog and native effect validation retain their independent contracts.

residentSnapshot() returns the last initialized committed Context without acquiring the transaction slot, restoring persistence or mutating state. Before initialization it returns nil; an in-flight commit leaves the previous committed value readable. Role State reads use their owning Agent’s residentContext() accessor; Agent start() performs the existing initialization through snapshot(). Operational snapshot()/transaction semantics remain unchanged, including validation, recovery and explicit persistence failure.

ui.windows reports windowID/title/content/mode/phase and focusedID from the UI owner. The Camera and Vision, ApplicationControl and BasicInteraction Skills select it explicitly. It contains no capture, media or Task authority.

AgentStateContext registers scope-aware multimodal readers/reset callbacks alongside ordinary facts. multimodalSnapshot reads only selected sources, checks session generation and enforces 8 KiB/source, 16 KiB facts and five images. snapshot remains a text-only facade. synchronize resets explicit selections when the committed dialog identity changes; Skill visibility does not reset media. Sources own bytes and lifecycle.

The shared Chat projection combines snapshot images with the current input's user message. Source/image metadata and the one-based attachment mapping live in system State; the source snapshot still owns selection and bytes, with no role-specific image-message generation.

Multimodal snapshots retain source-owned private resourceScope bindings and image scopes outside facts JSON. Camera withholds facts/attachments when its window is not visible, but retains its cache until actual closure. Registry aggregation preserves private bindings without interpreting them.

Feedback evidence retains optional immutable invocation snapshots. Small original function/argument values are encoded inline; large values encode a verified archive reference and byte count. Legacy feedback without a snapshot remains unknown. Context does not infer arguments from a current registry, truncate them after effects, or replay an Action during restoration.
