# Role messages and task admission

These types carry speech recognition, speech activity, keyword hits, pose and sound-source observations between role endpoints. AgentContracts registers the message types. Producers encode validated observations, and receiving roles interpret their meaning.

<a id="固定任务准入"></a>

## Fixed task admission

The fixed-task adapter validates the scoped envelope and invokes the receiving role's decoder. It preserves the requester, session and causal identity when constructing local input. Peer delegation uses the task request and event contracts. Delivery acknowledgment and the later execution outcome travel independently.

## Native inputs and internal messages

Native CameraFrame/PCM and typed UI/container observations reach their owning roles directly. This directory owns derived semantic messages and role-originated coordination, not a universal external-media Signal format. Perception and cognition use the same Agent communication boundary; neither denotes a new module or container. Execution requests are separate from role messages and share Gateway only for their respective transport/scheduling facilities. The cross-module view is maintained in the [overall input and Signal design](../../../README.md#native-input-and-internal-signals).

The sender creates a message UUID. The receiver uses it as the execution identity when admitting new work. Replies may carry a captured task and question address. Writer validates the address against its current assignment.

AgentTaskEvent version 1 carries the event identity, sequence, kind, current goal, optional window and failure. Assistant treats every executor listed by `AgentTaskMessaging.isPeer` uniformly: notices, questions and facts are rendered from generic `task*` prompt templates with the peer agent ID, never with executor-specific branches.

Compiled v9 configuration remains readable for programmatic callers. Its directed requests resolve the receiver by protocol. Bundled Agent.json uses v15 and compiles to v11 with explicit endpoint names.
