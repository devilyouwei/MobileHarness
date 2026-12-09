# Writer delegation and workspace editing

Writer accepts authenticated delegations, owns their execution records and drives a private chat loop. The library scope exposes search, creation, entry and read-only presentation. Selecting a workspace binds its identity to the delegation and changes the tool catalog for subsequent requests.

[Resources/Writer.bundle](Resources/Writer.bundle/) owns the role configuration, public descriptions, content and recovery prompts, and local tool translations.

```mermaid
flowchart TB
    Request["Admit delegation"] --> Library["Search or select workspace"]
    Library --> Control["Run workspace control request"]
    Control --> Edit["Open validated edit stream"]
    Edit --> Content["Generate raw source without tools"]
    Content --> File["Checkpoint and complete file"]
    File --> Control
    Control --> Ask["Persist question and wait for matching input"]
    Ask --> Control
    Control --> Finish["Render and validate publication"]
    Finish --> End["Persist terminal outcome"]
    End --> Report["Publish task event and retire permission"]
```

[Input](Input/README.md) checks the caller and admits messages. [Workflow](Workflow/README.md) owns library and workspace scopes, request recording, recovery and completion. [Output](Output/README.md) sends authorized tools, previews, progress and task reports. private role context projects current facts.

<a id="作品库与工作区分域"></a>

<a id="创作执行流程"></a>

## Requests and editing

Each dispatched model request gets its own history entry. A content request receives the validated file selection and emits source into a backpressured stream. Preview can display a safe checkpoint while writing continues. A completed file returns control to the parent request. Recoverable failures use a bounded retry path. An uncertain commit or failed cleanup remains visible to the caller.

<a id="委托与主动事件"></a>

<a id="窗口命名操作副标题与场景"></a>

## Delegation and scene lifecycle

Writer grants execution authority to accepted new work and returns an acceptance receipt on the addressed send. Follow-ups return the original delegation reference. Accepted work continues if its requester stops. Writer publishes start, milestones and terminal outcomes once on its task event channel. Orderly stop can publish an interruption while its endpoint is live. A missing subscriber or a lost event has no effect on execution.

Asking a question persists the waiting state and releases the editor. Writer sends the question to Assistant and keeps the task pending after an acknowledgment, timeout or delivery error. A new message from the authenticated requester in the same session can answer or cancel. Writer rejects an independent assignment while the current one is pending. An explicitly referenced answer must match the open question. Closing or minimizing a window changes presentation. A root suspension or explicit cancellation revokes the stream and joins model, preview and editor cleanup. Terminal state is committed before the role publishes its event. A failed publication is recorded separately and never replays the edit.

## Bounded recovery

Writer progress uses the delegation's prompt language. New request phases are recorded in English. The history adapter recognizes legacy phase labels when rebuilding control context and localizes the visible phase and tool summary for the application language when loading a record. Error stages and evidence remain in English for new records.

WriterRecovery permits at most three attempts for a model request, with cancellable backoff of 500 ms and 1,000 ms. Transient transport/HTTP and recoverable response failures retry; authentication/configuration, TLS, cancellation, storage and cleanup failures do not blindly retry. Natural terminal responses enter the shared publication check; missing publication prerequisites receive runtime correction; failed tools and invalid batches have a bounded correction episode. Repeated successful calls receive advisory context after 3, 5 and 8 repetitions without imposing a total creative-step budget.

Failed content generation joins abort before a fresh stream starts; no prefix is appended twice. Uncertain commit and abort failure stop without replay, preserving original and cleanup causes. Every actual attempt and paired tool outcome remains in SQLite. WriterRecoveryFailure retains phase, attempt count and last classified cause. Writer presents detailed recovery progress and sends one concise exception notice per delegation. Assistant never redelegates to implement retries.

