# Writer workspace editing prompts

Proposed design for the control request **after selection**. [Workspace Entry](Writer-Workspace-Entry.md) owns discovery and selection. [Writer Vim reading loop](Writer-Vim-Reading-Loop.md) covers reading and navigation. This proposal changes prompt assembly, history projection and presentation. It does not change window ownership or grant new capabilities.

## Priorities and acceptance

| Priority | ID | Change | Observable acceptance |
| --- | --- | --- | --- |
| P0 | E01 | Identify the editing scope | The leading System stays identical across layers. The trailing System names the verified editing scope and applicable tools. |
| P0 | E02 | Own instructions in Writer | English and Simplified Chinese requests contain Writer policy plus shared workflows rendered for the registered tools in the selected layer. |
| P0 | E03 | Preserve message roles | Each native call has its own matching Tool receipt before the next inference. No reminder appears as a requester or model utterance. |
| P0 | E04 | Preserve chronological revisions | Restoring A after a supplement received in B applies it once. Two distinct events with identical text survive. |
| P0 | E05 | Transfer intent across selection | An ordinal answer resolves to the confirmed ID. No directory transcript or B file content enters A. |
| P0 | E06 | Refresh the editing surface | Switching Vim windows replaces the viewport. A prior read remains paired with its call and retains its original revision. |
| P0 | E07 | Recall terminal work | Successful, failed, cancelled and interrupted fixtures give attributable outcomes or explicit omissions. No extra model call runs. |
| P0 | E08 | Reduce editing State | Entry retains paging and search. Editing omits the directory page and still rejects stale targets. Requires the D11 decision below. |
| P1 | E09 | Group records for display | A split provider response displays as one round when correlated. Its original events remain inspectable. |
| P1 | E10 | Consider structured changes | Add optional per-workspace change facts only if confirmed results lack detail. Old records remain readable. |
| P1 | E11 | Review content generation separately | A generated insertion receives only its scoped writing inputs and no control tools or unrelated history. |

## Request structure

Use the [control request layout](Writer-Context-History.md) in both layers. Preserve one stable policy across selections. Keep historical inputs in chronological order and allow them to expire independently of the current goal. Prompt rendering and record presentation have separate responsibilities.

```mermaid
flowchart TD
    S["Observe selected ID, backend and installed Actions"] --> V{"Selection verified?"}
    V -->|No| X["Reobserve or return to Entry"]
    V -->|Yes| F["system • stable Writer policy"]
    F --> H["user + assistant • prior local outcomes, optional"]
    H --> U["user • current delegation and confirmed clarifications"]
    U --> R["assistant calls + tool receipts • current local rounds"]
    R --> Q["user • new delegated input, when received"]
    Q -->|More rounds| R
    R --> D["system • layer, State, notices and task data"]
    Q --> D
    U --> D
    D --> M["ChatRequest.messages"]
    S --> T["ChatRequest.tools • native definitions"]
    M --> L["Model"]
    T --> L
```

The diagram shows logical ModelKit order. The host freezes the tool projection and State for one request, verifies the target again before execution and rebuilds after a transition. Provider adapters preserve the distinction between instructions, calls and receipts. Never synthesize a Tool message to advertise capabilities.

| Position | Role | Source and lifetime |
| --- | --- | --- |
| First | `system` | Writer identity, language, general tool rules and completion checks for this delegation. |
| Optional history | `user`, `assistant` | Bounded pairs projected from older terminal delegations for this workspace. Label both as historical data. |
| Current assignment | `user` | Original request followed by any pre-selection clarifications as individual messages. |
| Current execution | `assistant` | Actual model text and native calls for this scope. Preserve call IDs, arguments and order. |
| After calls | `tool` | One actual result or reported error per call ID. Keep the complete group together. |
| When received | `user` | A new delegated requirement or answer, once, at its chronological boundary. |
| Last | `system` | Active layer, scoped workflows, current observations, host notices and the original request with ordered revisions. Replace this view on each request. |

The first editing request can have no local rounds. Consecutive roles are legal. Do not invent replies to enforce alternation, merge independent delegations or split one model turn into multiple logical turns. When a supplement arrives during a call group, queue it until the group is complete. An unresolved call blocks another inference until reconciled or explicitly failed.

## Fixed System and tools

