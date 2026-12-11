# Agent-private context and Actions context

[Development guide](../../AGENTS.md) · [Actions capability directory](../../../Actions/Support/Contracts/CapabilityTree/README.md)

## Responsibilities

Agents keeps typed workflow and history data in its role repositories. This directory also owns everything a role needs to present Actions to its model: prompt selection, retention, usage counting, GlobalState values and frozen publications. Actions supplies the installed directory, projection, sampling, rendering and call verification, and never sees this state.

| File | Responsibility |
| --- | --- |
| [AgentPromptSelection.swift](AgentPromptSelection.swift) | One role's selection state machine and its Agent.json `actions` configuration |
| [AgentActionSessions.swift](AgentActionSessions.swift) | Session/role registry, GlobalState storage, root session commands, publication, counting and State reads |
| [AgentContextRepository.swift](AgentContextRepository.swift) | Typed private role context |
| [AgentFixedTaskCoordinator.swift](AgentFixedTaskCoordinator.swift) | Fixed task coordination |

## Prompt selection

`AgentPromptSelection.Configuration` decodes `startup`, `maximumDynamicLoads` (default 8, range 1...128) and `pressureTieBreak` (`recency` or `promptBytes`). Unknown keys and explicit `null` values are rejected.

Startup paths form the resident footprint: they, their ancestors and their required children are always presented and cannot be unloaded. Each explicit `load` adds one dynamic selection; loading a resident path is a no-op, and repeating a dynamic load counts as a use. `unload` releases the exact dynamic selection, or with `recursive` every dynamic descendant too. Unloading a resident path or a required child throws `requiredNode`; unloading an unselected path has no effect. Members another selection still presents stay visible, so an independently loaded child keeps its content when its parent is released.

Each dynamic selection keeps its footprint, a unique identity, its last-used window and use counts per window. `publish()` begins a new context publication: it advances the window, discards counts older than eight windows and releases selections unused for eight windows. When a load exceeds capacity, the selection with the fewest recent uses is released. Ties go to the older use and then the lexically smaller path. With `promptBytes`, tied candidates are first compared by the UTF-8 size of the remaining selection, measured through the directory with the most recent sampled State sizes, and the incoming selection is never chosen. Sampled sizes belong to one presentation language and are cleared when it changes. Changing a role's configuration restores surviving dynamic selections and their counts under the new startup paths and capacity.

## Sessions and publications

`AgentActionSessions` binds one `ActionCapabilityDirectory` from `ActionsContainer.capabilityDirectory()`. It admits up to 64 sessions and 16 roles per session and rejects overflow. Each session has a generation identity; closing a session discards its role contexts, and reopening it starts a new generation.

| Operation | Contract |
| --- | --- |
| `view(session:role:configuration:)` | The role's current view without publishing. Creates or reconfigures the role context. |
| `perform(_:arguments:session:role:configuration:validate:)` | Applies `load`, `unload`, `set` or `unset` through `SystemActionApp.perform` on a copy of the role context. `validate` sees the resulting view; any failure leaves selection and GlobalState unchanged. |
| `preparePublication(session:role:configuration:)` | Calls `publish()` and freezes the selection, view, GlobalState and language as a `Publication`. |
| `snapshot(of:)` | Samples and renders a publication once through the directory. Fails with `closed` when the session generation changed. |
| `snapshot(session:role:)` | Publishes and renders the role's existing context. |
| `recordUse(of:manifest:publication:)` | Counts one model-generated call. |
| `readState`, `readStates`, `stateFacts`, `visibleStatePaths`, `isMediaState` | Individual and grouped State observations. |

GlobalState is stored per role context and survives reconfiguration. Actions validates keys (1–64 UTF-8 bytes) and values (up to 1024 bytes). The store rejects a 33rd key or an encoded dictionary above 4096 bytes. Projection binds the values to the root GlobalState reader, so they are sampled through the common State renderer.

## Usage counting

A role counts a call when it parses the call from native model output and the manifest of the publication that produced the request verifies it. Calls with unknown aliases or paths, invalid or undeclared arguments, or no matching manifest entry never count. Calls a role constructs itself, such as fixed-task, trigger or expanded playback calls, never count. Counting happens at parse time, so Shell admission, rejection, failure or a cancelled generation do not change it. A paired call counts its opening only. A use credits each dynamic selection whose footprint presents the Action and whose identity is unchanged; resident content is never credited. A publication from an earlier session generation counts nothing.

## Request flow

The Assistant prepares a publication for each model round, builds its `CapabilityRegistry` from `publication.view`, and passes the publication to `AgentChatContextBuilder.actionTreeProjection`. That call renders the snapshot, converts State media into provider inputs and returns the manifest, which the worker keeps with the publication for counting during emission. Writer projects declarations from Editor, its editing backend and Web directly through the directory for its Tool definitions and reads their workspace States with `readState(path:)`.

## Private evidence

A communication.output record stores the prepared message ID, producing role, contract, content, target and causal parent. Gateway owns the separate delivery record. Execution records store the returned value with the transaction that consumed it.