Control retries append a structured runtime failure observation with category/code/stage/details, attempt, known effects and recovery guidance to the next request; successful retry carries that observation into subsequent steps. Unsuccessful control responses execute no workspace effects. Content retries add the actual cause only after abort/cleanup succeeds; uncertain commits and cleanup failures remain terminal. Tool failures retain original call/result pairing and structured diagnosis. Native argument payloads have no per-call byte ceiling and are excluded from the text-selection budget; provider token constraints remain explicit.

Resume reconstructs delegation-local user/reply and settled native call/result groups from the bounded recent business request window, retaining the last failed-request diagnosis. It does not depend on deletable debug prompt snapshots. Old system instructions are rebuilt; old read/stream/savepoint identities require fresh reads. Selection retains complete native groups under existing message/text budgets; complete historical evidence remains in SQLite.

Accepted user revisions also update the pinned current goal before context selection, so removing an older group cannot silently lose an accepted requirement.

Complete tool observations are checkpointed before model projection. Only model-visible oversized results are reduced to explicit UTF-8-safe head/tail excerpts under the existing text budget, with a notice that complete evidence is recorded and omitted content can be paged. This does not alter actual files/results or turn an executed operation into failure.

## Raw source and bounded correction

Code-format content streams (HTML/CSS/JS/JSON/SVG) validate the initial prefix across deltas. An outer Markdown code fence fails with writer.content.markdownWrapper before commit; abort joins, a fresh stream is allocated, and the existing bounded retry includes explicit raw-source feedback. Markdown and text keep legitimate fences. This checks source packaging, not language validity; WebKit render remains the execution check.

Each workspace tool has its own parameter schema projected from the registered function. The Writer runtime exposes its own control tools and authorizes internal preview and publication separately. Character ranges are decimal offsets inside a fresh read reference. Omitting offsets replaces that read range. A positive read count selects the requested number of lines or characters. Edit instructions and related reads pass through to the content request without Writer-specific length or item quotas. Pre-dispatch invalidParameters becomes a repairable WriterToolFailure with validationCode and executed=false; undeclared fields are rejected rather than ignored. Writer calls Actions directly for available artifact operations. Instructions require the smallest goal-complete artifact and finish after successful checks, without unsolicited cosmetic rewriting.

Writer history is request-scoped. Workspace selection changes only the target for newly admitted messages; the existing journal and invocation IDs remain unchanged. Workspace files remain owned by Storage Files and WorkspaceStore.

<a id="sqlite-历史与设置页"></a>

## Model request recording

Request admission checks durable requestStatus before creating an entry message. Requested communications are accepted without a preallocated workspace; terminal duplicates are ignored, while storage failures propagate instead of being treated as an absent request. beginRequest/workspace/requests/completeRequest describe Writer-owned state; the wire delegateID remains a communication correlation, not an externally assigned workspace identity.

Writer history uses the shared full recorder; screenshot files are not separately published merely for logs. Records detail reads Base64 from request logs. Its clear operation delegates to StorageChat: one request_N or the shared entire log library; task, workspace, replies and execution records remain. Late updates cannot recreate cleared logs.

## Local tool declaration boundary

WriterLocalTools owns the native ask/finish/enter/create declarations and the Vim-only generateInsert, and WriterControlDomain selects the installed declarations of the configured editing backend, Editor or Vim, for its library or workspace context. Root AgentContracts passes these declarations with owner=writer to AgentConfigurations during immutable catalog installation. Shared loading and registry projection require the matching owner and tool protocol; external/local declaration conflicts are rejected. CapabilityCoverage receives exact local-tool paths explicitly from composition and does not reference Writer implementation types. Writer executes its own tools and invokes installed Editor tools through its bound AgentExecutionPort. It receives a separate peer port for delegated-task admission and retirement, and AgentMessaging for replies and events.

Task admission authenticates the original requester rather than an Assistant/Writer sender pair. Follow-up and cancellation must match the original sender and task association; the live role additionally verifies session ownership. Admission failures return on the original send. Progress and terminal reports are published once for the requester. Assistant is the current user-facing caller, not protocol-level authority.
