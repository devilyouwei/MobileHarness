# Output — Calls, causal envelopes and feedback

OutputEnvelope carries cognitive output and causal identity. AgentOutputMailbox retains bounded pending output while the caller arranges delivery and interprets its result.

## Ownership and interfaces

AgentCore.Output owns cognitive calls, causal envelopes, Agent-facing outcomes, a bounded mailbox and passive failure snapshots. Neutral execution identities, leases, permits and snapshots belong to FunctionContracts. This directory has no Gateway/Actions implementation, device or UI dependency.

```mermaid
flowchart LR
    Role["Role / authorized adapter"] --> Output["AgentCore.Output"]
    Output --> Contracts["FunctionContracts"]
    Role -->|local calls| Engine["Actions execution interface"]
    Engine -->|correlated outcomes| Role
    Role -->|peer messages| Gateway["Gateway public ports"]
```

## Files

| File | Responsibility |
| --- | --- |
| [AgentOutput.swift](AgentOutput.swift) | OutputKind, ActionCall, NodeInvocation, unified output, bounded failure diagnostic and round acknowledgment. |
| [OutputEnvelope.swift](OutputEnvelope.swift) | Producer, processing and round identity, optional direct Tool model request provenance, private execution resources and ExecutionOwner's AgentID adapter. |
| [AgentOutputMailbox.swift](AgentOutputMailbox.swift) | Shared-capacity discrete output and explicit latest-state replacement. |
| [ActionResult.swift](ActionResult.swift) | Cognitive completion, causal evidence, Action feedback including missingDependency, and activity events. |
| [ToolResult.swift](ToolResult.swift) | Native Tool value, failure code and reasoning-continuation evidence. |
| [ActionReport.swift](ActionReport.swift) | Bounded multi-step reports preserving partial effects. |
| [OutputFailureState.swift](OutputFailureState.swift) | Passive cognitive failure records and snapshots. |

```mermaid
flowchart LR
    Calls["Action / Tool / communication / control"] --> Envelope
    Context["ProcessingContext + explicit authorization"] --> Envelope
    Envelope --> Mailbox
    Results["Action / Tool / round"] --> Evidence["Reports and passive snapshots"]
```

## Calls and causality

Model XML ActionCall values retain the ResolvedAction validated against the installation bound to the request. Native role-generated calls retain their separate internal authorization path. Both carry correlation in the enclosing OutputEnvelope.

ActionCall retains the original FunctionRequest and exposes a text projection for token inspection. Scheduling uses the manifest resolution when present and otherwise preserves the generated request and its scalar types. The nodeRequest case carries a NodeInvocation with a call ID and the original FunctionRequest. The encoded OutputKind retains its toolCall wire value. Generated requests preserve their canonical member and native scalar arguments. Rejected calls cannot execute. OutputKind contains only the supported communication, scheduling, Action, Tool and control kinds. Round start, actionsSubmitted, normal finish and abort map to control. The submission marker lets Shell settlement start while Assistant is still collecting Tool responses. An abort identifies the round and can carry a delivery failure. The execution owner returns one roundFinished receipt after cleanup. Rejected calls retain their Action/Tool kind for permission checks.

OutputEnvelope retains input/session/task/turn, root/parent/hops, round/call and sequence. The actual incarnation/execution owner comes from trusted binding. Agent Action scheduling requires the live Assistant generation round. Tool correlation may use the round, task or input scope. ExecutionCausality links the local request and root identity to the turn, sequence and optional task. A Tool outside a round can start from a fresh processing context and return independently to its caller. An `ActionControl` uses the target's execution ID and its own control ID and sequence. It has no model-round scheduling scope. Private resourceBindings and attachments remain outside model arguments; bindingResources preserves provenance and scheduling identity. ExecutionOwner is a neutral operation handle with an AgentID adapter. Its initializer always creates a new operation. The registered mapping supplies the original handle to feedback and task execution.

## Completion and failure

ExecutionReceipt carries local delivery metadata alongside the persisted payload. isShellProgress marks immediate evidence for live effects. roundActions carries the ordered projection with the final boundary. These fields are excluded from encoded feedback.

Assistant consumes `action.execution.event.v1` for lifecycle events, `action.result.v1` for projected Action terminals and `action.control.result.v1` for command receipts. Actions delivers each terminal directly to the original role on `action.call.result.v1` or `tool.call.result.v1` before this local projection. Its execution session records native Tool results locally. `tool.result.v1` is the local role feedback contract for consumers that opt into Tool observation. Independently correlated events cover Action, model round and interruption-scope start and terminal. Action start includes the execution ID and effective control capabilities. State changes and control receipts are addressed feedback tied to the execution ID. Action terminal retains the execution result. The other terminals carry reason and cleanup confirmation. A model Tool result is projected to `ToolResult` for the original round and model history. Roles accepting `ActionResult` receive per-call results independently of lifecycle subscription. Both use ExecutionReceipt with one actionFinished terminal representation. Its causality carries the original invocation identity independently of Signal metadata. Direct Agent requests return `AgentRequestReply`. Publish confirms bounded admission. Completion values are owned by the caller’s projection.

AgentActionReport permits at most 256 entries, paths up to 128 bytes, codes of 1–64 bytes and at most 16 detail keys per entry (keys up to 64 bytes, values up to 512). Partial success, failure, timeout and cancellation remain distinct. Explicit values, including an empty string, are business output. Reports/completed/activity handles are completion evidence; real failures may permit continuation, pure cancellation does not. Tool results without completion retain value semantics; Action results normalize missing completion to completed.

AgentFailureDiagnostic bounds code to 64 bytes and detail to 2,048 characters. Passive observations neither trigger inference nor acknowledge delivery. Neutral execution snapshots retain identity, address, phase, completion and bounded failure evidence, without media attachments.

## Mailbox and completion

The mailbox has one shared capacity. Discrete entries cannot be replaced. An explicit same-key latest state may replace a pending state and returns the displaced item; a new key at capacity fails. Terminal closure retains admitted discrete work and can replace pending state. Roles own replacement keys and displaced-call settlement.


ActionResult/ToolResult retain the immutable ActionInvocationSnapshot captured before dispatch. Function identity and original scalar arguments survive success and failure, including empty values and absent optional keys. Inputs are limited to 4 MiB; snapshots above 128 KiB are archived before effects and stored as references. Live memory retains original arguments; replay resolves immutable evidence through Storage. Legacy results with no invocation remain unknown. AgentExecutionPort.call has the caller as its sole cognitive consumer and does not enter the inbox. For ordinary execute submissions the declared feedback policy determines whether a paired ToolResult returns to the role.