Writer owns the bilingual public role description projected into Assistant’s delegatable-agent list and the private identity used during editing. Describe deliverables in user language: building websites, browser software and playable games, drawing illustrations and diagrams, writing documents, and debugging existing workspace code. Assistant routes requests to make or change such work via the existing send contract. The editing identity scopes execution to local HTML/CSS/JavaScript and drawable web content. Verify website, game and drawing requests against the assembled Assistant prompt. The Writer README documents these resource owners.

Use the localized [English policy](../../../MobileHarness/Agents/Writer/Resources/Writer.bundle/Instructions.md) and [Simplified Chinese policy](../../../MobileHarness/Agents/Writer/Resources/Writer.bundle/Instructions.zh-Hans.md) with the response language. Keep layer instructions and the current workspace in the trailing System. Use the selected ID from observed State. Revisions replace conflicting requirements in order. Check the effective goal against confirmed results on every turn and after edits. Invoke finish alone after the required checks pass.

### Writer-owned inserts

| Insert | English | Simplified Chinese resource text |
| --- | --- | --- |
| Vim | For a local code change, read the target and replace a unique literal using the read reference. Start with the current viewport. Use search or read for missing context. Check the active tab, window, buffer, mode and reference before keys or ex. Position the cursor before insert or generateInsert. Recheck State after edits. | 先看当前可视区，缺少上下文再用 search 或 read。执行 keys 或 ex 前核对当前标签页、窗口、缓冲区、模式和 reference。使用 insert 或 generateInsert 前先定位光标。修改后复核状态。 |
| Editor | Read the target before edit or replace. Use its current revision. On conflict, read again and adjust the change. | edit 或 replace 前先读取目标，使用当前版本。遇到冲突时重新读取并调整修改。 |
| Renderable content | After changes, call render and verify the current version before publication. Resolve errors or report the blocker. | 修改后调用 render，发布前验证当前版本。修复错误或说明阻塞原因。 |
| Save-only content | Save through finish. Do not claim a web preview. | 通过 finish 保存，不要声称已生成网页预览。 |

Keep identity and language in existing Writer resources. Use the existing `control.editing` template in `Prompts.json` and its localized counterpart for composition. Keep backend-specific policy in the localized `editingGuide.vim` and `editingGuide.editor` entries. Keep shared instructions in `Instructions.md` and its translation. Project the shared Actions workflows using the registered tool aliases. Actions also owns declarations, validation, execution and State.

| Scope | Native tool families and rules |
| --- | --- |
| Both layers | `workspace.open`, `workspace.create`, `workspace.close` run alone. `ask` pauses for essential input. `finish` ends the delegation in a separate round. |
| Entry only | `workspace.search`, `workspace.page`, `workspace.delete`. Directory queries do not search file contents. |
| Editing | Installed Files tools such as `list`, `search`, `read`, with supported savepoint, diff and restore operations. Paths are workspace-relative. |
| Vim | Available buffer, tab and window operations such as `openBuffer`, `openTab`, `focusTab`, `focusWindow`, `splitWindow`, `listLayout`, plus read-scoped literal replace, keys, Ex and insertion tools. Only Vim offers Writer's `generateInsert`. |
| Editor | Installed Editor operations including `edit` and `replace`. Omit Vim concepts and commands. |
| Preview | Writer's `render` and available `web.inspect` and `web.navigate`. A successful preview must match the current workspace and content fingerprint. Further edits invalidate it. |

The frozen native definitions are authoritative for aliases and arguments. Do not paste schemas, internal dispatch paths, private publication operations or the other backend's guide into System. A missing required capability is an explicit limitation. A separate content-generation request produces file text only. Its output belongs to the originating operation, never a new delegated instruction.

## Selection, handoff and resumption

```mermaid
sequenceDiagram
    participant D as Delegating agent
    participant E as Entry
    participant A as Editing A
    participant B as Editing B
    participant H as Terminal records
    D->>E: d1 goal and clarification
    E->>A: Verified open A, transfer intent
    A->>A: Retain local calls and receipts
    A->>B: Verify switch, park A, build B
    D->>B: Supplement s1
    B->>A: Reobserve A and check fingerprint
    alt Compatible parked A
        A->>A: Resume local rounds and append unseen s1
    else Evicted or changed A
        A->>A: Rebuild from intent and confirmed facts
    end
    A->>H: Persist d1 terminal outcome and attribution
    A->>E: Clear selection after successful finish
    D->>E: New delegation d2
    E->>A: Verified open A, fresh current assignment
    H-->>A: Eligible prior A pairs only
```

