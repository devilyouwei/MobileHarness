# Memory and conversation history

Memory consumes history requests and runs deterministic transactions through authorized History tools. Its container owns the role endpoint, subscriptions and cancellation. The repository and execution services remain behind the tools.

A full read carries a request-specific result port bound to the caller, session and input. Up to four reads can run at once. Closing a page or stopping the role cancels and joins its reads. A mutation refreshes the visible records from the committed result.

```mermaid
flowchart LR
    UI["History request"] --> Memory["Validate input and choose history tool"]
    Memory --> Shell["Gateway to Actions Shell"]
    Shell --> Store["History service and repository"]
    Store --> Result["Typed result or failure"]
    Result --> Memory
    Memory --> View["Refresh list or detail"]
```

For an automatic title, the generator samples up to 32 turns across the conversation and sends a separate chat request. It accepts a single nonempty line of at most 80 characters. A timeout cancels and joins the request. The title generator never executes tools returned by the model.

Memory declares the internal Tools used by history transactions. Title generation receives only its title prompt and the session content in an independent Chat request. Memory sends each Tool on `tool.call.v1` and consumes its `tool.call.result.v1` on the originating endpoint. History transactions advance in request and call-ID order. Fixed tasks arrive on `agent.task.v1` and publish their results on `agent.task.events.v1`.

## Execution ownership and lifecycle

Memory uses neutral ActionRequestSlot<HistoryInput, HistoryReply> for private full-read requests. Agents validates role/Task authority; Actions validates typed business input and current session. The history interaction facade and actual title/query/mutation services belong to ActionsContainer.

## Passive container state

stateSnapshot projects local installation/closure, Agent lifecycle/queue counters and initialized committed task/Skill fields without message content. residentContext() reads the repository’s last committed memory only; context fields are unknown before initialization. Agent start owns initialization/restoration and its failures. The root catalog binds independent readers without sampling roles or maintaining another mutable role-state registry.

History clear registration and invocation share one InternalTool declaration with optional requestID. Single-row requests carry request_N; the global form omits the parameter. Parameter validation remains strict and the result is handled internally without model generation.

ConversationTitleGenerator owns the Memory title-template accessor alongside title inference. Shared AgentPrompts provides locale-aware loading/rendering without embedding the Memory resource path. Template content, language selection and failure propagation retain their existing contracts.
