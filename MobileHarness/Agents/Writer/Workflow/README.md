# Writer workflow

WriterWorkflow drives library and workspace requests for one delegation. Writer starts new work after obtaining execution authority for an accepted root request. Writer launches its owned worker outside the admission request chain. While a question is pending, a newly authenticated instance of the same requester in the same session may answer or cancel, including after a missed Ask. An explicit question reference must match the pending interaction. Writer selects the tools for the current scope and records control requests separately from streamed file-content requests.

Writer mounts Editor for library operations and Editor.Files for workspace editing. The current grant and workflow phase determine the native tool set. The system message includes their workflow instructions. Each control request supplies native function definitions through `ChatRequest.tools` and correlates results by call ID. Separate file-content requests omit tools.

Writer selects Actions-provided Tool contexts by querying the Editor subtree and ordering the selected definitions by canonical path, assigns provider names and dispatches authorized scalar arguments. File read ranges accept integers or their string representations. Actions validates ranges and paths.

| File | Responsibility |
| --- | --- |
| [WriterWorkflow.swift](WriterWorkflow.swift) | Native tool control loop, request recording, model history and round settlement. |
| [WriterContentGeneration.swift](WriterContentGeneration.swift) | Separate source-only model requests, streaming, edit retries and commit cleanup. |
| [WriterTools.swift](WriterTools.swift) | Bound tool and edit ports and their typed outcomes. |
| [WriterLocalTools.swift](WriterLocalTools.swift) | Writer's local `ask`, `finish`, `enter` and `create` declarations. |
| [WriterArtifactTools.swift](WriterArtifactTools.swift) | Library and workspace tool selection, aliases and provider request adaptation. |
| [WriterRecovery.swift](WriterRecovery.swift) | Recovery of unfinished work. |

[WriterTaskExecution.swift](WriterTaskExecution.swift) advances admitted tasks and manages cancellation and background execution. [WriterWorkspaceOperations.swift](WriterWorkspaceOperations.swift) handles library selection, editing and finalization. [WriterRequestHistory.swift](WriterRequestHistory.swift) records model requests and restores eligible history. [WriterFailureRecording.swift](WriterFailureRecording.swift) records the latest failed model request.

For image-capable models, a render snapshot passes through shared Chat image preparation before it becomes a visual tool outcome. A preparation error follows the tool failure path.

Recovered native Tool evidence retains its call/result pairing. When a Tool is unavailable in the current domain, Writer summarizes earlier execution as assistant history.
