# Agent-owned prompt selection over the Actions capability tree

## Goal and status

Proposed responsibility split. Each Agent owns the selection, retention and budget of the capability context supplied to its model. Actions provides the installed capability directory and public interfaces for querying, projecting, sampling and reflecting any Node or subtree. Shared prompt-management mechanisms live in Agents, with independent state per Agent and session.

The capability tree and execution Channel tree belong to Actions. The prompt tree combines Agent-owned selection state with Actions-owned capability content and reflection. This proposal changes the ownership described in the current [Actions module design](../../../MobileHarness/Actions/README.md#three-trees) when implemented.

## Current implementation

[ActionCapabilityMount](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityTree.swift) holds visibility, dynamic selections, usage counts, selection identities, the usage window, sampled State sizes and the session dictionary. [ActionCapabilitySessions](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilitySessions.swift) owns the caller/session registry, replacement and context publication. ActionsContainer injects an admission observer into the Shell to credit accepted calls. [AgentActionSessions](../../../MobileHarness/Agents/Support/Context/AgentActionSessions.swift) forwards configuration, lifecycle and context requests to that service.

The current snapshot subtree query operates on the mounted view. Arbitrary installed-node queries need a directory-level lookup independent of a caller's selection. See the [tree and snapshot contracts](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md).

## Ownership

| Responsibility | Proposed owner |
| --- | --- |
| Canonical paths, bound Action/State inventory, Node metadata, localized Instructions and subtree member counts | Actions |
| Directory lookup and subtree queries, selection projection, State sampling and tree reflection | Actions |
| Startup selections, explicit load/unload, automatic selection, eviction and model-context budget | Agents |
| Selection identities, admission-hit counts, recency, usage windows and selection-dependent measurements | Agents |
| Request snapshots, model token counts and provider encoding | Agents |
| Channel ordering, resource admission, execution, cleanup and result delivery | Actions |

The generic selection state and retention algorithm fit AgentCore through neutral FunctionContracts interfaces. Agents/Support/Context owns the Actions adapter, asynchronous context preparation and request assembly. Role code configures startup paths and policy and retains its own manager through the session owner. AgentCore keeps its existing dependency on FunctionContracts. See the [AgentCore boundary](../../../MobileHarness/Agents/Support/Core/README.md) and [Context responsibilities](../../../MobileHarness/Agents/Support/Context/README.md).

Actions can cache immutable directory and reflection data by catalog revision, locale, selection and rendering options. Agents owns measurements tied to a model, publication or private selection. Business State and media caches follow their existing capability-service owners. Subtree Action/State totals stay with the installed directory.

## Public directory interfaces

The following operations describe the intended boundary. Concrete type and method names should be finalized against the existing contracts before implementation.

| Operation | Input | Output and semantics |
| --- | --- | --- |
| Describe or browse | Installed path, catalog revision and locale | Node descriptors, direct members, child summaries or a complete structured subtree. Resolve paths from the installed directory. |
| Project | Explicit path selections and presentation options | One directory view with deduplicated members, ancestor context and declared required content. |
| Sample | A frozen projected view | State values, per-State read errors and described raw media. Read each selected State once for the publication. Propagate cancellation. |
| Reflect or measure | The projected view, optional existing samples, locale and format options | Tree Markdown, structured Action/State definitions, Tool schemas and byte measurements from the same content. Reuse supplied samples. |

These operations take explicit immutable inputs. Agent identity, retention history and automatic eviction state are owned by the caller. Descriptors expose public contracts. Handler resolution and execution credentials stay behind the execution port. Projection validates unknown paths and reports capacity errors. Byte measurement belongs to reflection, while model-specific tokenization belongs to the Agent's request assembly.

## Request and execution flow

```mermaid
flowchart TB
    Role["Agent configuration and task"] --> Manager["Agents prompt manager<br/>selection, retention and budget"]
    Manager -->|explicit selection| Projection["Actions directory projection and sampling"]
    Tree["Actions capability tree"] --> Projection
    Projection -->|view, text, State and media| Snapshot["Agent request snapshot"]
    Snapshot --> Model["Model request and output"]
    Model --> Dispatch["Agents execution adapter"]
    Dispatch --> Shell["Actions Shell"]
    Shell -->|admission result| Dispatch
    Dispatch -->|credit accepted use once| Manager
```

1. The manager combines resident startup selections, explicit loads and policy-selected content. It applies retention and an initial budget using metadata and existing measurements.
2. Actions projects that selection and samples its States. The Agent checks the resulting request against its model budget. A reduced selection reuses the same samples for reflection.
3. The Agent freezes the selected declarations, Tool schemas, Instructions, State values and media as one request snapshot. Later load/unload operations affect the next publication. An active request resolves calls against its own frozen declarations.
4. Before dispatch, the execution adapter captures the relevant selection identities. Successful Action admission credits the original invocation once. Repeated admission acknowledgements deduplicate by admission identity. Rejection and direct Tool dispatch preserve the existing usage-accounting behavior.
5. Usage-window advancement belongs to a new context publication. Inspecting a snapshot or retrying the same model request with that snapshot reuses its publication identity. Late results check Agent incarnation, session generation, selection identity and measurement generation before updating state.

## Commands, state and lifecycle

Load and unload become Agent context-control commands backed by the prompt manager. Preserve their model-facing names and argument behavior during migration. Agents supplies their declarations and teaching in its context-navigation section and dispatches them through the local-control route. Actions supplies the capability content selected by those commands and the separate Shell scheduling guide. Reconcile the current System command bindings and frozen call registry together.

The session dictionary exposed as GlobalState needs its own storage and injection contract because it currently shares the mount object. Its existing set/unset and snapshot semantics must survive the selection-state extraction. Its role as Agent session context should guide the ownership decision before migrating those commands. Business States continue to be sampled through Actions.

The Agent session owner retains the manager, preparation tasks, snapshots and caches. Closure cancels and joins owned preparations, releases retained publications and fences late completions. Carry forward the existing session/caller bounds, dynamic-selection capacity and overflow behavior. Bound cached measurements by selected members and retained request publications under the owning request limits. Configuration and preparation failures propagate to the owning request.

## Migration and affected owners

First expose directory-level query and explicit projection APIs through FunctionContracts and Actions, keeping a single installed catalog as the source of capability facts. Separate pure projection/rendering from selection history in ActionCapabilityMount and ActionTreePrompt.

Then move selection state, counters, replacement and selection-dependent caches into the shared Agents manager. Adapt AgentActionSessions and the execution adapter to own publication and admission accounting. Preserve the existing startup, unload, usage-window and tie-breaker semantics for the first migration. Retire the Actions-owned caller retention registry and its prompt-accounting observer after all callers use the new owner.

Update the owning designs and development guides with the implementation. Affected areas include ActionsContainer, Actions/Composition, Actions/Support/Contracts/CapabilityTree, Actions/Support/Shell admission observation, Agents/Support/Core, Agents/Support/Context and Agents/Support/Execution. Reconcile the [Actions guide](../../../MobileHarness/Actions/AGENTS.md), [Agents guide](../../../MobileHarness/Agents/AGENTS.md), both module READMEs, the nested contracts/Context/Core READMEs and the [cross-module design](../../../MobileHarness/README.md). Preserve the existing compiled-target boundaries.

The [tree discovery proposal](Actions-Tree-Discovery.md) currently assigns projection sessions and retention to Actions. This proposal supplies the ownership boundary for that future work. Actions can expose search results as capability metadata, while the Agent chooses how discovered paths contribute to its prompt selection. External subtree publication and execution handoff follow the [external subtree requirements](Actions-External-Subtrees.md). Their published paths enter the same query and selection flow. Channel behavior follows the [Shell scheduling design](Shell-Channel-Tree-Scheduling.md).

## Acceptance criteria

- Query an unloaded installed Node and obtain its structured subtree or reflected content without mutating an Agent's selections. Cover exact member paths, deep paths, State-only branches and unknown paths.
- Two Agents using the same capability directory retain independent loads, counters, measurements and session lifetimes. Closing one leaves the other's publication usable.
- Preserve startup residency, required content, overlapping selections, exact/recursive unload, the existing usage window and eviction tie-breakers under equivalent input traces.
- Verify one credit per accepted Action, explicit rejection behavior, direct Tool behavior and suppression of stale credits after selection replacement or session restart.
- Freeze prompt text, schemas, Instructions and samples from one selection. Exercise concurrent unload and model-request retries. Re-render a budget-reduced view without reading a State twice.
- Cancel context preparation during State sampling and close a session with work in flight. Verify joined cleanup, late-write fencing and bounded retained state.
- Verify that scheduled execution retains its Channel, resource, cancellation and terminal contracts. Run the appropriate Actions/Agents regressions, engineering checks and iOS build. Record real-model navigation and retention experiments separately from automated checks.
