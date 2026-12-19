# Owner State, model visibility and dependency migration

## Decision and scope

Use one in-memory State domain per registered Swift type. The owning Node declares each field and implements its transitions. Keep the public Swift member, the model projection and permission to invoke it separate. This plan extends [type-owned State](../../completed/Type-Owned-State.md) and the [current prompt selection implementation](Actions-Prompt-Selection-Ownership.md#implementation). Steps 1 and 2 cover model visibility and the hidden prompt field. See [verification](../../validation/Hidden-Prompt-State.md). Task ownership, Writer tool selection and other service migrations remain separate.

The [current registry](../../../MobileHarness/Actions/Support/Contracts/ManagedState.swift) retains the grant and private State domain for each type. The domain contains System.prompt. The [current injection interface](../../../MobileHarness/Actions/Support/Injection/README.md) carries workspace operations and messaging. [AgentTask](AgentTask-Ownership.md) owns its ledger and repository. Scheduled and direct requests use the same owner domain.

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

- The metatype selects the domain within one installation. The current credential authorizes access. A type name, role, session, JSON setting or model argument grants nothing. Keep Agent session correlation in Agents. Actions owns its registration, operation identifiers, cancellation and service leases.
- Revocation ends access and subscriptions. Replacement uses a fresh grant over the same domain. Reconfiguration and explicit business transitions can change values. Suspension fences work and ends subscriptions. Installation shutdown discards all cells. A process restart creates a new installation.
- Retain Agent orchestration such as input queues, model budgets, in-flight requests, history assembly and delegation sequencing in Agents. Retain service implementations and permissions outside State values.

## Model visibility

Use a single declaration option, `hidden: Bool = false`, for both macros. Apply it to an Action declaration or a State member, including computed and managed State. Keep `scope` independent.

| Example | Scope | Hidden | Model behavior | Authorized native behavior |
| --- | --- | --- | --- | --- |
| GlobalState and Speech policy | shared | false | Eligible for reflection | Typed reads and observations |
| AgentTask.list | owner | false | Only the caller's active tasks when selected | Read or observe own list |
| System.prompt | owner | true | Never enumerate or sample | Read or observe own selection summary |
| System load and unload | Owner required for private mutation | false | Available under existing protocol and grants | Same Node transaction |
| Internal lifecycle operation if declared as an Action | Explicit runtime grant | true | Excluded from model discovery | Only the authorized runtime entry point |

1. Carry the flag from [macro expansion](../../../Macros/BehaviorDefinitions/README.md) through installed descriptors. Keep typed paths, translations and trusted dispatch. Derive a model-facing inventory before path expansion, required children, counts, search, sampling and measurement. A hidden-only branch contributes no empty section. Exact selection, ancestors, recursive loads and alternate snapshot selections cannot restore a hidden member.
2. Use that inventory for model docs, Markdown, instruction examples, manifests, media, dynamic System values, native Tool schemas, autocomplete and both languages. Audit authored instructions and templates separately. Never invoke a hidden reader just to discard its output. Preserve direct authorized inspection through typed APIs. Ordinary diagnostics follow the visible projection.
3. XML resolves exact paths using the model-visible index even for unloaded Nodes. Reject a guessed hidden path at model ingress before automatic loading, credit or execution. Apply the same policy to paired forms, aliases and native model Tools. Preserve exact calls to **visible but unloaded** Actions. Keep a separate trusted resolution path for internal calls. Hidden controls publication. Runtime-only operations must also enforce caller authority, even when invoked directly.
4. Keep publication eligibility independent of private access. Anonymous reflection omits owner fields. A credential never makes a hidden field visible to the model. A hidden field can change without causing a new model request.

## System prompt State

The [System declaration](../../../MobileHarness/Actions/Tree/SystemActions.swift) uses an object schema for the summary.

The field is declared with `scope: .owner, hidden: true` and `StateField<PromptSummary>.promptSelection`.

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

- Retain the ordered context route in [Round](../../../MobileHarness/Actions/Support/Contracts/Round.swift). Create a bounded invocation with the verified directory, lease, credential and cancellation checks. Dispatch the System handler with ActionStateContext. Merely changing the handler signature would skip this requirement. Preserve admission order, rollback, invalid scope rejection and one result per call.
- Use the same Node operation for a credentialed direct Tool with an authorized request context. Writer needs no Channel. Keep its model calls in emission order and its layer and workspace grants independent. Neither direct dispatch nor Channel registration grants permission to select a different owner.
- Resolve System.States.prompt through the ordinary owner field resolver. A channel can read and observe the summary without a prompt provider. Keep a PromptTree handle for rendering and controlled operations. Its session handle fences stale publications and measurements. Host convenience load and unload methods must use the same checked transaction. Configuration, reset and publication processing remain typed runtime operations with no model-supplied setters.
- Preserve anonymous standalone projections for callers without identity. They have no access to owner fields. Keep anonymous edits confined to the isolated projection for compatibility. A command targeting an owner field without a live grant fails before effects.
- Delete the separate registry store, credential prompt pointer, prompt dependency slot, PromptInjection, PromptContext, provider property and channel prompt identity comparison after migrating callers. Preserve request identity checks and candidate validation. AgentPromptRegistry retains only session handles and attribution. No stateful callback to an Agent may be retained in a domain.

### Post-migration cleanup

- Remove the obsolete prompt-specific route type from DependencyPath and Inject. Keep invocation-scoped workspace and gateway checks. The macro must require ActionStateContext for synchronous context commands and reject raw execution metadata, service injection and phase callbacks there.
- Consolidate the public dependency snapshots used by CapabilityTree, ActionShell registration and AgentOutputRouter. AssistantPromptBinding passes its per-session sender and prompt policy directly into ChannelBindings. AgentTask derives workflow authority from the credential and stores no Agent callback in its private State.
- In AgentOutputRouter check the effective role catalog, open round and current owner grant independently of service providers. Keep the authenticated lease and candidate check in Actions. Remove duplicate lease assignment and stale missing-service handling from Round. Retain the ordered result, cancellation and failure reporting.
- Keep candidate validation on the real System command path. Remove the test-only validation overload on PromptTree. Exercise rollback through an authenticated Round in PromptTreeTests. Check service lifetime and mounted State in ActionAuthoringTests and ContainerContextTests. Reconcile the macro, Actions Injection, Contracts, Assistant, Agents Support and architecture guides and run repository checks and simulator builds.

## Remaining dependencies

Use one test for each provider. If it only supplies the caller's mutable facts, move those facts to the owning Node. If it performs an effect, establish who may perform it and how it ends before removing the port.

| Boundary today | Target and condition for removal |
| --- | --- |
| `.agent.prompt` | Removed with the System.prompt migration. Preserve validation as a request-scoped check. No caller provides a mutable tree. |
| `taskWriter` and `directTask` | Removed together. Both routes authorize the registered participant and commit inside AgentTask. |
| `.agent.workspace` | [Writer workspace transitions](../../../MobileHarness/Agents/Writer/Workflow/WorkspaceEntry/WriterWorkspaceTransitions.swift) currently authorize effects, reserve workspace IDs and attribute history. Use existing Workspace, Editor and Vim selection facts. Avoid a second mutable selection. Migrate reservation and attribution through idempotent operations and receipts before retiring the adapter. A retained owner selection must never authorize another delegation to edit. |
| `.gateway.sender` | Send is a transport operation. Keep the narrow invocation-bound sender until composition can supply a neutral transport with authenticated sender, destination policy, parent correlation, cancellation and delivery receipts. A saved recipient or message in State cannot replace delivery. Keep Actions independent of Gateway and Agents. |

After each step remove empty provider types and obsolete lease comparisons. Retain the injection mechanism only for live dependencies that still need it. Installation services such as storage and hardware remain composition inputs. They never become per-owner State.

## Independence from Agent sessions

Treat Actions as a running application system with external callers. The owner type selects a private domain. A live credential grants access. An Agent runtime session identifies a caller-side interaction. Only Agents needs to map that interaction to outstanding calls. Do not use the interaction ID, a hash of it or a renamed copy to select, initialize, authorize or clear an Actions State, Event, operation or persistent record.

A caller can disappear without a stop callback. Revoking its credential invalidates its outstanding access and subscriptions. A replacement of the same type receives a fresh credential and sees current committed values. Read current State on reconnect and observe subsequent changes without a gap. An Event describes an occurrence and has no implicit replay guarantee. Use a durable record or a queryable State when the outcome must survive disconnection. Explicit business transitions, device changes and resource expiry can advance State while the caller is absent.

Actions shutdown discards installation memory. Nodes that own durable records initialize themselves from Storage according to their recovery rules. Keep storage identity separate from access grants and operation IDs. In particular, restarting a caller must not rerun installation recovery, reset a prompt selection, cancel a business task or assign an old Writer grant to a new instance.

### Boundary audit and migration order

The table records the dependencies found at the time of the audit. Each step must preserve existing rejection, cancellation and completion behavior before removing the old path.

| Order | Coupling at review | Proposed change and test |
| --- | --- | --- |
| 1. Host composition | [ModuleRegistration](../../../MobileHarness/App/Composition/ModuleRegistration.swift) asks Agents to prepare the Actions installation. [AgentRuntime](../../../MobileHarness/Agents/AgentRuntime.swift) places interactionSessionID in [ActionAssemblyRequest](../../../MobileHarness/Actions/Support/Contracts/ActionAssemblyPorts.swift). [ActionsBusinessAssembly](../../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) forwards it to the endpoints. The request also carries the conversation store, policy, callbacks and model maintenance. | Let host composition install Actions from its own services before registering callers. Distinguish installation services from caller capabilities. During cutover identify all consumers of the root ID and replace each authorization check before dropping the field. Test Actions startup without an Agent instance and replacement of the caller with Actions left running. |
| 2. Calls and prompt handles | [AgentOutputRouter](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift) constructs [ExecutionOwner](../../../MobileHarness/Actions/Support/Contracts/ExecutionOwner.swift) with endpoint, incarnation and session. [ActionShell](../../../MobileHarness/Actions/Support/Contracts/ActionShell.swift) validates the session on admission and channel access. [PromptTree](../../../MobileHarness/Actions/PromptTree.swift) also matches role and session. Direct dispatch, scheduler, result ledger and resource cleanup use session identity. | Keep the session-to-operation mapping in Agents. Use Actions-issued registration and operation handles. Separate operations belonging to two simultaneous interactions of one caller. Direct Tools need no Channel. Preserve unauthenticated shared reads, private credential checks, request manifests, stale publication rejection, bounded cleanup, late-result isolation and device stop. Exercise cancellation of one interaction without affecting its sibling. |
| 3. Speech and dependent controls | [SpeechPerceptionAgent](../../../MobileHarness/Agents/SpeechPerception/SpeechPerceptionAgent.swift) mutates listening policy and revision. [VoiceSessionCoordinator](../../../MobileHarness/Actions/Tree/Speech/VoiceSessionCoordinator.swift) mirrors them and calls back to the role. [SpeechExecutionEndpoint](../../../MobileHarness/Actions/Tree/Speech/SpeechExecutionEndpoint.swift), Speech input and synthesis, Avatar captions, Camera control and Bluetooth presentation also admit calls by external session. | Make Speech the sole owner of listening intent and revision, following the shared speaking field. Distinguish intent, temporary pause and actual microphone availability. Publish committed changes. Agents owns interruption of inference, reply cancellation and input queue cleanup. Preserve explicit user stop, device permission revocation, capture generation, stale audio rejection and recording handoff. Replacing the Agent alone must not create consent, reopen hardware or overwrite policy. |
| 4. Native requests and activities | [ActionRequestSlot](../../../MobileHarness/Actions/Support/Contracts/ActionRequestSlot.swift) checks the caller session for History and Camera album replies. Provider settings and discovery stage requests by session. Native Editor access, NexArm scan ownership and Island updates also consume externally supplied session IDs. The Island publisher creates a separate ID in Agents. | Bind replies to single-use request handles, native windows to window lifetimes, scans to operation grants and activities to producer handles and revisions. Test expiry, delayed callbacks and replacement. Keep hardware stop controls independent of Agent availability. Follow [Island ownership](Agent-Island-Ownership.md). |
| 5. Owner-specific policy | [AgentTaskActionApp](../../../MobileHarness/Actions/Tree/AgentTask/AgentTaskActionApp.swift) has no session key but translates two metatypes to fixed role names and branches on endpoint, delegation and cancellation route. [ExecutionProjections](../../../MobileHarness/Agents/Support/Execution/ExecutionProjections.swift) supplies the Assistant editor identity. The workspace and sender adapters are still live dependencies. | Bind stable business participants and explicit permissions at registration. Resolve private selection inside Actions. Keep Writer delegation authority independent of retained workspace and task values. Preserve explicit Assistant cancellation on conversation replacement. Verify that late Writer commits fail after grant retirement. |

Actions-local capture generations, audio ownership, physical connection tokens, playback turns, Vim document sessions, native window lifetimes and independent resource leases still protect real resources. Trace the issuer and consumers before changing any field named session. Keep peer routing, model requests and caller-side session correlation in Agents. Any exception requiring an Agent session inside Actions needs a documented concrete dependency and user review before implementation.

### Installation cutover

App builds an ActionAssemblyRequest without a session. ApplicationActionAssembly prepares one shared history binding and failure sink for this installation. The existing title and maintenance ports resolve their weak host only on use. Installing Actions must not read the AgentContainer or create a role. These services remain pending their separate migrations. ModuleRegistration configures and starts Actions first. Gateway configures and opens transport next. The Agents startup step alone creates the Agent execution binding, allocates an interaction ID and validates role coverage against the installed catalog. Release pending bindings on startup rollback. Share the same Assistant context and history store across this cutover to avoid a second writer. Remove AgentExecutionPreparation and its AgentBusinessRequest alias. Update AgentContainer, AgentRuntime, AgentHostBindings and ActionsBusinessAssembly.

Remove the root session parameter from ActionEndpoints, RuntimePresentation, BluetoothStatusPresenter, CameraExecutionEndpoint and SpeechExecutionEndpoint. Replace their string checks with a live Actions invocation check. Closed calls, revoked leases and cancellation must fail before effects. Nested Camera.open preparation remains covered by the parent invocation. ManagedState keeps a reference to the parent call context and rechecks admission before child effects without inheriting a private grant. Remove the camera authorization callback into voice. Preserve device readiness, native revisions, voice-run controls and role admission in their respective owners. Channel and direct execution correlation and the remaining live voice bridge are separate migrations.

Exercise installation without an Agent runtime, cross-session calls, expired invocations, replacement, Bluetooth revision ordering, recording preparation and failure forwarding in BehaviorAssemblyTests, ContainerFailureTests and CameraEnhancementTests. Keep direct fixtures scoped to one call. Extract the foundation and Actions service group from ModuleRegistration. ProductionCompositionAcceptance must start that group with no Agent host attached, exercise a native shared State transition, join shutdown with Gateway still cold and then run full production startup. The Gateway lifecycle step handles its own startup rollback. Release Agent bindings only for the full lifecycle, after Actions drains. Update application architecture, App composition, Agents, Actions composition, contracts, Speech, Camera, Bluetooth and test guides. Run the engineering checks and all simulator builds.

### Execution and prompt cutover

Actions issues a fresh execution identity at registration. ExecutionOwner pairs an opaque operation identifier with the endpoint and incarnation for producer-wide shutdown. AgentManager owns up to 64 interaction routes independently of Channel capacity. Overflow rejects registration. Full retirement and producer shutdown release capacity. Retiring an interaction drops pending round references and joins closing tasks without reissuing handles for late errors. Admit one identity per registered producer and interaction, reuse it for resources, direct Tools, grants and scheduled rounds, and retire it on interaction cleanup or producer stop. Validate feedback against that exact mapping before accepting it. Interruption retains a settlement boundary and keeps the route usable. Full retirement removes retry evidence and joins resource cleanup. Cancellation for one interaction must leave a sibling with identical round, input and endpoint untouched. Execution identity grants no private State access.

Update the FunctionContracts shell, ChannelBindings, ScheduledAction and execution management ports, the execution coordinator, direct dispatcher, resource coordinator, Channel scheduler and result ledger. The host supplies correlation metadata through ActionExecutionContext for diagnostics and the business consumers in steps 3 and 4 until those consumers migrate. Never use that field in Shell admission, direct dispatch, scheduling, result keys, lease cleanup or prompt access. Native Camera and NexArm use local execution identities.

Keep the session and role index in AgentPromptRegistry. Remove runtime identifiers from PromptTree and name its errors HandleError. Native calls omit session metadata. Validate installation, handle, configuration, publication and credential. Bind candidate validation to a live handle and reject stale or swapped handles at installation, snapshot and mutation. Update SystemActions, ChannelState, AgentOutputRouter, AgentRuntimeAssembly, execution projections and feedback, Assistant bindings and the AgentManager task grants. Preserve direct Tools without a Channel.

Update the application and owning module, support, Shell, Assistant, device and test READMEs. Migrate execution, resource, prompt, feedback, Gateway and role fixtures. Cover same-producer concurrent interactions, late receipts after replacement, stale prompts, resource stop and bounded route retirement. In BehaviorTranslationTests compare the full decoded Editor file list and exact workspace identity across two interactions. JSON object key order is outside the file listing contract. Run the architecture checks, Swift tests and simulator builds.

### Speech and voice control cutover

SpeechActionApp and SpeechExecutionEndpoint share one installation-owned listening snapshot. SpeechListenerCommands accepts a user intent with a revocable gesture ticket or an explicit setListening flag. Only Speech assigns revisions. Retire the old SpeechListeningPolicy source and its Xcode navigator reference. Publish the committed snapshot to Node listeners and forward consent transitions through SpeechInputSession to SpeechPerception. The role retains UI generation checks, peer routing and Assistant interruption semantics. A user stop cancels pending replies and clears queued inputs. A model stop leaves its generating reply alone. Native stop retires outstanding gestures even when already disabled. Rebinding a role cannot open capture. Report temporary recording and half-duplex holds separately from enabled intent and actual Speech.status capture.

Remove Agent session admission from SpeechAssembly, VoiceSessionConnections, VoiceSessionCoordinator, the App and Agents voice adapters and Avatar presentation. Validate live calls, native capture identity, presentation tokens and cancelled turns. Live Detection and Recognition use the bound input grant. File transcription keeps its explicit file grant and requires no open microphone. Speech.WakeName issues separate reader and settings editor clients without an Agent session. Preserve editor and enrollment run IDs. Native microphone retirement proceeds independently of peer notification and joins both on completion. Synthesis and Playback use queue grants, voice-run generations, source, input and single-use audio handles. AssistantSpeechOutput alone correlates independent caller inputs with Speech scopes. AgentRuntime routes terminal error and cancellation signals to this index so a delayed failure cannot clear unrelated audio via presentation. Preserve rejection of stale handles and cancellation isolation for equal input IDs.

Update the application, App composition, Actions contracts, Speech children and Avatar, Agents SpeechPerception and Assistant output READMEs. Align localized SpeechPerception role descriptions with the new boundaries. Exercise protected gestures, stale revocation, replacement, native input and audio ownership, interruption, recording handoff and playback cleanup in Actions and Agents tests. Run repository checks and iOS builds.

### Storage migration backlog

Move all direct Storage access out of Agents in separate vertical changes. [ServiceFactories](../../../MobileHarness/App/Composition/ServiceFactories.swift) supplies [AgentRepositories](../../../MobileHarness/Agents/AgentRepositories.swift) and file services. [AgentContainer](../../../MobileHarness/Agents/AgentContainer.swift) and AgentRuntime build stores and callbacks from those inputs. Inventory actual reads and writes separately from unused ports and value-type imports.

1. Start with Assistant conversations, messages, title updates, request logs and history images. [History](../../../MobileHarness/Actions/Tree/History/README.md) currently receives the conversation store from Agents. Move creation, mutation, restoration, deletion and paging under Actions. Keep title generation, context selection and model encoding in Agents. Use typed queries, commands, receipts and change events. Reflect only bounded summaries and identifiers in State. Keep private records and full payloads out of prompts.
2. Move Writer history, execution records and workspace reservation, followed by peer message persistence, invocation evidence, listening records, keyword settings and any remaining file or database access. Audit media and device repository parameters for removal where unused. Keep routing, delegation decisions and text generation in Agents. Store business IDs independently of session provenance. Review cross-registration historical Writer status separately from permission to modify a live delegation.
3. Verify one writer per record, idempotent retry after a lost reply, restart and interruption recovery, redaction, deletion, paging, unavailable Storage and a caller replaced during a write. Retire repository injection, direct file access, obsolete protocols and unused dependencies at each cutover. Update [application composition](../../../MobileHarness/App/Composition/README.md), the Actions and Agents guides and READMEs, owning Nodes, Storage contracts and boundary tests.

## Delivery and acceptance

| Step | Owners and exit criteria |
| --- | --- |
| 1. Visibility | Update macro declarations and generation, Actions contracts, directory, manifest and renderers, Assistant XML parsing and Writer schemas. Test both flag values, both scopes, hidden-only subtrees, exact guessed paths, zero hidden reads, authorized native access and visible unloaded calls. |
| 2. Prompt | Update ManagedState, SystemActions, SystemActionApp, PromptTree, PromptSelection, Round, ChannelBindings, ActionShell, Injection and Agents context, output and diagnostics. Remove the old prompt injection path in this step. Test cross-session sharing, type isolation, replacement, rollback, stale work, publication races, notification counts, expiry, unchanged snapshots and installation shutdown. |
| 3. Tasks | Follow [AgentTask ownership](AgentTask-Ownership.md). Retire both task mutation paths, repository injection into Agents and the Agent-owned publisher. Test scheduled and direct parity, concurrent sessions, write failures, stale grants, startup reconciliation, history and presentation. This work can proceed independently of prompt paging. |
| 4. Consumers | Migrate [Writer dynamic tools](Writer-Context-History.md#dynamic-tools-and-live-state) after step 2. Migrate [Island presentation](Agent-Island-Ownership.md) by source. AgentTask supplies committed task facts. Respect the separate arbitration and capacity plan. |
| 5. Remaining providers | Review workspace assignment and gateway sending separately. Move durable facts to the owning Node where appropriate. Keep live workspace authority, peer transport and resource services behind explicit ports until a replacement preserves checks, cancellation and cleanup. Never store providers, grants or mutable Agent references in a State payload. |

At each cutover use one writer per field and remove superseded protocols and tests in the same change. Update the Actions and Agents guides, module and affected directory READMEs, macro documentation and application architecture when implementation changes. Exercise the relevant fixtures in Tests/Actions and Tests/Agents, then run the engineering and simulator checks. Record offline, real-model and device evidence separately.
