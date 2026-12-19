# Writer delegation and workspace editing

Writer accepts authenticated delegations, owns their execution records and drives a private chat loop. Actions owns the workspace State: the catalog page, the workspaces open for Writer's editor, the one it has selected and render evidence. Writer samples it before every request. Each new delegation starts in the workspace-entry layer, where it can search, open, create, close or delete workspaces. Opening or creating a workspace binds this delegation to it. The selected workspace enters the ready layer. A successful update binds editing to that workspace for this execution. Editing excludes update. New requester input opens a temporary registration step for the unrecorded messages, then Writer resumes the same editing session. Other open workspaces keep their own editing sessions and windows.

[Resources/Writer.bundle](Resources/Writer.bundle/) owns the role configuration, public descriptions, content generation and recovery prompts. The Actions Nodes own tool translations. Assistant discovers website, browser app, game, drawing, diagram and document work through Writer’s localized public description. Writer’s private identity describes how it implements those deliverables within its workspace.

```mermaid
flowchart TB
    Request["Admit delegation"] --> Library["Entry layer: search, open or create"]
    Library --> Ready["Selected workspace"]
    Library --> ReportOnly["Report management outcome and return"]
    Ready --> ReportOnly
    Ready -->|update succeeds| Control["Editing layer control request"]
    Control --> Edit["Open validated edit stream"]
    Edit --> Content["Generate raw source without tools"]
    Content --> File["Checkpoint and complete file"]
    File --> Control
    Control --> Ask["Send question and yield for follow-up"]
    Ask -->|Reply| Amendment["Register new inputs once"]
    Control -->|New instructions| Amendment
    Amendment --> Control
    Control --> Finish["Save or publish explicitly and send the report"]
    Finish --> End["Persist terminal outcome"]
    End --> Report["Retire execution grant"]
```

[Input](Input/README.md) checks the caller and admits messages. [Workflow](Workflow/README.md) owns layer selection, request recording, recovery and completion. [Output](Output/README.md) sends authorized tools, previews, progress and task reports. Private role context projects current facts.

<a id="作品库与工作区分域"></a>

<a id="创作执行流程"></a>

## Requests and editing

Writer receives the same installed CapabilityTree as Assistant. It projects the fixed Tool allowlist from that directory. Workspace and screenshot reads use typed Editor and Web Nodes with installation lifetime checks. The editor identity still scopes workspace data.