1. **Separate selection from presentation.** Multiple workspaces may stay open. Writer has one selected workspace or none. Opening or creating raises the source and preview windows. Manually changing UI focus never changes Writer's selected ID. Vim tabs and split windows belong to that workspace's editing session.
2. **Scope each window** by delegation ID and either Entry or the selected workspace ID and backend. Leave the transition call and receipt together in the source scope. Observe the actual selection after success or partial failure. Never route by the requested ID alone. Closing an unselected workspace preserves the active scope. Closing the selected one returns to Entry once confirmed.
3. **Transfer the original goal** with constraints, requested deliverable and confirmed clarifications. For “the second one”, retain the relevant question, verbatim answer and resolved ID. Exclude ranking guesses, search pages, entry reasoning and unrelated tool transcripts. Keep host-confirmed progress separately from requester text. Include only facts needed for the remaining task.
4. **Track chronological inputs.** Use the accepted revision count to place each update once in local history. Preserve equal text received at different positions. Carry all accepted revisions in the trailing assignment even after history eviction. Never append the entire task again as a User turn during recovery.
5. **Park within a delegation.** Keep Entry and up to six recent editing contexts. Evict the least recently used editing context first. Restore only a compatible editing fingerprint, refresh live State and invalidate stale references. Rebuild on mismatch or eviction. Rebuilding retains requirements and verified progress, never foreign call groups.
6. **End the run.** Discard parked contexts at terminal cleanup. Successful finish clears selection and leaves windows open. Surface a failed clear and reobserve before continuing. A new delegation starts at Entry with a new history boundary. Recover unexpected residual selection explicitly.

Allow up to 160 messages and 120,000 UTF-8 bytes under the [Writer window accounting](Writer-Context-History.md). Drop the oldest historical pairs, then individual User messages and complete native call groups. Keep the latest receipt group intact. If mandatory content cannot fit, report capacity failure.

## Live State versus historical evidence

