# Owner-scoped prompt selection over the Actions capability tree

## Goal and status

The [shared Capability Tree and Shell](Typed-Node-Client.md#shared-capability-tree-and-shell) belong to a single Actions installation. All Agents navigate the same System root. The directory projects explicit selections without retaining caller state. Actions provides the PromptTree implementation. Each registered Swift type owns one in-memory prompt selection in Actions. Callers define startup policy, model budgets and presentation protocols. Loading or unloading prompt content leaves installed capabilities and grants unchanged.

The capability tree and execution Channel tree belong to Actions. The prompt tree combines owner-scoped selection state with Actions-rendered content. The [Actions module design](../../../MobileHarness/Actions/README.md#three-trees), [capability directory](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md) and [Agent context](../../../MobileHarness/Agents/Support/Context/README.md) describe the implementation.

Actions publishes neutral contracts through FunctionContracts. The host retains no Agent registry or role selection in the shared tree or Shell. Agents consumes the public facade and package execution adapters, while Actions remains independent of Agents and its models.

## Next migration

[Owner State, model visibility and dependency migration](Actions-Owner-State-and-Visibility.md) proposes moving the separate prompt store described below into a hidden System owner field. Retain the selection and publication rules. Replace the injected prompt transaction with Node-owned transitions and a credential-bound rendering handle. The existing implementation and its verification below describe the starting point.

## Type ownership and migration plan

- In Actions/Support/Contracts/ManagedState.swift keep one prompt store per OwnerRegistry entry beside StateDomain. The PromptSelection contract holds the live projection, ordered usage window, language, sample sizes and revision. Allocate on demand. Hide the mutable store behind grant-checked transactions. Keep values across credential changes. Release them at installation shutdown.
- In Actions/PromptTree.swift open credential-bound handles over that store. Anonymous handles remain isolated. Reopening with unchanged configuration preserves the exact selection, recency and measurement history. A configuration change atomically restores surviving loads, applies the new capacity and retires earlier handles. Reset explicitly resets the shared selection. Close only releases the handle. Keep one latest publication for usage and model access and fence stale snapshots by handle and generation.
- In ChannelBindings, ActionShell and Injection/ChannelState require the same grant for a prompt and its Channel. Keep execution identity, transaction validation and session cancellation separate. Private samples use the bound credential.
- In Agents/Support/Context/AgentPromptRegistry, AssistantPromptBinding, AssistantChatGeneration, AgentRuntime and AgentRuntimeLogWorkflow retain only session handles and request correlation. Remove independent credential selection at sampling. Keep standalone fixtures isolated. Do not change Writer’s fixed Tool selection.
- Update the Actions and Agents guides, their module and affected directory READMEs, the application architecture and tests. Exercise replacement, expiry, usage attribution, cross-session commands, stale handles, foreign grants, reset, reconfiguration and shutdown in Tests/Agents/Core and Tests/Actions/Contracts. Run engineering checks and simulator builds. Record [verification results](../../validation/Type-Owned-PromptTree.md).

## Implementation

| Area | Implemented interface |
| --- | --- |
| Actions directory | `ActionCapabilityDirectory` browses, footprints and projects explicit `ActionCapabilitySelection` values, reads State, renders Markdown and measures selections. Package adapters use the directory. Native callers navigate `actions.root`. |
| Rendering | `ActionTreePrompt` returns Markdown, media, State samples and sizes, and an `ActionCallManifest`. `ActionCapabilitySnapshot` freezes one selection with its samples and answers subtree and alternative-selection queries. |
| Verification | `ActionCallManifest.verify(_:scope:)` checks a `FunctionRequest` against the installed Action declarations. |
| System commands | `SystemActionApp.contextCommands` declares only `load` and `unload` with the `.context` route. `SystemActionApp.apply(_:arguments:prompt:)` validates arguments and applies them through the caller's `PromptContext`. |
| Owner-scoped selection | [PromptSelection](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/PromptSelection/README.md) implements residency, dynamic selections, usage windows, eviction and the promptBytes tie-break in the store shared by the owner’s [PromptTree handles](../../../MobileHarness/Actions/PromptTree.swift). |
| Root Channels | Fixed hosts register at assembly. The Shell grants a bounded lease per endpoint, incarnation and session. [Registration and retirement](#root-channels). |
| Agents sessions | AgentPromptRegistry manages handles by session and role, publication identity, configuration changes, close and verified use attribution. |

ActionsContainer exposes the shared root and Shell. Actions opens a PromptTree handle for the caller. Register the owner and prompt together. Each Round captures its execution metadata. RootChannel registration reuses the lease of the live execution owner. No admission observer supplies prompt usage.

## Ownership

| Responsibility | Proposed owner |
| --- | --- |
| Definition, registration, localized description and canonical path of every Action, State and Instruction, including the root System commands (load, unload, set, unset, wait, send) and GlobalState | Actions |
| Node metadata, bound inventory and subtree member counts | Actions |
| Directory lookup and subtree queries, projection of an explicit selection, State sampling | Actions |
| Structured metadata, Action call Markdown, Tool schemas and the manifest of rendered declarations, all produced from one projection | Actions |
| Call-protocol choice: Action call text, Tool calls or both | Agents |
| Startup policy, explicit load/unload requests, model access reports and model-context budget | Agents |
| Automatic loading, selection identities, usage counts, recency, eviction, usage windows and selection-dependent measurements | Actions owner domain |
| Transactional PromptContext implementation for load and unload | Actions owner domain |
| GlobalState dictionary, set/unset execution, State reads and notifications | Actions System Node |
| Request snapshots, model token counts and provider encoding | Agents |
| Root Channel capacity, lease lifetime and rejection | Actions |
| Channel ordering, resource admission, execution, cleanup and result delivery | Actions |

Actions declares the System commands and teaching text. PromptTree stages mutations through its private PromptContext adapter. A failed command or rejected candidate leaves the previous projection intact. Agents decides when to present each command.

Agents/Support/Context owns role instances, the Actions adapter, asynchronous context preparation and request assembly. Role code configures startup paths and policy and retains its own manager through the session owner. AgentCore keeps its existing dependency on FunctionContracts. See the [AgentCore boundary](../../../MobileHarness/Agents/Support/Core/README.md) and [Context responsibilities](../../../MobileHarness/Agents/Support/Context/README.md).

Actions can cache immutable directory and rendering data by catalog revision, locale, selection and rendering options. The cache key never names an Agent, a model or a retained history. Agents owns model-specific measurements. The owner domain keeps selection-dependent State sizes. Business State and media caches follow their existing capability-service owners. Subtree Action/State totals stay with the installed directory.

## Public directory interfaces

The following operations describe the intended boundary. Concrete type and method names should be finalized against the existing contracts before implementation.

| Operation | Input | Output and semantics |
| --- | --- | --- |
| Describe or browse | Installed path, catalog revision and locale | Node descriptors, direct members, child summaries or a complete structured subtree. Resolve paths from the installed directory. |
| Project | Explicit path selections and presentation options | One directory view with deduplicated members, ancestor context and declared required content. |
| Sample | A frozen projected view | State values, per-State read errors and described raw media. Read each selected State once for the publication. Propagate cancellation. |
| Render | The projected view, optional existing samples, locale and format options | Structured Action/State/Instruction definitions, Action call Markdown, Tool schemas, byte measurements and the manifest below, all from the same content. Reuse supplied samples. |

These operations take explicit immutable inputs. The registry keeps retention and eviction state outside the shared directory. Descriptors expose public contracts. Handler resolution and execution credentials stay behind the execution port. Projection validates unknown paths and reports capacity errors. Byte measurement belongs to rendering, while model-specific tokenization belongs to the Agent's request assembly.

### Rendered manifest

Each render returns a manifest describing exactly the declarations it presented: canonical path, owning Node, call form (self-closing or paired), required and optional parameters, and byte cost per Node and member. The manifest is immutable data frozen with the rendered text. The manifest also shares its installation’s immutable Action index. `verify(_:scope:)` checks the path, scope, argument names, scalar types and accepted literals without reading Agent state. `resolve` binds the installed member and route. `action(at:)` returns only presented entries for prompt accounting.

### Protocol support

Actions supports both protocols from the same projection. Action call Markdown carries the XML signature, parameter details and Shell scheduling guidance. Tool schemas carry the same Actions as callable Tools. Structured metadata carries the underlying definitions for a custom encoding. The Agent selects one or more of these per request and may present different protocols for different roles. Actions keeps the Shell prompt because it describes Channel and pair semantics, including those across external subtrees. Tree-backed XML can address an installed Action directly. The Agent still limits native Tools to the aliases and schemas granted for that request.

## Request and execution flow

```mermaid
flowchart TB
    Role["Agent configuration and task"] --> Manager["Actions owner domain<br/>selection and retention"]
    Manager -->|explicit selection| Projection["Actions projection and sampling"]
    Tree["Actions capability tree"] --> Projection
    Projection --> Render["Actions render<br/>Markdown, structured data, Tool schemas, manifest"]
    Render --> Snapshot["Agent request snapshot"]
    Snapshot --> Model["Model request and output"]
    Model --> Parse["Agent call parsing"]
    Tree -->|installed Action signatures| Parse
    Parse -->|credit presented Actions only| Manager
    Dispatch -->|ordered model access| Manager
    Parse --> Dispatch["Agents execution adapter"]
    Dispatch --> Shell["Actions Shell"]
```

1. The manager combines resident startup selections, explicit loads and policy-selected content. It applies retention and an initial budget using metadata and existing measurements.
2. Actions projects that selection and samples its States. The Agent checks the rendered result against its model budget. A reduced selection reuses the same samples for another render.
3. The Agent freezes the selected declarations, Tool schemas, Instructions, State values, media and manifest as one request snapshot. Later load/unload operations affect the next publication. XML resolution uses the installation bound to the round, including unloaded Actions.
4. The Agent counts usage when it parses a model-generated call. See the next section. Counting does not wait for or depend on Shell admission.
5. Usage-window advancement belongs to a new context publication. Inspecting a snapshot or retrying the same model request with that snapshot reuses its publication identity. Late results check Agent incarnation, session generation, selection identity and measurement generation before updating state.

## Automatic Node selection plan

Keep the installed CapabilityTree shared. Under Actions/Support/Contracts/CapabilityTree/PromptSelection, split PromptSelection.swift (configuration and transition policy), NodeResidency.swift (NodeRef ownership, expansion and overlap) and NodeReplacement.swift (recent frequency, idle window, access order and optional prompt cost). Preserve FunctionContracts membership in Package.swift and organize the same sources in the Xcode navigator. OwnerRegistry retains these values. PromptTree validates changes before commit, invalidates measurements on projection changes and rejects late access from a superseded publication.

AssistantChatEmission attaches an access report to the original model XML output. AgentPromptRegistry and AgentOutputRouter apply it on the authenticated round in the same order as System commands. The installed full Action path selects its exact owning Node, including on invalid arguments. A hit refreshes recency without adding a dynamic slot. A miss uses the same insertion and replacement path as manual load. A valid path with invalid arguments remains rejected. For an unexpanded owner, AgentGenerator suppresses the body of a rejected tree-backed paired opening and emits its rejection only at the matching close. An incomplete pair fails parsing without an access report. Invalid openings on already expanded Nodes, including System, remain immediate protocol errors so a running effect can be cancelled even on an open stream. Unknown members, malformed XML, closing tags, runtime output and Tools cannot trigger selection. No extra command, handler, observation or State read is issued. The next publication samples the surviving selection.

Align the architecture, Actions, Support, Contracts, CapabilityTree, PromptSelection, Shell, Agents, Context, Generation and Assistant output guides and the bilingual Shell prompt. Exercise ordering, isolation, invalid calls, next-request media, rollback, expiration and pressure in Tests/Agents/Core (PromptTreeTests, GenerationRoundTests and AgentTaskSkillTests). Run engineering checks and all simulator builds separately from device and model acceptance.

## Usage counting

Agents decides which calls count using the manifest. PromptTree records the supplied credit against live selection identities. No Shell callback observes model output.

- Count a model call once if the original request presented its path and the installed declaration verifies its scope and arguments.
- Do not count an unresolved alias, an unknown path, invalid parameters or a call absent from that manifest. An installed call absent from the prompt may still load or refresh its Node. Access recency and verified frequency are independent.
- Do not count calls the Agent or another component constructs itself, such as fixed-task, trigger or internal calls.
- Count independently of Shell admission, rejection or later failure. A paired opening and its close count as one call.
- Count a parsed and verified call even when its generation is cancelled or the call is never dispatched, because the model used the declaration.
- Credit each selection that contributed the matched declaration to the original publication. The publication captures the mapping from a path to contributing selections. A retry of the same publication does not count twice.
- Drop a count when its publication, selection identity or session generation is no longer current.

No admission-ticket observation or admission observer participates in usage counting.

## Root Channels

Root registration uses the complete execution owner.

- Fixed host sources register their root Channels during assembly.
- An Agent session leases a root Channel for its `ExecutionOwner` (endpoint, incarnation and session). Actions reserves a bounded pool. When it is exhausted, the lease request fails explicitly.
- Each root Channel keeps the existing bounded queue and overflow policy from the Shell scheduling limits.
- Closing the session or replacing the incarnation releases the lease, cancels its outstanding phases and settles their results. A submission carrying a stale incarnation is rejected and cannot occupy a newer lease.
- Each hop of an external mount applies the same lease to the calls it forwards. See the [external subtree requirements](Actions-External-Subtrees.md).

## Commands, state and lifecycle

Load and unload keep their model-facing names and argument behavior. These two commands target the credential’s PromptTree. The authenticated producer binds it to the root Channel. The Shell injects the transaction and records the outcome. A role decides whether to expose those commands to its model.

### Shared System variables

Bind one fresh System owner per ActionsContainer installation, even when hosts reuse an assembly. All roles and sessions read the same in-memory GlobalState through normal State reflection, typed root read and observe, prompt sampling and diagnostics. Retain it across prompt reset, session closure and suspension. Release the live store on shutdown. A new installation starts empty. Frozen samples keep their original facts.

In Tree/SystemActions.swift and SystemActionApp.swift make set and unset normal scheduled and direct Actions with operation/key receipts. Serialize commits, validate keys (1–64 UTF-8 bytes), values (up to 1,024 bytes), key count (32) and encoded map size (4,096 bytes) before publishing changes. Rejection keeps the last committed map. Only load/unload use PromptContext. Remove variable access from PromptTree.swift, the injection adapter, PromptSelection, directory, snapshot, NodeClient and caller-supplied projection contracts. Bind handlers and the observable reader together in Composition and ActionsContainer. Update System resources, the Actions and Agents guides, Composition, Tree, Contracts, capability directory, Agent context and cross-module READMEs.

Migrate Actions contract fixtures, Agent prompt/diagnostic tests and App composition inventory. Exercise independent installations, cross-session reads, observation, snapshot stability, rollback, ordinary execution without prompt injection and selection isolation. Run engineering checks and the simulator build.

In the independent Assistant experiment, move simulated variables from each action_prompt.py Mount to a shared System store per simulated installation in evaluate_action_tree.py. Schedule set/unset at the root in action_calls.py. Align the active bilingual action-tree snapshot, expected renders, task README and offline test_action_tree.py coverage. Preserve the dated baselines and prior experiment evidence.

The Agent session owner retains the manager, preparation tasks, snapshots and caches. Closure cancels and joins owned preparations, releases retained publications and fences late completions. Carry forward the existing session/caller bounds, dynamic-selection capacity and overflow behavior. Bound cached measurements by selected members and retained request publications under the owning request limits. Configuration and preparation failures propagate to the owning request.

## Migration and affected owners

Keep directory descriptors, sparse projection and retention mechanics in Actions/Support/Contracts/CapabilityTree. Actions owns the root, PromptTree factory, context binding and Shell registry. Agents/Support/Context manages role lifetimes and verified usage. Agents/Support/Execution validates producers and correlates results. Preserve the existing compiled-target boundaries. See the [Actions guide](../../../MobileHarness/Actions/AGENTS.md), [Agents guide](../../../MobileHarness/Agents/AGENTS.md) and [cross-module design](../../../MobileHarness/README.md).

The [tree discovery proposal](Actions-Tree-Discovery.md) previously assigned projection sessions and retention to Actions. Actions now exports static discovery records and search results as capability metadata, while the Agent chooses how discovered paths contribute to its prompt selection. External subtree publication and execution handoff follow the [external subtree requirements](Actions-External-Subtrees.md). Their published paths enter the same query and selection flow. Channel behavior follows the [Shell scheduling design](Shell-Channel-Tree-Scheduling.md).

## Acceptance criteria

- Query an unloaded installed Node and obtain its structured subtree or rendered content without mutating any Agent state. Cover exact member paths, deep paths, State-only branches and unknown paths.
- The shared Capability Tree holds no Agent selection, counter or measurement. Two distinct registered types using the same capability directory retain independent loads, counters, measurements and session lifetimes. Closing one leaves the other's publication usable.
- Render Action call Markdown, Tool schemas and structured metadata from one projection and verify they agree with the manifest.
- Preserve startup residency, required content, overlapping selections, exact/recursive unload, the existing usage window and eviction tie-breakers under equivalent input traces.
- A verified model call to a presented Action counts once, including when its generation is cancelled or it is never dispatched. Unknown aliases, unknown paths, invalid parameters, calls absent from the manifest and Agent-constructed calls do not count. Shell rejection does not change the count. A paired call counts once, and a retry of one publication does not double-count. A stale publication or session generation is dropped.
- Call an installed Action before loading and after unloading its Node. Verify the same argument and resource checks with no implicit State sampling. Verify its owner appears in the next publication even on invalid arguments, unless subsequently released.
- Freeze prompt text, schemas, Instructions, samples and manifest from one selection. Exercise concurrent unload and model-request retries. Re-render a budget-reduced view without reading a State twice.
- Cancel context preparation during State sampling and close a session with work in flight. Verify joined cleanup, late-write fencing and bounded retained state.
- Lease root Channels for two sessions until the pool is exhausted and verify explicit rejection. Release a lease on session close, reject a stale-incarnation submission and verify it cannot occupy a newer lease.
- Verify that scheduled execution retains its Channel, resource, cancellation and terminal contracts. Run the appropriate Actions/Agents regressions, engineering checks and iOS build. Record real-model navigation and retention experiments separately from automated checks.

## Implementation audit

See the [verification record](../../validation/Actions-Prompt-Selection-Ownership.md) for the dependency audit and lease lifecycle tests.

The assembly supplies the fixed host source names. The execution interface grants a bounded, idempotent root lease for a complete opaque owner identity. Agents validates the producer and acquires the lease in the same manager turn before attaching its generation to scheduled submissions. Shell admission checks registration immediately and again after asynchronous preparation. Session and incarnation cancellation fence the matching leases before joining work. A released token cannot authorize a later registration. Root queues are isolated by complete source identity while the shared business Channels retain their existing ordering and resource limits. The four SwiftPM targets under Actions (Actions, FunctionContracts, CallRuntime and ExecutionRuntime) have no direct or transitive dependency on Agents, AgentCore or Gateway. The boundary check also scans every Swift source in the Actions directory for these imports.

The role audit also covers workspace and motor permissions. Agents projects a workspace operation grant and editor identity into the trusted execution context and supplies manual motor controller IDs at business assembly. Editor and Vim enforce the grant. NexArm owns its internal tracking identity, motor resource IDs, native stop and preemption mechanics. Neither feature decides which Agent role receives a grant.
