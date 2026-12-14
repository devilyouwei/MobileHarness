# Agent-private context and Actions context

[Development guide](../../AGENTS.md) · [Actions capability directory](../../../Actions/Support/Contracts/CapabilityTree/README.md)

## Responsibilities

Agents keeps workflow data and history in role repositories. AgentPromptRegistry owns role lifetimes, configuration, publication identity and attribution of verified use. Actions implements projection, sampling, rendering, transactional commands and retention in a separate [PromptTree](../../../Actions/PromptTree.swift) for each live role.

| File | Responsibility |
| --- | --- |
| [PromptSelection.swift](../../../Actions/Support/Contracts/CapabilityTree/PromptSelection.swift) | Selection state machine and Agent.json `actions` configuration |
| [AgentPromptRegistry.swift](AgentPromptRegistry.swift) | Role lifetime, shared installation reference, publication verification and usage attribution |
| [AgentContextRepository.swift](AgentContextRepository.swift) | Typed private role context |
| [AgentFixedTaskCoordinator.swift](AgentFixedTaskCoordinator.swift) | Fixed task coordination |

## Prompt selection

Role workflows read shared State through typed Nodes. During publication, AgentPromptRegistry passes the matching AgentDependencies to PromptTree so Task.current and Speech.speaking sample the role’s own records. The publication retains no service references. Prompt selection controls publication only. Package fixtures can inspect the underlying directory.

AgentPromptRegistry.tree returns the live PromptTree for a role and session generation. The authenticated producer supplies its binding when the router opens the root Channel. System commands commit to that instance. Direct callers use the instance for GlobalState. Closing or replacing the role invalidates its old tree and publications without invalidating other roles or shared Nodes.

`PromptSelection.Configuration` decodes `startup`, `maximumDynamicLoads` (default 8, range 1...128) and `pressureTieBreak` (`recency` or `promptBytes`). Unknown keys and explicit `null` values are rejected.

Startup paths form the resident footprint: they, their ancestors and their required children are always presented and cannot be unloaded. Each explicit `load` adds one dynamic selection; loading a resident path is a no-op, and repeating a dynamic load counts as a use. `unload` releases the exact dynamic selection, or with `recursive` every dynamic descendant too. Unloading a resident path or a required child throws `requiredNode`; unloading an unselected path has no effect. Members another selection still presents stay visible, so an independently loaded child keeps its content when its parent is released.

Each dynamic selection keeps its footprint, a unique identity, its last-used window and use counts per window. `publish()` begins a new context publication: it advances the window, discards counts older than eight windows and releases selections unused for eight windows. When a load exceeds capacity, the selection with the fewest recent uses is released. Ties go to the older use and then the lexically smaller path. With `promptBytes`, tied candidates are first compared by the UTF-8 size of the remaining selection, measured through the directory with the most recent sampled State sizes, and the incoming selection is never chosen. Sampled sizes belong to one presentation language and are cleared when it changes. Changing a role's configuration restores surviving dynamic selections and their counts under the new startup paths and capacity.

## Sessions and publications

`AgentPromptRegistry` binds the shared CapabilityTree from ActionsContainer. It admits up to 64 sessions and 16 roles per session and rejects overflow. Opening inserts an empty role map. Closing removes it and closes its Prompt Trees. Reopening creates new tree identities.

| Operation | Contract |
| --- | --- |
| tree(session:role:configuration:) | Create or reuse the configured PromptTree. Changing configuration restores surviving loads and invalidates the previous tree. |
| existing(_:_:) | Require the live role tree without creating it. |
| PromptTree.prepare() | Freeze selection, GlobalState, language and usage credits for this request. |
| snapshot(of:) | Verify the role generation and sample each published State. |
| recordUse(of:manifest:publication:) | Credit one verified model request to its original selections. |

System commands enter the authenticated round. The Shell applies them to its bound PromptTree transaction. Candidate validation runs before commit. Failure leaves the previous selection and GlobalState intact.

GlobalState is stored per role context and survives reconfiguration. Actions validates keys (1–64 UTF-8 bytes) and values (up to 1024 bytes). The store rejects a 33rd key or an encoded dictionary above 4096 bytes. Projection binds the values to the root GlobalState reader, so they are sampled through the common State renderer.

## Usage counting

A role counts a call when it parses the call from native model output and the manifest of the publication that produced the request verifies it. Calls with unknown aliases or paths, invalid or undeclared arguments, or no matching manifest entry never count. Calls a role constructs itself, such as fixed-task, trigger or expanded playback calls, never count. Counting happens at parse time, so Shell admission, rejection, failure or a cancelled generation do not change it. A paired call counts its opening only. A use credits each dynamic selection whose footprint presents the Action and whose identity is unchanged; resident content is never credited. A publication from an earlier session generation counts nothing.

## Request flow

Assistant builds its CapabilityRegistry from the publication view. It samples the publication once and passes the snapshot to AgentChatContextBuilder.actionTreeProjection. Chat converts State media to provider inputs and returns the corresponding manifest. Writer uses a fixed Tool projection and reads workspace States on the installed Editor and Web Nodes.

Diagnostics walks the visible children of one role view per refresh without rendering Markdown. Each non-media reader runs once, including that role's GlobalState. A changed revision, retired tree or closed session discards the refresh.

## Private evidence

A communication.output record stores the prepared message ID, producing role, contract, content, target and causal parent. Gateway owns the separate delivery record. Execution records store the returned value with the transaction that consumed it.
