# Agent-private context and Actions context

[Development guide](../../AGENTS.md) · [Actions capability directory](../../../Actions/Support/Contracts/CapabilityTree/README.md)

## Responsibilities

Agents keeps workflow data and history in role repositories. AgentPromptRegistry manages session handles and attributes verified use. Actions retains one selection per registered Swift type. Its [PromptTree](../../../Actions/PromptTree.swift) handles provide projection, sampling, rendering and transactional commands.

| File | Responsibility |
| --- | --- |
| [PromptSelection](../../../Actions/Support/Contracts/CapabilityTree/PromptSelection/README.md) | Selection state machine and Agent.json `actions` configuration |
| [AgentPromptRegistry.swift](AgentPromptRegistry.swift) | Role lifetime, shared installation reference, publication verification and usage attribution |
| [AgentContextRepository.swift](AgentContextRepository.swift) | Typed private role context |
| [AgentFixedTaskCoordinator.swift](AgentFixedTaskCoordinator.swift) | Admission, status and reply delivery for fixed requests in the private context ledger. Role lifecycle controls admission. |

## Prompt selection

Role workflows read shared State through typed Nodes. AgentPromptRegistry binds the container credential when opening a handle. Publication, diagnostics and Channel registration use that same credential. AgentTask.list resolves in the owner’s domain. Speech.speaking and Speech.listening resolve in the shared installation. A publication holds a weak reference to its issuing handle. The registry verifies that the handle is still registered by identity before sampling or crediting it. The publication carries no role or session fields. Prompt selection controls publication only. Package fixtures can inspect the underlying directory.

AgentPromptRegistry.tree returns the live PromptTree for a role and session generation. Only this registry indexes handles by session and role. Publication lookup verifies that its original tree is still registered by object identity. The router supplies a handle and candidate validator when opening the root Channel. Load and unload commit to the selection shared by all sessions of that type. Anonymous handles have independent selections. System set and unset execute on the installed root. Closing a session retires only its handles and publications. Replacing a registered instance requires a new credential and preserves the type’s selection, usage and measurements until the Actions installation shuts down.

`PromptSelection.Configuration` decodes `startup`, `maximumDynamicLoads` (default 8, range 1...128) and `pressureTieBreak` (`recency` or `promptBytes`). Unknown keys and explicit `null` values are rejected.

The [Node selection policy](../../../Actions/Support/Contracts/CapabilityTree/PromptSelection/README.md) owns the startup footprint, access order, overlap, expiration and replacement. A new publication advances the usage window. Inspection leaves it unchanged.

## Sessions and publications

`AgentPromptRegistry` binds the shared CapabilityTree from ActionsContainer. It admits up to 64 sessions and 16 roles per session and rejects overflow. Opening inserts an empty role map. Closing removes it and closes its handles. Reopening creates new handle identities. Assistant State reads and diagnostics bind the same stable editor identity for Editor and Vim across all handles. Actions owns the selection until shutdown.

| Operation | Contract |
| --- | --- |
| tree(session:role:configuration:credential:) | Reuse the handle for a matching grant and configuration. A configuration change restores surviving loads and retires all previous handles for that type. |
| existing(_:_:) | Require the live role tree without creating it. |
| PromptTree.prepare() | Freeze selection, language and usage credits for this request. |
| snapshot(of:) | Verify the issuing handle and selection generation and sample each published State. |
| recordUse(of:manifest:publication:) | Credit one verified model request to its original selections. |

Load and unload enter the authenticated round. The Shell dispatches them to the System Node with the lease credential. The Node edits its hidden owner State. Candidate validation runs before commit. Failure leaves the previous selection intact.

All roles and sessions share the [System GlobalState](../../../Actions/Tree/README.md#root-capability-tree). The common State sampling pass reads committed values. Prompt reset and role replacement preserve the shared map. A sampled snapshot keeps its original values.

## Usage counting

A role credits a model call only when its original publication presented the Action and the installed schema verifies it. Calls with unknown aliases or paths, invalid or undeclared arguments, or no matching manifest entry never count. Calls a role constructs itself, such as fixed-task, trigger or expanded playback calls, never count. Counting happens at parse time, so Shell admission, rejection, failure or a cancelled generation do not change it. A paired call counts its opening only. A use credits each dynamic selection whose footprint presents the Action and whose identity is unchanged; resident content is never credited. Only the most recent publication for the selection can earn credit, and only through its original live handle.

## Request flow

Assistant binds the visible declarations and shares the installation’s model-visible Action index through the publication view. The original model output carries a lightweight ModelAccess with the publication identity, canonical Action and a weak registry reference. AgentOutputRouter checks the producer and active round before applying the report through the session’s PromptTree handle in order with System commands. PromptTree discards superseded references. Known paths load their owning Node even on argument rejection. Candidate validation precedes commit. The frozen request, native grants and execution checks remain unchanged. No extra State sampling or synthetic load result occurs. Assistant samples the publication once and passes the snapshot to AgentChatContextBuilder.actionTreeProjection. Chat converts State media to provider inputs and returns the corresponding manifest. Writer uses a fixed Tool projection and reads workspace States on the installed Editor and Web Nodes.

Diagnostics walks only visible children of the existing role view without publishing a request, advancing retention or rendering Markdown. Each mounted State runs once per refresh, including GlobalState and media. The [owner credential](../../../Actions/Support/Contracts/ManagedState.swift) authorizes AgentTask.list. Diagnostics and publication read shared Speech State from the same installation. A session change, changed revision, retired tree or cancellation invalidates the refresh.

## Private evidence

A communication.output record stores the prepared message ID, producing role, contract, content, target and causal parent. Gateway owns the separate delivery record. Execution records store the returned value with the transaction that consumed it.
