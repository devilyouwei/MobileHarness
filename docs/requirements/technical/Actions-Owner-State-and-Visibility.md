# Owner State, model visibility and dependency migration

## Decision proposed for review

Use one in-memory State domain per registered Swift type. The owning Node declares each field and implements its transitions. Keep the public Swift member, the model projection and permission to invoke it separate. This plan extends [type-owned State](../../completed/Type-Owned-State.md) and the [current prompt selection implementation](Actions-Prompt-Selection-Ownership.md#implementation). It describes future changes.

The [current registry](../../../MobileHarness/Actions/Support/Contracts/ManagedState.swift) has a separate prompt store beside each domain. The [current injection interface](../../../MobileHarness/Actions/Support/Injection/README.md) carries prompt transactions, workspace operations and messaging. Task writes also cross the boundary through a scheduled writer and a direct operation outside the public injection paths.

```mermaid
flowchart TD
    Container[ActionsContainer] --> Registry[OwnerRegistry]
    Registry --> Entry[Dynamic Swift type]
    Entry --> Grant[Current instance credential]
    Entry --> Domain[StateDomain]
    Domain --> Prompt[System.prompt]
    Domain --> Tasks[AgentTask.list]
    Container --> Shared[Shared State domain]
    Shared --> Variables[GlobalState and shared Speech policy]
    Scheduled[Channel and Round] --> Check[Validate invocation and credential]
    Direct[Direct Tool] --> Check
    Check --> System[System load and unload]
    Check --> Task[AgentTask operations]
    System --> Prompt
    Task --> Tasks
    Task --> Repository[Task repository]
    Prompt --> Projection[PromptTree projection]
    Catalog[Model-visible inventory] --> Projection
    Projection --> Request[Frozen request snapshot]
```

- The metatype selects the domain within one installation. The current credential authorizes access. A type name, role, session, JSON setting or model argument grants nothing. Keep execution correlation, cancellation and service leases scoped to the invoking instance, session, round or direct operation.
- Revocation ends access and subscriptions. Replacement uses a fresh grant over the same domain. Reconfiguration and explicit business transitions can change values. Suspension fences work and ends subscriptions. Installation shutdown discards all cells. A process restart creates a new installation.
- Retain Agent orchestration such as input queues, model budgets, in-flight requests, history assembly and delegation sequencing in Agents. Retain service implementations and permissions outside State values.

## Model visibility

Propose a single declaration option, `hidden: Bool = false`, for both macros. Apply it to an Action declaration or a State member, including computed and managed State. Keep `scope` independent.

| Example | Scope | Hidden | Model behavior | Authorized native behavior |
| --- | --- | --- | --- | --- |
| GlobalState and Speech policy | shared | false | Eligible for reflection | Typed reads and observations |
| AgentTask.list | owner | false | Only the caller's active tasks when selected | Read or observe own list |
| System.prompt | owner | true | Never enumerate or sample | Read or observe own selection summary |
| System load and unload | Owner required for private mutation | false | Available under existing protocol and grants | Same Node transaction |
| Internal lifecycle operation if declared as an Action | Explicit runtime grant | true | Excluded from model discovery | Only the authorized runtime entry point |

1. Carry the flag from [macro expansion](../../../Macros/BehaviorDefinitions/README.md) through installed descriptors. Keep typed paths, translations and trusted dispatch. Derive a model-facing inventory before path expansion, required children, counts, search, sampling and measurement. A hidden-only branch contributes no empty section. Exact selection, ancestors, recursive loads and alternate snapshot selections cannot restore a hidden member.
2. Use that inventory for model docs, Markdown, instruction examples, manifests, media, dynamic System values, native Tool schemas, autocomplete and both languages. Audit authored instructions and templates separately. Never invoke a hidden reader just to discard its output. Preserve direct authorized inspection through typed APIs. Ordinary diagnostics follow the visible projection.
3. Today XML resolves exact paths using the installed index even for unloaded Nodes. Recommend rejecting a guessed hidden path at model ingress before automatic loading, credit or execution. Apply the same policy to paired forms, aliases and native model Tools. Preserve exact calls to **visible but unloaded** Actions. Keep a separate trusted resolution path for internal calls. Hidden controls publication. Runtime-only operations must also enforce caller authority, even when invoked directly.
4. Keep publication eligibility independent of private access. Anonymous reflection omits owner fields. A credential never makes a hidden field visible to the model. A hidden field can change without causing a new model request.

## System prompt State

Proposed declaration shape, subject to macro support.

```swift
@State(name: "prompt", scope: .owner, hidden: true)
public let prompt: StateField<PromptSummary> = .init { .unconfigured }
```

The field owns one authoritative selection. A typed summary exposes configuration status, startup paths, dynamic paths, capacity and a projection revision. It contains no rendered prompt, credentials, service references or samples. Keep selection identities, overlap counts, recency, frequency, expiry, language and measured byte counts inside the same field's private runtime. Derive the summary from each successful transaction. Never maintain two independently writable selections.

The existing StateField requires an encodable, equatable value. StateCell is main-actor isolated. The [current selection](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/PromptSelection/README.md) uses synchronous transactions. Extend the managed field mechanism with a typed, field-local runtime and immutable read projection. Use the existing cell runtime pattern as a starting point. Serialize changes per field, publish the derived value atomically and notify after commit. Keep expensive projection and asynchronous sampling outside the lock and off the main actor where supported. Keep StateDomain generic and preserve the compiled target boundaries.

| Input | Transition |
| --- | --- |
| First authenticated configuration | Resolve startup paths against this installation. Initialize lazily. Repeating the same configuration preserves all paging data. An invalid replacement leaves the old generation intact. |
| Explicit load or unload | Stage the selection, validate the candidate against grants and capacity, then commit and return the existing receipt. Keep XML spelling and ordering. |
| Model reference and verified use | Agents reports the original request and Action. Actions validates the current publication and applies the existing distinction between access recency and verified frequency. |
| Publish a new request | Advance the eight-publication window once, expire idle selections and freeze the view. Sample visible State once against that view. Only current measurements may update byte estimates. |
| Inspect, observe, retry or re-render | No publication, sampling of the prompt field, new usage credit or expiry advancement. Reuse the frozen request on retry. |
| Close or reset | Close retires the session handle and pending work. An authorized explicit reset restores startup residency for that type and invalidates older publications. |

Only a change to the public summary emits an observation. A usage hit that leaves the view unchanged can still commit internal metadata. This avoids a feedback loop between prompt preparation and State observation. Hidden projection also prevents self-inclusion. Recursive rendering would arise if a reader tried to build a new prompt during sampling.

## Invocation and cleanup

- Retain the ordered context route in [Round](../../../MobileHarness/Actions/Support/Contracts/Round.swift). It currently calls a prompt closure directly. Adapt it to create a bounded invocation with the verified directory, lease, credential and cancellation checks. Dispatch the System handler with ActionStateContext. Merely changing the handler signature would skip this requirement. Preserve admission order, rollback, invalid scope rejection and one result per call.
- Use the same Node operation for a credentialed direct Tool with an authorized request context. Writer needs no Channel. Keep its model calls in emission order and its layer and workspace grants independent. Neither direct dispatch nor Channel registration grants permission to select a different owner.
- Resolve System.States.prompt through the ordinary owner field resolver. A channel can read and observe the summary without a prompt provider. Keep a read-only PromptTree facade for rendering. Its session handle fences stale publications and measurements. Host convenience load and unload methods must use the same checked transaction. Configuration, reset and publication processing remain typed runtime operations with no model-supplied setters.
- Preserve anonymous standalone projections for callers without identity. They have no access to owner fields. Keep anonymous edits confined to the isolated projection for compatibility. A command targeting an owner field without a live grant fails before effects.
- Delete the separate registry store, credential prompt pointer, prompt dependency slot, PromptInjection, PromptContext, provider property and channel prompt identity comparison after migrating callers. Preserve request identity checks and candidate validation. AgentPromptRegistry retains only session handles and attribution. No stateful callback to an Agent may be retained in a domain.

## Remaining dependencies

Use one test for each provider. If it only supplies the caller's mutable facts, move those facts to the owning Node. If it performs an effect, establish who may perform it and how it ends before removing the port.

| Boundary today | Target and condition for removal |
| --- | --- |
| `.agent.prompt` | Remove once System owns the selection. Preserve validation as a request-scoped check. No caller provides a mutable tree. |
| `taskWriter` and `directTask` | Remove together after AgentTask owns the repository and both routes return committed receipts. Grant access through the authenticated invocation. |
| `.agent.workspace` | [Writer workspace transitions](../../../MobileHarness/Agents/Writer/Workflow/WorkspaceEntry/WriterWorkspaceTransitions.swift) currently authorize effects, reserve workspace IDs and attribute history. Use existing Workspace, Editor and Vim selection facts. Avoid a second mutable selection. Migrate reservation and attribution through idempotent operations and receipts before retiring the adapter. A retained owner selection must never authorize another delegation to edit. |
| `.gateway.sender` | Send is a transport operation. Keep the narrow invocation-bound sender until composition can supply a neutral transport with authenticated sender, destination policy, parent correlation, cancellation and delivery receipts. A saved recipient or message in State cannot replace delivery. Keep Actions independent of Gateway and Agents. |

After each step remove empty provider types and obsolete lease comparisons. Retain the injection mechanism only for live dependencies that still need it. Installation services such as storage and hardware remain composition inputs. They never become per-owner State.

## Delivery and acceptance

| Step | Owners and exit criteria |
| --- | --- |
| 1. Visibility | Update macro declarations and generation, Actions contracts, directory, manifest and renderers, Assistant XML parsing and Writer schemas. Test both flag values, both scopes, hidden-only subtrees, exact guessed paths, zero hidden reads, authorized native access and visible unloaded calls. |
| 2. Prompt | Update ManagedState, SystemActions, SystemActionApp, PromptTree, PromptSelection, Round, ChannelBindings, ActionShell, Injection and Agents context, output and diagnostics. Remove the old prompt injection path in this step. Test cross-session sharing, type isolation, replacement, rollback, stale work, publication races, notification counts, expiry, unchanged snapshots and installation shutdown. |
| 3. Tasks | Follow [AgentTask ownership](AgentTask-Ownership.md). Retire both task mutation paths, repository injection into Agents and the Agent-owned publisher. Test scheduled and direct parity, concurrent sessions, write failures, stale grants, startup reconciliation, history and presentation. This work can proceed independently of prompt paging. |
| 4. Consumers | Migrate [Writer dynamic tools](Writer-Context-History.md#dynamic-tools-and-live-state) after step 2. Migrate [Island presentation](Agent-Island-Ownership.md) by source. AgentTask supplies committed task facts. Respect the separate arbitration and capacity plan. |
| 5. Remaining providers | Review workspace assignment and gateway sending separately. Move durable facts to the owning Node where appropriate. Keep live workspace authority, peer transport and resource services behind explicit ports until a replacement preserves checks, cancellation and cleanup. Never store providers, grants or mutable Agent references in a State payload. |

At each cutover use one writer per field and remove superseded protocols and tests in the same change. Update the Actions and Agents guides, module and affected directory READMEs, macro documentation and application architecture when implementation changes. Exercise the relevant fixtures in Tests/Actions and Tests/Agents, then run the engineering and simulator checks. Record offline, real-model and device evidence separately.
