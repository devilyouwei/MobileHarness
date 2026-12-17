# Memory and conversation history

Memory owns history mutations and title generation. ApplicationControl sends interpreted History commands to its authenticated Gateway endpoint. Actions provides storage-backed read and mutation services.

[Input](Input/) validates history requests. [Output](Output/) dispatches Tools and consumes correlated results. [Workflow](Workflow/) sequences history mutations and runs independent title inference in [ConversationTitleGenerator](Workflow/ConversationTitleGenerator.swift).

ApplicationControl owns full reads and their typed replies. After a manual mutation completes, the history page requests a fresh snapshot from ApplicationControl.

```mermaid
flowchart LR
    UI["ApplicationControl"] -->|history.intent.v1 via Gateway| Memory["Validate input and choose history tool"]
    Memory --> Shell["Direct Actions execution"]
    Shell --> Store["History service and repository"]
    Store --> Result["Typed result or failure"]
    Result --> Memory
    Memory -->|Mutation receipt| UI
```

For an automatic title, the generator samples up to 32 turns across the conversation and sends a separate chat request. It accepts a single nonempty line of at most 80 characters. A timeout cancels and joins the request. The title generator never executes tools returned by the model.

MemoryHistoryWorkflow derives permissions and requests from `History`, the short Swift name for `System.History`. Each pending step tracks the ID of the generated request until the bound Node call returns. Memory declares the internal Tools used by history transactions. Title generation receives only its title prompt and the session content in an independent Chat request. Memory sends each Tool through the bound Actions execution adapter and consumes the result in the originating workflow. History transactions advance in request and call-ID order. Fixed tasks arrive on `agent.task.v1` and publish their results on `agent.task.events.v1`.

## Execution ownership and lifecycle

MemoryContainer retains the execution session. The session records delivery errors on its own actor and joins pending task cleanup.

Memory admits an authenticated history command, runs its bounded transaction and replies to ApplicationControl when the mutation has settled. ActionsContainer supplies the mutation and query services.

## Private context

Memory keeps fixed-request correlation in the shared context ledger and stores pending request IDs in its private state. The history Action owns reflected business State. Agent start initializes or restores the private repository.

History clear registration and invocation share one InternalTool declaration with optional requestID. Single-row requests carry request_N; the global form omits the parameter. Parameter validation remains strict and the result is handled internally without model generation.

ConversationTitleGenerator loads title templates from [Resources/Memory.bundle](Resources/Memory.bundle/) through AgentPrompts. The same package contains the role configuration and public descriptions. Template content, language selection and failure propagation retain their existing contracts.
