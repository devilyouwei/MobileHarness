# Generation — Incremental parsing and prompt templates

## Responsibilities and interfaces

Generation parses natural text, restricted XML, complete native Tool calls and strict templates using neutral Core values and Foundation. Callers own inference, execution and device resources.

```mermaid
flowchart LR
 A["Agents / Chat: fragments and text mapping"]:::agent
 G["Generation"]:::host
 C["Core.Capability: alias resolution and authorization"]:::host
 O["Core.Output: resolved calls and scheduling events"]:::host
 A --> G
 G <--> C
 G --> O
 classDef ui fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e
 classDef platform fill:#dcfce7,stroke:#16a34a,color:#14532d
 classDef model fill:#f3e8ff,stroke:#9333ea,color:#581c87
 classDef storage fill:#fef3c7,stroke:#d97706,color:#78350f
 classDef agent fill:#eef2ff,stroke:#6366f1,color:#312e81
 classDef gateway fill:#ffedd5,stroke:#ea580c,color:#7c2d12
 classDef action fill:#ffe4e6,stroke:#e11d48,color:#881337
 classDef host fill:#f1f5f9,stroke:#64748b,color:#334155
```

## Files

| File | Responsibility |
| --- | --- |
| [FunctionToken.swift](FunctionToken.swift) | Parsed events including Agent controls, call rejections, errors and scheduling boundaries |
| [FunctionTokenParser.swift](FunctionTokenParser.swift) | Incremental UTF-8/XML lexing, entities, limits and raw byte ranges |
| [SentenceFunctionBuffer.swift](SentenceFunctionBuffer.swift) | Sentence and safe-word boundaries with separate first and later soft length limits |
| [AgentGenerator.swift](AgentGenerator.swift) | Text mapping, catalog resolution and ordered events with optional original UTF-8 ranges |
| [ToolCallParser.swift](ToolCallParser.swift) | Validates complete native calls with JSON string arguments |
| [GenerationTrace.swift](GenerationTrace.swift) | Bounded raw fragments, error locations and parsed event evidence |
| [PromptTemplates.swift](PromptTemplates.swift) | Template parsing, compilation and single-pass substitution |

## Internal flow

```mermaid
flowchart LR
 S["UTF-8 fragments"]:::host
 P["FunctionTokenParser"]:::host
 B["SentenceFunctionBuffer"]:::host
 R["AgentGenerator: mapping and catalog resolution"]:::host
 N["ToolCallParser: native JSON arguments"]:::host
 T["PromptTemplates: load, validate and render"]:::host
 TR["GenerationTrace: event evidence"]:::host
 S --> P --> B --> R
 P --> R
 N --> R
 S --> TR
 T -->|"Protocol and catalog templates"| R
 classDef ui fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e
 classDef platform fill:#dcfce7,stroke:#16a34a,color:#14532d
 classDef model fill:#f3e8ff,stroke:#9333ea,color:#581c87
 classDef storage fill:#fef3c7,stroke:#d97706,color:#78350f
 classDef agent fill:#eef2ff,stroke:#6366f1,color:#312e81
 classDef gateway fill:#ffedd5,stroke:#ea580c,color:#7c2d12
 classDef action fill:#ffe4e6,stroke:#e11d48,color:#881337
 classDef host fill:#f1f5f9,stroke:#64748b,color:#334155
```

## Syntax and ordering

Function Token protocol is natural text plus restricted XML without a document root. FunctionToken is a parsed event, not a model token/network fragment/character. Self-closing Action tags resolve aliases; paired `<wait>` scopes emit begin/end scheduling, and the self-closing `<wait time="…"/>` is parsed as an Action tag named `wait` that AgentGenerator resolves into a pause (the parser does not validate `time`). A paired wait opening can carry a single `time` attribute. The generator validates it and sends one scoped ActionCall with the duration. A timed opening counts toward the generated-call budget like its equivalent inner timer. An invalid or unauthorized timed opening stops interpretation before its body. Other scope attributes and crossing lexical scopes reject; `<wait/>` without a valid `time` becomes an `invalidParameters` call rejection.

```xml
<express emotion="happy"/>
Hello.
<wait><moveMotor motor="1" target="0"/></wait>
```

Literal `<` and `&` in natural text must be escaped. Quoted attributes support the five predefined XML entities and valid numeric character references; decoded markup is not parsed again. Duplicate attributes, comments, DOCTYPE, CDATA and processing instructions reject. Internal permissions never create XML aliases. Model tokens, received fragments, parsed FunctionTokens and emitted calls have independent boundaries.

