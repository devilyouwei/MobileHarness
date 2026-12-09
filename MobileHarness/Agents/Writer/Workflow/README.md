# Writer workflow

WriterWorkflow drives library and workspace requests for one delegation. Writer starts new work after obtaining execution authority for an accepted root request. Writer launches its owned worker outside the admission request chain. While a question is pending, a newly authenticated instance of the same requester in the same session may answer or cancel, including after a missed Ask. An explicit question reference must match the pending interaction. Writer selects the tools for the current scope and records control requests separately from streamed file-content requests.

Writer mounts its editing backend for library operations and the backend's Files child for workspace editing. [WriterEditingBackend](WriterEditingBackend.swift) selects `editor` (Editor and Editor.Files, the default) or `vim` (Vim and Vim.Files) when the WriterAgent is constructed; the runtime reads `MH_WRITER_EDITING_BACKEND`. The backend fixes the tool projection, internal lifecycle tools and streaming port for that Writer instance, and the workspace history scope gains a `#vim` suffix so histories never mix backends. The current grant and workflow phase determine the native tool set. The system message includes their workflow instructions. Each control request supplies native function definitions through `ChatRequest.tools` and correlates results by call ID. Separate file-content requests omit tools.

Writer selects Actions-provided Tool contexts by querying the backend's subtree and ordering the selected definitions by canonical path, assigns provider names and dispatches authorized scalar arguments. File read ranges accept integers or their string representations. Actions validates ranges and paths.

| File | Responsibility |
| --- | --- |
| [WriterWorkflow.swift](WriterWorkflow.swift) | Native tool control loop, request recording, model history and round settlement. |
| [WriterContentGeneration.swift](WriterContentGeneration.swift) | Separate source-only model requests, streaming, edit retries and commit cleanup. |
| [WriterTools.swift](WriterTools.swift) | Bound tool and edit ports. |
| [WriterToolOutcome.swift](WriterToolOutcome.swift) | Typed tool outcomes, the question-needs-input error and the tool-name groups used by the control loop. |
| [WriterWorkspaceContext.swift](WriterWorkspaceContext.swift) | The workspace a delegation is editing and its backend-scoped history domain. |
| [WriterFailures.swift](WriterFailures.swift) | Writer failure kinds, cleanup failure and repairable tool failure. |
| [WriterLocalTools.swift](WriterLocalTools.swift) | Writer's local `ask`, `finish`, `enter` and `create` declarations, plus `generateInsert` for the Vim backend. |
| [WriterEditingBackend.swift](WriterEditingBackend.swift) | The Editor or Vim backend: subtree, exposed root Actions and internal Actions. |
| [WriterControlDomain.swift](WriterControlDomain.swift) | Library and workspace tool selection, aliases and provider request adaptation. |
| [WriterRecovery.swift](WriterRecovery.swift) | Recovery of unfinished work. |

[WriterTaskExecution.swift](WriterTaskExecution.swift) advances admitted tasks and manages cancellation and background execution. [WriterWorkspaceOperations.swift](WriterWorkspaceOperations.swift) handles library selection, editing and finalization. [WriterHistory.swift](WriterHistory.swift) records model requests and restores eligible history. [WriterDiagnostics.swift](WriterDiagnostics.swift) records the latest failed model request.

## Vim backend

With the Vim backend, editing tools are Vim's keys, ex, insert, buffer, window and tab Actions and all Vim.Files Actions, with the usual aliases (`list`, `search`, `move`, `remove`, `removeTree`, `render`, `rename`, `savepoint`, `diff`, `restore`). `generateInsert(reference, entry, instruction)` calls the internal `Vim.beginInsert`, describes the cursor position with the text before and after it and the replaced selection, and returns a `.write` outcome. The existing content generation then streams source through VimService's `ArtifactStreaming` bridge into insertText, finishInsert and cancelInsert, with the same retry and cleanup as Editor edits.

`WriterTools.context` samples the current Vim context through the internal `Vim.inspect` Action before every control request in the editing domain. The observation is appended to that request only, after history compaction, and is never stored, so each request carries exactly one current source view. A failed sample is reported in place of the view. The Editor backend leaves the port unset.

For image-capable models, a render snapshot passes through shared Chat image preparation before it becomes a visual tool outcome. A preparation error follows the tool failure path.

Recovered native Tool evidence retains its call/result pairing. When a Tool is unavailable in the current domain, Writer summarizes earlier execution as assistant history.
