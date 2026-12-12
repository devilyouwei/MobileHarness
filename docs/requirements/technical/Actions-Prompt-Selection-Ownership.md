# Agent-owned prompt selection over the Actions capability tree

## Goal and status

Actions is a stateless capability service. It owns every Action, State and Instruction definition, including the root System commands and the GlobalState reader, and publishes them as structured metadata, Action call Markdown and Tool schemas. Every rendering operation takes an explicit selection from its caller and returns a self-describing result. Each Agent owns the selection, retention, budget and usage counting of the capability context supplied to its model, and chooses which call protocol to present. Shared prompt-management mechanisms live in Agents, with independent state per Agent and session. Actions keeps no Agent state.

The capability tree and execution Channel tree belong to Actions. The prompt tree combines Agent-owned selection state with Actions-rendered content. The [Actions module design](../../../MobileHarness/Actions/README.md#three-trees), [capability directory](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md) and [Agent context](../../../MobileHarness/Agents/Support/Context/README.md) describe the implementation.

Actions and Agents stay decoupled through neutral FunctionContracts interfaces. Actions never reads Agent state, observes Agent counters or learns which model consumes its output. An Agent never reaches into handlers or Shell internals. It consumes rendered content, the structured manifest that accompanies it and the execution port.

## Implementation

| Area | Implemented interface |
| --- | --- |
| Actions directory | `ActionCapabilityDirectory` browses, footprints and projects explicit `ActionCapabilitySelection` values, reads State, renders Markdown and measures selections. `ActionsContainer.capabilityDirectory()` exposes it. |
| Rendering | `ActionTreePrompt` returns Markdown, media, State samples and sizes, and an `ActionCallManifest`. `ActionCapabilitySnapshot` freezes one selection with its samples and answers subtree and alternative-selection queries. |
| Verification | `ActionCallManifest.verify(_:scope:)` checks a resolved `FunctionRequest` against the presented declarations. |
| System commands | `SystemActionApp.sessionCommands` declares `load`, `unload`, `set` and `unset` with the `.session` route. `SystemActionApp.perform(_:arguments:session:)` validates arguments and applies them through the caller's `SystemSession`. |
| Agents selection | `AgentPromptSelection` in Agents/Support/Context holds startup residency, dynamic selections, the usage window, capacity eviction and the promptBytes tie-break. |
| Root Channels | Fixed hosts register at assembly. The Shell grants a bounded lease per endpoint, incarnation and session. [Registration and retirement](#root-channels). |
| Agents sessions | `AgentActionSessions` owns the session/role registry, GlobalState storage, transactional session commands, publications, snapshots and `recordUse(of:manifest:publication:)`. |

The former mount, Actions session registry, Shell admission observer and admission-ticket observation claim are removed. The selection state machine lives in Agents/Support/Context rather than AgentCore: it depends on directory footprints and measurements, and keeping it beside its only adapter avoids an opaque-key abstraction with no second user.

## Ownership

| Responsibility | Proposed owner |
| --- | --- |
| Definition, registration, localized description and canonical path of every Action, State and Instruction, including the root System commands (load, unload, set, unset, wait, send) and GlobalState | Actions |
| Node metadata, bound inventory and subtree member counts | Actions |
| Directory lookup and subtree queries, projection of an explicit selection, State sampling | Actions |
| Structured metadata, Action call Markdown, Tool schemas and the manifest of rendered declarations, all produced from one projection | Actions |
| Call-protocol choice: Action call text, Tool calls or both | Agents |
| Startup selections, explicit load/unload behavior, automatic selection, eviction and model-context budget | Agents |
| Selection identities, usage counts, recency, usage windows and selection-dependent measurements | Agents |
| GlobalState values and the `SystemSession` implementation that backs load, unload, set and unset | Agents |
| Request snapshots, model token counts and provider encoding | Agents |
| Root Channel capacity, lease lifetime and rejection | Actions |
| Channel ordering, resource admission, execution, cleanup and result delivery | Actions |

Actions declares load, unload and the other System commands with their names, arguments and teaching text. It does not decide when they apply. The Agent implements them through `SystemSession`. An Agent whose projection has no selection mechanism omits them, which reuses the proposed `hidden` control in [Actions open items](../../../MobileHarness/Actions/TODO.md).

Agents/Support/Context owns the selection state and retention algorithm, the Actions adapter, asynchronous context preparation and request assembly. Role code configures startup paths and policy and retains its own manager through the session owner. AgentCore keeps its existing dependency on FunctionContracts. See the [AgentCore boundary](../../../MobileHarness/Agents/Support/Core/README.md) and [Context responsibilities](../../../MobileHarness/Agents/Support/Context/README.md).

Actions can cache immutable directory and rendering data by catalog revision, locale, selection and rendering options. The cache key never names an Agent, a model or a retained history. Agents owns measurements tied to a model, publication or private selection. Business State and media caches follow their existing capability-service owners. Subtree Action/State totals stay with the installed directory.

## Public directory interfaces

The following operations describe the intended boundary. Concrete type and method names should be finalized against the existing contracts before implementation.

| Operation | Input | Output and semantics |
| --- | --- | --- |
| Describe or browse | Installed path, catalog revision and locale | Node descriptors, direct members, child summaries or a complete structured subtree. Resolve paths from the installed directory. |
| Project | Explicit path selections and presentation options | One directory view with deduplicated members, ancestor context and declared required content. |
| Sample | A frozen projected view | State values, per-State read errors and described raw media. Read each selected State once for the publication. Propagate cancellation. |
| Render | The projected view, optional existing samples, locale and format options | Structured Action/State/Instruction definitions, Action call Markdown, Tool schemas, byte measurements and the manifest below, all from the same content. Reuse supplied samples. |

These operations take explicit immutable inputs. Agent identity, retention history and automatic eviction state are owned by the caller. Descriptors expose public contracts. Handler resolution and execution credentials stay behind the execution port. Projection validates unknown paths and reports capacity errors. Byte measurement belongs to rendering, while model-specific tokenization belongs to the Agent's request assembly.

### Rendered manifest

Each render returns a manifest describing exactly the declarations it presented: canonical path, owning Node, call form (self-closing or paired), required and optional parameters, and byte cost per Node and member. The manifest is immutable data frozen with the rendered text. Actions also supplies a pure `verify(_:scope:)` on the manifest that checks the resolved call's path, scope, argument names, scalar types and accepted literals. It reads no Agent state, and it is a general public interface rather than a counting hook. An Agent decides what to do with the manifest: it verifies calls with it, budgets with its costs and resolves calls with its frozen declarations.

### Protocol support

Actions supports both protocols from the same projection. Action call Markdown carries the XML signature, parameter details and Shell scheduling guidance. Tool schemas carry the same Actions as callable Tools. Structured metadata carries the underlying definitions for a custom encoding. The Agent selects one or more of these per request and may present different protocols for different roles. Actions keeps the Shell prompt because it describes Channel and pair semantics, including those across external subtrees. Each Agent parses its own model output against its frozen registry and verifies the resolved call with the manifest.

## Request and execution flow

```mermaid
flowchart TB
    Role["Agent configuration and task"] --> Manager["Agents prompt manager<br/>selection, retention, budget, counting"]
    Manager -->|explicit selection| Projection["Actions projection and sampling"]
    Tree["Actions capability tree"] --> Projection
    Projection --> Render["Actions render<br/>Markdown, structured data, Tool schemas, manifest"]
    Render --> Snapshot["Agent request snapshot"]
    Snapshot --> Model["Model request and output"]
    Model --> Parse["Agent call parsing"]
    Parse -->|match against frozen manifest| Manager
    Parse --> Dispatch["Agents execution adapter"]
    Dispatch --> Shell["Actions Shell"]
```

1. The manager combines resident startup selections, explicit loads and policy-selected content. It applies retention and an initial budget using metadata and existing measurements.
2. Actions projects that selection and samples its States. The Agent checks the rendered result against its model budget. A reduced selection reuses the same samples for another render.
3. The Agent freezes the selected declarations, Tool schemas, Instructions, State values, media and manifest as one request snapshot. Later load/unload operations affect the next publication. An active request resolves calls against its own frozen declarations.
4. The Agent counts usage when it parses a model-generated call. See the next section. Counting does not wait for or depend on Shell admission.
5. Usage-window advancement belongs to a new context publication. Inspecting a snapshot or retrying the same model request with that snapshot reuses its publication identity. Late results check Agent incarnation, session generation, selection identity and measurement generation before updating state.

## Usage counting

Counting is an Agent concern and uses no Actions callback. Actions does not know that counting, retention or eviction exist. It publishes the manifest and a public verification interface, and the Agent decides what to do with the result.

- Count a call once when the Agent parses it from native model output and the Actions verification interface confirms against the frozen manifest of the request that produced it that the path, scope and parameters exist and are valid.
- Do not count an unresolved alias, an unknown path, invalid parameters or a call absent from that manifest. This excludes hallucinated calls.
- Do not count calls the Agent or another component constructs itself, such as fixed-task, trigger or internal calls.
- Count independently of Shell admission, rejection or later failure. A paired opening and its close count as one call.
- Count a parsed and verified call even when its generation is cancelled or the call is never dispatched, because the model used the declaration.
- Credit each selection that contributed the matched declaration to the original publication. The Agent owns the mapping from a path to its selections. A retry of the same publication does not count twice.
- Drop a count when its publication, selection identity or session generation is no longer current.

The Actions admission observer and the admission-ticket observation claim exist only for prompt accounting. They are removed once all callers use Agent-side counting.

## Root Channels

Root registration uses the complete execution owner.

- Fixed host sources register their root Channels during assembly.
- An Agent session leases a root Channel for its `ExecutionOwner` (endpoint, incarnation and session). Actions reserves a bounded pool. When it is exhausted, the lease request fails explicitly.
- Each root Channel keeps the existing bounded queue and overflow policy from the Shell scheduling limits.
- Closing the session or replacing the incarnation releases the lease, cancels its outstanding phases and settles their results. A submission carrying a stale incarnation is rejected and cannot occupy a newer lease.
- Each hop of an external mount applies the same lease to the calls it forwards. See the [external subtree requirements](Actions-External-Subtrees.md).

## Commands, state and lifecycle

Load and unload keep their model-facing names and argument behavior. Actions owns their declarations and teaching text. They dispatch to the `SystemSession` implementation supplied by the Agent, which applies them to its prompt manager. The Agent's context-navigation section may add guidance, and it decides whether a request exposes them. Reconcile the current System command bindings and frozen call registry together.

GlobalState lives in Agent-owned session storage. Actions keeps the State declaration and the set/unset command declarations. Their values come from the `SystemSession` implementation. Preserve the existing set/unset and snapshot semantics. Business States continue to be sampled through Actions.

The Agent session owner retains the manager, preparation tasks, snapshots and caches. Closure cancels and joins owned preparations, releases retained publications and fences late completions. Carry forward the existing session/caller bounds, dynamic-selection capacity and overflow behavior. Bound cached measurements by selected members and retained request publications under the owning request limits. Configuration and preparation failures propagate to the owning request.

## Migration and affected owners

First expose directory-level query, explicit projection, sampling and rendering through FunctionContracts and Actions, with the manifest and Action call Markdown, Tool schemas and structured data produced from one projection. Keep a single installed catalog as the source of capability facts. Separate pure projection and rendering from selection history in ActionCapabilityMount and ActionTreePrompt.

Then move GlobalState storage and the `SystemSession` implementation to Agents. Move selection state, counters, replacement and selection-dependent caches into the shared Agents manager. Adapt AgentActionSessions to own publication and manifest-based counting. Preserve the existing startup, unload, usage-window and tie-breaker semantics for the first migration. Retire the Actions-owned caller retention registry, the admission observer and the admission-ticket observation claim after all callers use the new owner.

Last, replace implicit root Channel creation with registration and leases.

Update the owning designs and development guides together with the implementation, so each README describes the code as it works and each AGENTS.md states the rules the code follows. The guides and READMEs below currently describe the existing behavior and change in the migration step that moves the behavior. Affected areas include ActionsContainer, Actions/Composition, Actions/Support/Contracts/CapabilityTree, Actions/Support/Shell admission and root Channel handling, Agents/Support/Core, Agents/Support/Context and Agents/Support/Execution. Reconcile the [Actions guide](../../../MobileHarness/Actions/AGENTS.md), [Agents guide](../../../MobileHarness/Agents/AGENTS.md), both module READMEs, the nested contracts/Context/Core READMEs and the [cross-module design](../../../MobileHarness/README.md). Preserve the existing compiled-target boundaries.

The [tree discovery proposal](Actions-Tree-Discovery.md) previously assigned projection sessions and retention to Actions. Actions now exports static discovery records and search results as capability metadata, while the Agent chooses how discovered paths contribute to its prompt selection. External subtree publication and execution handoff follow the [external subtree requirements](Actions-External-Subtrees.md). Their published paths enter the same query and selection flow. Channel behavior follows the [Shell scheduling design](Shell-Channel-Tree-Scheduling.md).

## Acceptance criteria

- Query an unloaded installed Node and obtain its structured subtree or rendered content without mutating any Agent state. Cover exact member paths, deep paths, State-only branches and unknown paths.
- Actions holds no Agent selection, counter, GlobalState value or measurement. Two Agents using the same capability directory retain independent loads, counters, GlobalState, measurements and session lifetimes. Closing one leaves the other's publication usable.
- Render Action call Markdown, Tool schemas and structured metadata from one projection and verify they agree with the manifest.
- Preserve startup residency, required content, overlapping selections, exact/recursive unload, the existing usage window and eviction tie-breakers under equivalent input traces.
- Counting: a parsed native call that the Actions verification interface confirms against the manifest counts once, including when its generation is cancelled or it is never dispatched. Unknown aliases, unknown paths, invalid parameters, calls absent from the manifest and Agent-constructed calls do not count. Shell rejection does not change the count. A paired call counts once, and a retry of one publication does not double-count. A stale publication or session generation is dropped.
- Freeze prompt text, schemas, Instructions, samples and manifest from one selection. Exercise concurrent unload and model-request retries. Re-render a budget-reduced view without reading a State twice.
- Cancel context preparation during State sampling and close a session with work in flight. Verify joined cleanup, late-write fencing and bounded retained state.
- Lease root Channels for two sessions until the pool is exhausted and verify explicit rejection. Release a lease on session close, reject a stale-incarnation submission and verify it cannot occupy a newer lease.
- Verify that scheduled execution retains its Channel, resource, cancellation and terminal contracts. Run the appropriate Actions/Agents regressions, engineering checks and iOS build. Record real-model navigation and retention experiments separately from automated checks.

## Implementation audit

See the [verification record](../../validation/Actions-Prompt-Selection-Ownership.md) for the dependency audit and lease lifecycle tests.

The assembly supplies the fixed host source names. The execution interface grants a bounded, idempotent root lease for a complete opaque owner identity. Agents validates the producer and acquires the lease in the same manager turn before attaching its generation to scheduled submissions. Shell admission checks registration immediately and again after asynchronous preparation. Session and incarnation cancellation fence the matching leases before joining work. A released token cannot authorize a later registration. Root queues are isolated by complete source identity while the shared business Channels retain their existing ordering and resource limits. The four SwiftPM targets under Actions (Actions, FunctionContracts, CallRuntime and ExecutionRuntime) have no direct or transitive dependency on Agents, AgentCore or Gateway. The boundary check also scans every Swift source in the Actions directory for these imports.

The role audit also covers workspace and motor permissions. Agents projects a workspace operation grant and editor identity into the trusted execution context and supplies manual motor controller IDs at business assembly. Editor and Vim enforce the grant. NexArm owns its internal tracking identity, motor resource IDs, native stop and preemption mechanics. Neither feature decides which Agent role receives a grant.
