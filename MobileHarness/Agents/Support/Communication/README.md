# Role messages and task admission

These types carry speech recognition, speech activity, keyword hits, pose and sound-source observations between role endpoints. AgentContracts registers the message types. Producers encode validated observations, and receiving roles interpret their meaning.

<a id="固定任务准入"></a>

## Fixed task admission

Peer scopes correlate delivery and cancellation independently of AgentTask.list. The fixed-task adapter validates scoped envelopes and preserves requester, session and causal identity. AgentPeerOutput checks the transport session against the message scope before dispatch. Each operation asks AgentManager to validate the complete scope and participant in one actor turn. A Writer message is delivered through its scoped peer publication.

## Native inputs and internal messages

Camera frames, typed Speech results and UI/container observations reach their owning roles directly. This directory owns derived semantic messages and role-originated coordination, not a universal external-media Signal format. Perception and cognition use the same Agent communication boundary; neither denotes a new module or container. AgentPeerTransport binds peer endpoints, and AgentPeerOutputPort sends through Gateway. The [local execution port](../Execution/README.md) carries Actions calls and execution feedback in process. The cross-module view is maintained in the [overall input and Signal design](../../../README.md#native-input-and-internal-signals).

A sender uses the root send Action. The recipient admits new work, amendments and cancellation. Writer uses send for questions and verified reports. Its next empty tool turn after a question yields until a follow-up arrives. The successful retirement signal closes tracking without a second announcement.

AgentTaskEvent carries identity, sequence, kind and optional diagnostics. A message event delivers explicit text. Terminal events are completed, cancelled or failed. Terminal events retire execution tracking. Assistant does not project a separate Writer state machine into the model prompt.

Compiled v9 configuration remains readable for programmatic callers. Its directed requests resolve the receiver by protocol. Bundled Agent.json uses v15 and compiles to v11 with explicit endpoint names.