**Proposed amendment to [Entry decision D11](Writer-Workspace-Entry.md#review-decisions-2026-12-10).** Keep publishing and sampling the directory and open sessions for authorization and routing. Entry still sees catalog totals, page count, current page, ordering, query, results and open workspaces. Editing renders only the selected workspace, its backend and relevant preview. Include bounded open IDs when a requested switch or close needs them. This explicitly narrows the current two-layer display rule. Until approved, keep the existing projection and test the reduced view separately.

| Information | Latest dynamic System | Historical Tool receipt |
| --- | --- | --- |
| Workspace | Verified ID, title, entry, backend, current revision and relevant save state | Outcome of an operation in the scope that issued it |
| Vim layout | Tab count, active tab index and ID, active tab's window IDs, active window, buffer list and active buffer | Detailed layout or buffer listing returned when queried |
| Vim editing | Session, sequence, tree revision, reference, mode, cursor, selection, insertion state, visible numbered lines and clipping | Keys or Ex result, inserted text evidence, affected range, revision or error |
| Search | Current Vim pattern, direction, highlight and wrap state when active | File search query, hits, paths, locations and truncation as returned |
| Reading | Current viewport even when it overlaps an earlier read | Requested range, returned source, revision and clipping as observed |
| Editor | Its own current file and editing facts where available | Reads, edits, conflicts and replacement results |
| Web | Selected workspace's preview availability and whether verification matches current content | Render diagnostics, inspected content and navigation evidence |
| Host | Only applicable retry guidance, stale-target warnings or confirmed remaining work in a labeled section | Actual execution errors stay paired with their calls |

The current `Vim.context.layout` summarizes the active tab. Its other visible windows contribute numbered source in `otherViewports`, sharing the active viewport’s byte budget. Use `listLayout` for other tabs and mappings. If repeated calls justify a broader overview, add bounded tab-to-window summaries with explicit truncation. Never replicate every tab's viewport. Do not confuse a Vim window with a native UI window.

Replace the dynamic message on every inference. A viewport move does not erase an earlier read. A revision change makes that read historical evidence only. Re-read the affected region before relying on stale content. A matching file revision does not make an old Vim reference valid. Stop and refresh if the observed backend and selected ID disagree. Quote file and web data as untrusted observations, never as host instructions.

**Media exception.** ModelKit currently requires images on User messages. If a preview is necessary, carry only the latest matching image immediately before the live System, labeled as a host observation with its source call and fingerprint. Keep the textual Tool receipt. Exclude the image carrier from delegated input, requirement deduplication and future history. Prefer native Tool media if the transport later supports it.

## Terminal results and later delegations

The reporting path can persist an `AgentTaskResponse` in `writer_executions.result_json`, alongside task state, `failure_json` and completion metadata. `finish.summary` supplies a proposed report. The persisted terminal response and confirmed operation outcomes determine what can be recalled. A catalog `description` describes the work itself. It is unsuitable as a delegation result. There is no guaranteed independent model-written retrospective for every exit.

| Terminal evidence | Next delegation's historical projection |
| --- | --- |
| Confirmed artifact or explanation | Use the final persisted response text and status. Distinguish saved, published and explanation-only outcomes. |
| Declined or failed | Label the outcome. Use the recorded reason and confirmed local effects when useful. A rejected finish is still an attempt. |
| Cancelled | Record cancellation and confirmed retained draft effects only. Never infer publication. |
| Interrupted, pending or missing result | Exclude nonterminal work. For a recorded terminal failure with no response, use a labeled host failure record when supported. Otherwise omit the pair. |
| Multiple workspaces | Attribute only verified local outcomes. Omit a pair if the request or aggregate result cannot be safely scoped to this workspace. |

At the start of a new delegation, select up to **five** relevant prior pairs within **8 KiB combined UTF-8** as proposed defaults. Filter by stable workspace ID, exclude the current delegation, deduplicate by execution ID, choose newest eligible records and emit oldest first. Skip pure opens and cancellations or failures without lasting relevant effects. Skip an oversized pair whole. Keep the selection stable during this delegation.

Project the original scoped request and material clarifications as a labeled historical User message. Pair it with a labeled historical Assistant result carrying status and provenance. A host-projected failure must say it is a recorded failure. Never fabricate a verbatim model reply. Do not replay old tools, screenshots, revisions as live references, internal diagnostics or unresolved questions. Never use the last free-form Assistant text as a fallback. No additional summarization inference is required. E10 may later add verified local paths and effects when attribution is otherwise impossible.

## Worked request

Entry received “In the second project, find where the game-over title comes from.” The delegating agent confirmed the match. Entry opened `workspace_42`. Its directory search and open receipt stay in Entry. The following is one complete **logical message sequence** after two editing calls and a new supplement. Tool definitions are shown by name for readability. Receipts and State use illustrative abbreviated fields rather than a wire schema. The final viewport is deliberately different from the earlier read.

```json
{
  "tools": [
    "list",
    "search",
    "read",
    "openBuffer",
    "openTab",
    "focusTab",
    "focusWindow",
    "splitWindow",
    "listLayout",
    "keys",
    "ex",
    "insert",
    "generateInsert",
    "render",
    "web.inspect",
    "web.navigate",
    "workspace.open",
    "workspace.create",
    "workspace.close",
    "ask",
    "finish"
  ],
  "messages": [
    {
      "role": "system",
      "content": "You are Writer. Respond in English. Use the available native tools. Check the current assignment against verified results after every change. Call finish alone once all requirements are met."
    },
    {
      "role": "user",
      "content": "[Past delegation d17, background only] Add a game-over overlay."
    },
    {
      "role": "assistant",
      "content": "[Recorded result d17, completed, published] Added the overlay in app.js and verified its appearance."
    },
    {
      "role": "user",
      "content": "In the second project, find where the game-over title comes from."
    },
    {
      "role": "user",
      "content": "Yes, Orbit."
    },
    {
      "role": "assistant",
      "toolCalls": [
        {
          "id": "c1",
          "name": "search",
          "argumentsJSON": "{\"query\":\"gameOver\"}"
        }
      ]
    },
    {
      "role": "tool",
      "toolCallID": "c1",
      "content": "app.js:120 function gameOver() {  [revision 12, one match]"
    },
    {
      "role": "assistant",
      "toolCalls": [
        {
          "id": "c2",
          "name": "read",
          "argumentsJSON": "{\"path\":\"app.js\",\"line\":120,\"count\":3}"
        }
      ]
    },
    {
      "role": "tool",
      "toolCallID": "c2",
      "content": "app.js revision 12, lines 120–122\n120 function gameOver() {\n121   title.textContent = 'Game over';\n122 }"
    },
    {
      "role": "user",
      "content": "Give me the exact line. Do not edit."
    },
    {
      "role": "system",
      "content": "Edit only the selected workspace. Use search and read for missing context.\n\nSelected workspace_42 (Orbit), entry index.html, backend Vim. Vim.context: sessionID v7, sequence 38, treeRevision 19, reference ref38, mode normal. layout: tabCount 2, activeTab 1, activeTabID t1, windowIDs [w1,w2], activeWindowID w2. buffers: [index.html,app.js]. buffer: app.js, revision 12, dirty false. cursor: line 4, column 1. selection: null. viewport: firstLine 4, lastLine 5, clippedBefore true, clippedAfter true. Observed source data:\n4\tconst title = document.querySelector('h1');\n5\tlet score = 0;\notherViewports: w1 index.html, revision 1, cursor line 1, viewport line 1: <h1>Orbit</h1>.\nWeb: no current verification.\n\nCurrent goal for this assignment.\n{\"originalRequest\": \"In the second project, find where the game-over title comes from.\", \"revisions\": [\"Yes, Orbit.\", \"Give me the exact line. Do not edit.\"]}"
    }
  ]
}
```

The next Assistant can call `finish(outcome: "explanation", summary: "app.js line 121 sets the title to ‘Game over’ inside gameOver(). No edits made.")` alone. The host confirms termination and persists the outcome. A later delegation can recall d23 as a pair, without c1, c2 or ref38. If the current revision were 13, Writer would first verify the line again.

## Implementation ownership and verification

Paths in each row are relative to its linked directory. These are proposed implementation sites. This document does not change runtime behavior.

| Owner | Files and responsibility |
| --- | --- |
| [Writer resources](../../../MobileHarness/Agents/Writer/Resources/Writer.bundle/) | Localized instructions and templates above. Keep `ContentPrompts.json` separate. |
| [Workflow](../../../MobileHarness/Agents/Writer/Workflow/) | `WriterToolProjection.swift` separates native definitions from guide text. `WriterToolRouting.swift` enforces scope. `WriterWorkspaceState.swift` selects the live projection. |
| [Editing](../../../MobileHarness/Agents/Writer/Workflow/Editing/) | `WriterEditingTools.swift` composes the dynamic editing guidance. `WriterEditingBackend.swift` defines aliases. `WriterEditingOperations.swift` and `WriterContentGeneration.swift` preserve the operation boundary. |
| [Control loop](../../../MobileHarness/Agents/Writer/Workflow/ControlLoop/) | `WriterControlLoop.swift`, `WriterModelRequest.swift`, `WriterHistory.swift` and `WriterContextWindow.swift` own assembly, scoped restoration, budgets and roles. `WriterRecovery.swift` owns transient guidance. |
| [Entry](../../../MobileHarness/Agents/Writer/Workflow/WorkspaceEntry/) and [delegation](../../../MobileHarness/Agents/Writer/Workflow/Delegation/) | `WriterWorkspaceTransitions.swift` verifies switching. `WriterDelegationState.swift` tracks request identity and delivered supplements. |
| [Output](../../../MobileHarness/Agents/Writer/Output/) and [completion storage](../../../MobileHarness/Storage/Database/WriterMessages/SQLiteWriterCompletion.swift) | `WriterTaskReports.swift` reports the result. `WriterRecordQueries.swift` reads persisted evidence. Reuse the completion contract before considering E10. |
| [Vim observations](../../../MobileHarness/Actions/Tree/Vim/VimObservation.swift) and [ModelKit chat](../../../MobileHarness/ModelKit/Language/LLM/ChatCapability.swift) | Source of current editing facts and message/media constraints. Neither owns Writer prompt policy. |
| [Settings](../../../MobileHarness/UI/Settings/) | `WriterRecordsView.swift` and `ConversationHistoryPresentation.swift` may group response parts by request, response and call IDs. Preserve uncorrelated rows and raw records. |
| [Writer guide](../../../MobileHarness/Agents/Writer/README.md) and [workflow guide](../../../MobileHarness/Agents/Writer/Workflow/README.md) | Update the implemented architecture and request flow when the corresponding work lands. |

Use deterministic request captures for both languages and backends. Verify E01–E08 before UI grouping. Include empty history, interrupted finish, a failed publication after a proposed success, identical supplements with different IDs, a seventh editing context, stale preview, a changed file after read and an oversized result group. Compare the actual outbound roles with the stored and displayed events. Verify E09 against a provider that emits text and function calls separately. Keep real-model evaluations and native-window acceptance separate from these fixtures.
