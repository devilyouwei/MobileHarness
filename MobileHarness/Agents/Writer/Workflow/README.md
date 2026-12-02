# Writer workflow

WriterWorkflow drives library and workspace requests for one delegation. It selects the tools for the current scope and records control requests separately from streamed file-content requests.

Writer’s library and editing control domains load their ToolCall Skills and dependencies. The system message includes their workflow instructions. Each control request supplies native function definitions through `ChatRequest.tools` and correlates results by call ID. Separate file-content requests omit tools.

WriterTools opts the registered workspace read tool into Responses compatibility for integer `line`, `offset` and `limit` values. The adapter emits those values as decimal strings for the existing host tool interface. Actions owns range and path validation. See the [Responses adapter](../../../ModelKit/Language/LLM/OpenAI/README.md).

| File | Responsibility |
| --- | --- |
| [WriterWorkflow.swift](WriterWorkflow.swift) | Task workflow and content instructions. |
| [WriterTools.swift](WriterTools.swift) | Native tool definitions and execution. |
| [WriterRecovery.swift](WriterRecovery.swift) | Recovery of unfinished work. |

[WriterTaskExecution.swift](WriterTaskExecution.swift) advances admitted tasks and manages cancellation and background execution. [WriterWorkspaceOperations.swift](WriterWorkspaceOperations.swift) handles library selection, editing and finalization. [WriterRequestHistory.swift](WriterRequestHistory.swift) records model requests and restores eligible history. [WriterFailureRecording.swift](WriterFailureRecording.swift) records the latest failed model request.
