# Local Actions execution

The [Agents development guide](../../AGENTS.md) defines the role boundaries. A role receives an `AgentExecutionPort` bound to its live incarnation. The port accepts Action calls, native Tool calls and execution controls. The [output router](../AgentOutputRouter.swift) retains producer identity, frozen round contracts, cancellation and settlement across those calls. [Communication](../Communication/README.md) owns peer messages.

| Interface | Responsibility |
| --- | --- |
| [AgentExecutionPort](AgentExecutionPort.swift) | Submits local role outputs. Typed Tool calls return a `ToolResult`; returning UI calls can also retain the role continuation. |
| [ActionDispatcher](ActionDispatcher.swift) and [ToolDispatcher](ToolDispatcher.swift) | Use the Actions execution engine for scheduling, resource admission, completion and cancellation. |
| [ExecutionRouter](ExecutionRouter.swift) and [ExecutionProjections](ExecutionProjections.swift) | Classify outputs, validate frozen schemas and project between Agents and Actions contracts. |
| [AgentExecutionFeedbackDelivery](AgentExecutionFeedbackDelivery.swift) | Delivers Action start, control and terminal results, Tool results and activity callbacks to the original role incarnation in process. Validates the original owner, session, result and deadline before calling receiveExecution with a typed ExecutionReceipt. Each role declares supported execution contracts separately from its ordinary input kinds. Signal traces contain peer delivery only. |

AgentOutputRouter owns the direct result receiver and closes it after joining execution cleanup. Closing the peer transport alone leaves direct result delivery available. The Actions engine owns effects and cleanup. A settled local result carries its original owner and causal context. A retired incarnation closes its delivery route; retryable backpressure on Action feedback remains visible to the Actions result ledger. Direct Tool callers receive their own failure or result from the execution port.

An Agent can use `bindExecution(for:)` with its registered instance and issue a call using a local `ProcessingContext`. Roles that also communicate use `bindOutput(for:)` to obtain both ports. Production assembly injects the engine owned by `ActionsContainer`. A scheduled Action first receives admission, then the engine delivers the requested terminal feedback to its owner. A native Tool returns its completion to the caller or the role’s bound execution receiver according to the call mode. A control names a running execution and returns a receipt through the role’s execution receiver when the engine supplies one. The role chooses how to continue.
