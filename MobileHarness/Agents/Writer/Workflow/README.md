# Writer workflow

WriterWorkflow drives library and workspace requests for one delegation. Writer starts new work after obtaining execution authority for an accepted root request. Writer launches its owned worker outside the admission request chain. While a question is pending, a newly authenticated instance of the same requester in the same session may answer or cancel, including after a missed Ask. An explicit question reference must match the pending interaction. Writer selects the tools for the current scope and records control requests separately from streamed file-content requests.

Writer mounts Artifacts for library operations and Artifacts.Files for workspace editing. The current grant and workflow phase determine the native tool set. The system message includes their workflow instructions. Each control request supplies native function definitions through `ChatRequest.tools` and correlates results by call ID. Separate file-content requests omit tools.

The Artifacts tool projection opts the workspace read tool into Responses compatibility for integer `line`, `offset` and `limit` values. The adapter emits those values as decimal strings for the host tool interface. Actions owns range and path validation. See the [Responses adapter](../../../ModelKit/Language/LLM/OpenAI/README.md).

| File | Responsibility |
| --- | --- |
| [WriterWorkflow.swift](WriterWorkflow.swift) | Native tool control loop, request recording, model history and round settlement. |
| [WriterContentGeneration.swift](WriterContentGeneration.swift) | Separate source-only model requests, streaming, edit retries and commit cleanup. |
| [WriterTools.swift](WriterTools.swift) | Bound tool and edit ports and their typed outcomes. |
| [WriterLocalTools.swift](WriterLocalTools.swift) | Writer's local `ask`, `finish`, `enter` and `create` declarations. |
| [WriterArtifactTools.swift](WriterArtifactTools.swift) | Library and workspace projection of installed Artifacts Actions to native tool schemas. |
| [WriterRecovery.swift](WriterRecovery.swift) | Recovery of unfinished work. |

[WriterTaskExecution.swift](WriterTaskExecution.swift) advances admitted tasks and manages cancellation and background execution. [WriterWorkspaceOperations.swift](WriterWorkspaceOperations.swift) handles library selection, editing and finalization. [WriterRequestHistory.swift](WriterRequestHistory.swift) records model requests and restores eligible history. [WriterFailureRecording.swift](WriterFailureRecording.swift) records the latest failed model request.