Writer sends a stable policy, rolling conversation and one current System message for each control request. All layers share the policy. The last message includes the active layer, applicable guidance, live State, host notices and, during editing, active requirements from AgentTask.list. [Control flow and history](Workflow/README.md#layers) describes eviction, recovery and tool pairing.

Each dispatched model request gets its own history entry. A content request receives the validated file selection and emits source into a backpressured stream. Preview can display a safe checkpoint while writing continues. A completed file returns control to the parent request. Recoverable failures use a bounded retry path. An uncertain commit or failed cleanup remains visible to the caller.

## Delegation and scene lifecycle

Writer grants execution authority to accepted new work and returns an acceptance receipt on the addressed send. Follow-ups return the original delegation reference. Accepted work continues if its requester stops. Writer publishes explicit model messages and a terminal execution event on its task channel. Orderly stop can publish an interruption while its endpoint is live. A missing subscriber or a lost event has no effect on execution.

A sender uses the root send Action. The recipient admits new work, amendments and cancellation. Writer uses send for questions and verified reports. After a question it yields for a follow-up with WAIT during management or declaration, or with a tool-free turn during editing. The successful retirement signal closes tracking without a second announcement.

## Bounded recovery

Writer progress uses the delegation's prompt language. New request phases are recorded in English. The history adapter recognizes legacy phase labels when rebuilding control context and localizes the visible phase and tool summary for the application language when loading a record. Error stages and evidence remain in English for new records.

WriterRecovery permits at most three attempts for a model request, with cancellable backoff of 500 ms and 1,000 ms. Transient transport/HTTP and recoverable response failures retry; authentication/configuration, TLS, cancellation, storage and cleanup failures do not blindly retry. Natural terminal responses enter the shared publication check; missing publication prerequisites receive runtime correction; failed tools and invalid batches have a bounded correction episode. Repeated successful calls, compared without their fresh `reference` and `treeRevision`, receive advisory context after 3, 5 and 8 repetitions. There is no total creative-step budget, but editing rounds must make progress: after 6 and 12 consecutive rounds that reach no editing state (selected workspace, content and render evidence) not already seen in the delegation, Writer adds an advisory, so switching back and forth between workspaces counts as no progress, and after 20 the delegation fails with `writer.stalled`, keeping the draft unpublished.

Failed content generation joins abort before a fresh stream starts; no prefix is appended twice. Uncertain commit and abort failure stop without replay, preserving original and cleanup causes. Every actual attempt and paired tool outcome remains in SQLite. WriterRecoveryFailure retains phase, attempt count and last classified cause. Writer presents detailed recovery progress and sends one concise exception notice per delegation. Assistant never redelegates to implement retries.

Control retries append a structured runtime failure observation with category/code/stage/details, attempt, known effects and recovery guidance to the next request; successful retry carries that observation into subsequent steps. Unsuccessful control responses execute no workspace effects. Content retries add the actual cause only after abort/cleanup succeeds; uncertain commits and cleanup failures remain terminal. Tool failures retain original call/result pairing and structured diagnosis. Native argument payloads have no per-call byte ceiling and are excluded from the text-selection budget; provider token constraints remain explicit.

Resume reconstructs delegation-local user/reply and settled native call/result groups from the bounded recent business request window, retaining the last failed-request diagnosis. It does not depend on deletable debug prompt snapshots. Old system instructions are rebuilt; old read/stream/savepoint identities require fresh reads. Selection retains complete native groups under existing message/text budgets; complete historical evidence remains in SQLite.

The first user input and subsequent revisions retain their order in the bounded history. AgentTask.list uses the Writer type domain across execution sessions and supplies only the authenticated Writer’s active requirements during editing. The editing guide treats receipts, procedural directions and screenshots as evidence or guidance. Only the requester can supply new requirements. Workspace and Vim State are read per request.

Complete tool observations are checkpointed before model projection. Only model-visible oversized results are reduced to explicit UTF-8-safe head/tail excerpts under the existing text budget, with a notice that complete evidence is recorded and omitted content can be paged. This does not alter actual files/results or turn an executed operation into failure.

## Raw source and bounded correction

Code-format content streams (HTML/CSS/JS/JSON/SVG) validate the initial prefix across deltas. An outer Markdown code fence fails with writer.content.markdownWrapper before commit; abort joins, a fresh stream is allocated, and the existing bounded retry includes explicit raw-source feedback. Markdown and text keep legitimate fences. This checks source packaging, not language validity; WebKit render remains the execution check.

Workspace commands carry the resolved or generated request through the same bound Node client. Each workspace tool has its own parameter schema projected from the registered function. Writer projects AgentTask, send and Workspace under stable aliases. Preview and publication use distinct editor operations. Character ranges are decimal offsets inside a fresh read reference. Omitting offsets replaces that read range. A positive read count selects the requested number of lines or characters. Edit instructions and related reads pass through to the content request without Writer-specific length or item quotas. Pre-dispatch invalidParameters becomes a repairable WriterToolFailure with validationCode and executed=false; undeclared fields are rejected rather than ignored. Writer calls Actions directly for available artifact operations. Instructions require the smallest goal-complete artifact and finish after successful checks, without unsolicited cosmetic rewriting.

WriterContainer connects the records view to the installed WriterAgent. Each visible refresh samples Editor.openWorkspaces and checks the selection against the delegation binding. The snapshot holds live activity and open workspaces only.

Writer history is request-scoped. The inbox reads incoming Writer messages and links to catalog operations for their execution. A selected workspace shows only the requests between a committed task declaration and settlement. An open or create alone leaves its conversation empty. Workspace files remain owned by Storage Files and WorkspaceStore.

## Model request recording

Request admission checks durable requestStatus before creating an entry message. Requested communications are accepted without a preallocated workspace; terminal duplicates are ignored, while storage failures propagate instead of being treated as an absent request. beginRequest/workspace/requests/completeRequest describe Writer-owned state; the wire delegateID remains a communication correlation, not an externally assigned workspace identity.

Writer history uses the shared full recorder; screenshot files are not separately published merely for logs. Records detail reads Base64 from request logs. Its clear operation delegates to StorageChat: one request_N or the shared entire log library; task, workspace, replies and execution records remain. Late updates cannot recreate cleared logs.

## Native tool ownership

[WriterToolProjection](Workflow/WriterToolProjection.swift) selects installed Action definitions for each layer. The model uses stable aliases. The authenticated [execution port](../Support/Execution/README.md) dispatches the original invocation. History records the canonical Action path with the provider call ID. Writer supplies one short-lived [provider](Workflow/Delegation/WriterDelegationState.swift) for the authorized assignment. There are no private tool declarations or coverage exceptions.

[AgentTask](../../Actions/Tree/AgentTask/README.md) owns update, finish, cancel, recovery and task persistence. Writer checks delegation eligibility before Tool dispatch and advances registration after a successful return. After cancel, the loop settles its tools and retires the execution with cancelled status. Root send uses a requester-scoped port. Explicit saveWorkspace and publishWorkspace operations require the selected editor. Publication verifies current render evidence.

Task admission authenticates the original requester rather than an Assistant/Writer sender pair. Follow-up and cancellation must match the original sender and task association; the live role additionally verifies session ownership. Admission failures return on the original send. Progress and terminal reports are published once for the requester. Assistant is the current user-facing caller, not protocol-level authority.
