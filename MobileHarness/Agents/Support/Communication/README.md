# Role messages and task admission

These types carry speech recognition, speech activity, keyword hits, pose and sound-source observations between role endpoints. AgentContracts registers the message types. Producers encode validated observations, and receiving roles interpret their meaning.

<a id="固定任务准入"></a>

## Fixed task admission

The fixed-task adapter validates the scoped envelope and invokes the receiving role's decoder. It preserves the requester, session and causal identity when constructing local input. Peer delegation uses the task request and event contracts. Writer’s typed reply confirms delegation acceptance or returns an admission error to the waiting sender. Start, progress and terminal outcomes are best-effort publications. A question uses the addressed agent.task.ask.v1 protocol. Its reply confirms receipt. An answer requires a subsequent delegation message. A requester departure leaves the executor’s grant active.

## Native inputs and internal messages

Camera frames, typed Speech results and UI/container observations reach their owning roles directly. This directory owns derived semantic messages and role-originated coordination, not a universal external-media Signal format. Perception and cognition use the same Agent communication boundary; neither denotes a new module or container. AgentPeerTransport binds peer endpoints, and AgentPeerOutputPort sends through Gateway. The [local execution port](../Execution/README.md) carries Actions calls and execution feedback in process. The cross-module view is maintained in the [overall input and Signal design](../../../README.md#native-input-and-internal-signals).

The sender creates a message UUID. The receiver uses it as the execution identity when admitting new work. Replies may carry a captured task and question address. Writer validates the address against its current assignment.

AgentTaskEvent version 1 carries the event identity, sequence, kind, current goal, optional window and failure. Assistant treats every executor listed by `AgentTaskMessaging.isPeer` uniformly: notices, questions and facts are rendered from generic `task*` prompt templates with the peer agent ID, never with executor-specific branches.

Compiled v9 configuration remains readable for programmatic callers. Its directed requests resolve the receiver by protocol. Bundled Agent.json uses v15 and compiles to v11 with explicit endpoint names.
