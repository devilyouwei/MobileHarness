# Chat — Reusable model-request mechanisms

Shared chat code builds model requests, renders prompt resources, consumes provider events and records invocation evidence. The calling role supplies the history and policy for each request.

<a id="直接关系与数据流"></a>

## Responsibilities and boundaries

AgentChatContextBuilder receives one sampled snapshot. It derives the Markdown, manifest, State paths and provider media from the same values without looking up a role or sampling again.

Shared Chat adapts ModelKit requests/events, records request evidence, renders immutable templates, validates communication projections and transforms neutral messages/results. It owns no Assistant conversation state, Decision policy, foreground Task, Writer notifications, role speech producer or role lifecycle. Those belong to [Assistant](../../Assistant/README.md) and other role owners.

| File | Responsibility |
| --- | --- |
| [AgentChatDriver.swift](AgentChatDriver.swift) | Provider-session consumption, bounded text/native streams, timing and joined cleanup. |
| [AgentChatContextBuilder.swift](AgentChatContextBuilder.swift) | actionTreeProjection adapts a sampled Actions snapshot, returning the tree Markdown, the call manifest and the State media manifests separately so the role can place its own sections between them. Also owns message budgeting, complete native call/result groups, State image projection and the Observations projection (`observationEntry`, `nativeToolObservation`, `observationFields`) for the Observations message. |
| [AgentModelRequestRecording.swift](AgentModelRequestRecording.swift) | Neutral request/event and HTTP transport evidence passed to an injected recorder. |
| [AgentPrompts.swift](AgentPrompts.swift) | Locale-aware bundled template loading, rendering, caching and release. |

```mermaid
flowchart LR
    Roles["Role-owned request / consumers"] --> Chat["Shared Chat mechanisms"]
    Chat --> Core["AgentCore parsing / capability contracts"]
    Chat <-->|request and events| Model["ModelKit.ChatCapability"]
    Chat -->|recording snapshots| Evidence["Injected storage consumer"]
    Roles -->|resolved effects| Gateway["Bound Gateway ports"]
```

```mermaid
flowchart LR
    Messages["Caller-selected messages / results"] --> Projection["Budget / pairing / images"]
    Projection --> Request["ChatRequest"] --> Driver
    Driver --> Text["Bounded text stream"] --> Consumer["Role consumers"]
    Driver --> Native["Bounded native stream"] --> Consumer
    Driver --> Evidence["Timing / recording callbacks"]
    Templates["Immutable localized templates"] --> Roles["Role prompt assembly"] --> Request
```

<a id="request-only-state-images"></a>

## Request projection and feedback bounds

AgentChatContextBuilder retains complete native call/result groups. It also keeps a plain assistant reply and its immediately following system event together during trimming. Orphan, duplicate or incomplete native results fail. It removes oldest unprotected groups until the request fits 64 messages, 65,536 counted UTF-8 bytes and five images, including caller-specified reservations. System messages, current user intent, the protected suffix and protected image identities remain intact. Protected content that cannot fit fails explicitly. This changes only the model projection, not durable history. Provider token fitting belongs to ModelKit.

Assistant State images and Writer render snapshots share `AgentModelImage.prepare(id:data:)`. It calls PlatformKit’s native JPEG preparation with a 32 MiB source limit, a 1,568-pixel longest edge, 1,048,576 pixels total, a 512 KiB output ceiling and initial quality 0.82. The attachment and its dimensions describe the prepared bytes. Assistant applies its aggregate byte budget after preparation and records per-image failures in the manifest. Request evidence uses the delivered bytes.

State images and their metadata form a new user-role message after current execution observations. Audio attaches to the matching current input. New attachments use the remaining ModelKit count and byte budgets, preferring entries later in the Actions sample. The image message identifies the delivered positions and any capacity omissions. When no image can be delivered, the system manifest records the reason. Image records carry ID, source, MIME, dimensions, byte count and any one-based attachment position. Duplicate image identities fail explicitly. The caller owns current-input matching and ephemeral-history filtering.

The XML Actions system section contains ordered facts without internal call identifiers. Execution observations preserve explicit empty/scalar values, structured business values, partial reports, failure codes, uncertainty and rejection evidence. Successful native values remain exact. Rejections include executed=false; report detail is serialized without discarding failed leaves. Projection does not choose continuation or infer model origin from a function path. [Assistant](../../Assistant/README.md#results-history-and-continuation) owns its per-round reasoning rules.

<a id="assistant-全双工调度"></a>

## Driver lifecycle and capacity

AgentChatDriver receives a ChatCapability and explicit text, native, evidence, timing and recording consumers. Each collect call owns its provider session and child consumers. It uses InferenceSession.withCleanup to join normal completion, failure and cancellation; it owns no model-instance lease and never unloads a shared client.

The text stream holds at most 8,192 fragments, with a cumulative 8,192-fragment / 65,536-byte limit per request. The native stream holds at most 128 complete calls. Checked synchronous yield rejects overflow; it does not backpressure the provider. ModelKit owns its upstream event queue policy. Missing terminal completion or events after completion fail. Failure/cancellation cancels the session, closes both streams and joins every child. Only successful completion permits the caller to flush complete parser output.

Timing is a provider-owned monotonic snapshot from actual dispatch to the first nonempty text or validated native argument delta, whichever comes first. Private reasoning and execution latency are excluded. Unsupported providers produce no invented timing. The driver passes snapshots through the same recording boundary.

## Model request recording

The Actions sample supplies each attachment’s stable State reference, description, content type and raw bytes. The request adapter appends deliverable images in a dedicated user message and attaches supported audio to the current input and records an explicit manifest for unsupported media. It preserves complete native call/result groups across continuations.

AgentModelRequestRecording serializes neutral request messages, tool schemas, model output/events and images. Its transport callback emits ModelRequestLogUpdate values for actual HTTP requests, response headers/status, body/SSE bytes and termination. HTTP capture replaces the parallel local event recording. Capture persistence failure is retained; final evidence failure preserves the primary error as well as recording failure.

Callers own journal creation, dispatch checkpoints, persistence and deletion. Storage's update-only late-callback behavior prevents cleared logs from being recreated. Business inputs/replies/tool results remain separate from model logs. See [Storage](../../../Storage/Database/README.md).

<a id="请求提示词与快照"></a>

## Templates and localization

AgentPrompts loads immutable resources through an injected reader. JSON holds named templates; Markdown/text use body. The cache has at most 256 entries. Invalid paths/formats, missing required templates and rendering errors propagate. English is the canonical source; zh-Hans selects the translated sibling with the documented missing-file fallback. TaskLocal language scopes request assembly without changing canonical protocol identities.

AgentPrompts resolves localized assets inside discovered role bundles. Assistant loads its delegation, State media, input and output templates. The shared media context builder receives the role’s templates explicitly. ConversationTitleGenerator reads title templates from Memory. Each role supplies its own prompt assembly and history policy.

The root `send` Action delivers text through the Assistant peer adapter and its Gateway transport. See [communication contracts](../Communication/README.md).

AgentChatDriver consumes the existing event stream and forwards the final ModelKit metadata on completion or available evidence after failure. The owning Agent maps those values to its history store.