Examples illustrate syntax; aliases/parameters must be declared by the caller. Wait boundaries flush preceding text. Each Action and text mapping uses its registered Channel. No Channel has implicit blocking meaning. Wait preserves each Action's registered Channel and synchronizes its parent's preceding work and continuation. Already completed tags can emit before scope closure; XML completion is not effect completion.

## Bounds and errors

| Parser state | Bound |
| --- | --- |
| Input per generation | 65536 UTF-8 bytes |
| Single tag / tag count | 4096 UTF-8 bytes / 1024 |
| Attributes / incomplete entity | 32 per tag / 16 characters |
| Combined lexical depth / waits | 8 / 32 |
| Pending sentence text | 2000 UTF-8 bytes, independent of soft character limits |
| Native argument JSON | No fixed byte ceiling; string values only |

UTF-8 decoding handles arbitrary byte boundaries. Text segmentation uses sentence/safe-word boundaries and explicit soft limits of 1–2000 Characters; no timer flush exists. Text mapping returns at most eight ordered events per chunk; generation permits 120 calls. Wait count is 32 and wait nesting depth eight. Native Tool parsing is separate and creates no XML aliases or Channel/wait membership.

XML Action resolution discards undeclared attributes after raw input bounds validation; syntax parsing rejects duplicate attributes and enforces the limits above. Unknown aliases and invalid/missing required parameters produce ordered non-executable CallRejection and continue, counting toward the call bound. Malformed XML, resource limits and cancellation terminate parsing. Finish flushes only normal completion; failed/cancelled models do not finish partial syntax or replay emitted effects.

GenerationTrace retains exact raw fragments up to 256 KiB/8192 fragments, including empties, without eviction. It retains the first parse error/location, stops interpretation and continues bounded raw collection. append throwing does not partially recover events. Trace retains ordered action/rejection/wait events and owns no worker, persistence or dispatch.

## Prompt resources and rendering

PromptTemplates compiles and renders caller-supplied bytes. A JSON document provides named templates, while UTF-8 Markdown and plain text compile as one `body` template. Placeholders use `{{name}}`. Substitution is single-pass and treats inserted values as literal text. Agents owns file loading and caching. See [System prompt resources](../../../Resources/AgentAuthoring.md#提示词与模板字段).

Names are 1–64 ASCII bytes from letters, digits, `_` and `.`. A JSON document has exactly `version` and `templates`, version 1 and 1–64 entries, with at most 16384 UTF-8 bytes per named template. Documents, single text bodies and rendered output are limited to 65536 UTF-8 bytes. Compilation rejects stray closing delimiters, missing delimiters and invalid names. Rendering requires exactly the referenced variable keys.

```mermaid
flowchart LR
 Resource[Version-1 JSON resource] --> Templates[PromptTemplates: validate and compile]
 Templates --> Renderer[Exact single-pass render]
 Variables[Caller-supplied validated values] --> Renderer
 Renderer --> Guide[Protocol or role context text]
 Renderer --> Failure[Explicit template or size error]
```

Role assets are described by [shared Chat](../../Chat/README.md#templates-and-localization). Templates change model instructions; grants and executable call validation remain code/configuration contracts.

<a id="streaming-tts-latency"></a>

## Protocol guidance and segmentation

The caller supplies the XML Action, Channel and wait protocol and a separate Action catalog template. Native Tool definitions travel in the model request. The role’s Controls.md describes its task workflow, Skills describe device procedures and role instructions govern speech and captions.

Known multi-step output can include consecutive waits. Actions on different Channels can overlap within a group. Decisions that depend on results require actual feedback. All tasks share the Shell FIFO for each Channel. The generator validates the wait grant and single-tag syntax. The Shell maintains timers and cumulative duration.

SentenceFunctionBuffer preserves the first-segment state across XML and scope flushes. It flushes at sentence or safe word boundaries using explicit length limits. Chat configures speech segmentation.

AgentGenerator marks code-expanded text mappings as runtimeAction and explicit XML calls as action. The actionCall accessor reads both. GenerationTrace and history previews preserve their origin so shared Chat can select model observations.

AgentGenerator resolves a self-closing tag against the registry's controls and actions. A control alias yields `GenerationEvent.control(ControlCall)`, never an ActionCall. The generator tracks wait depth and rejects a control written inside `<wait>` with `GenerationError.controlInsideWait`. Scheduling requires the registry’s `supportsWait` grant. Without it, a bare boundary or self-closing timer produces a `wait` call rejection, and a timed opening stops generation before its body. Unknown aliases and invalid parameters are rejected as for Actions. Controls count toward the 120-call response limit and keep emission order; execution belongs to the owning Agent.
