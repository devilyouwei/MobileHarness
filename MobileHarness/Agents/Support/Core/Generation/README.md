# Generation — Incremental parsing and prompt templates

Generation converts streamed text and native tool output into typed events. Parsers retain incomplete input between chunks and report malformed calls at their protocol boundary.

## Responsibilities and interfaces

Generation parses natural text, restricted XML, complete native Tool calls and strict templates using neutral Core values and Foundation. Callers own inference, execution and device resources.

```mermaid
flowchart LR
 A["Agents / Chat: fragments and text mapping"]:::agent
 G["Generation"]:::host
 C["Core.Capability: alias resolution and authorization"]:::host
 O["Core.Output: resolved calls and paired boundaries"]:::host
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
| [FunctionToken.swift](FunctionToken.swift) | Text and XML Action tokens, call rejections, generation events and scheduling boundaries |
| [FunctionTokenParser.swift](FunctionTokenParser.swift) | Incremental UTF-8/XML lexing, entities, limits and raw byte ranges |
| [SentenceFunctionBuffer.swift](SentenceFunctionBuffer.swift) | Sentence and safe-word boundaries with separate first and later soft length limits |
| [AgentGenerator.swift](AgentGenerator.swift) | Text mapping, catalog resolution and ordered events with original UTF-8 ranges and Action counts for token correlation |
| [ToolCallParser.swift](ToolCallParser.swift) | Validates native provider JSON and produces a NodeInvocation through the frozen registry |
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

A rejected single Action call identifies the first missing catalog parameter in lexical order. Rejections carry the parameter name without retaining the supplied values.

The function-token protocol combines text and restricted XML. The parser receives the registered paired aliases, preserves opening attributes and matches names on a bounded stack. For tree-backed calls the parser receives all paired paths from the installation. The generator validates arguments and forms independently of prompt expansion. Invalid structural input ends interpretation before the body runs. A self-closing call with invalid arguments produces a local call rejection. Lexical admission never waits for an effect.

```xml
<express emotion="happy"/>
Hello.
<wait><moveMotor motor="1" target="0"/></wait>
```

The generator admits at most `ActionCallLimits.callsPerScope` calls per response, the same bound the Shell applies per scheduling scope. Actions describes call forms and scheduling to the model; the Assistant output protocol describes only the lexical rules below.

Literal `<` and `&` in natural text must be escaped. Quoted attributes support the five predefined XML entities and valid numeric character references; decoded markup is not parsed again. Duplicate attributes, comments, DOCTYPE, CDATA and processing instructions reject. Internal permissions never create XML aliases. Model tokens, received fragments, parsed FunctionTokens and emitted calls have independent boundaries.

Each boundary flushes preceding text. The generator resolves Actions against the current declaration catalog and uses an injected text mapping. The generator preserves the canonical path. Actions selects the scheduling Channel when it admits that path. The parser emits completed tags as fragments arrive. Actions owns execution ordering and completion.

A presentationText event carries literal text pending role-owned preparation. It counts toward the expected Actions for its source span, but it has no executable ActionCall. GenerationTrace.calls therefore omits pending presentation text. Literal peer transfers use TextSegmentationPolicy.literalSegments directly, preserving XML-looking content as text.

## Bounds and errors

| Parser state | Bound |
| --- | --- |
| Input per generation | 65536 UTF-8 bytes |
| Single tag / tag count | 4096 UTF-8 bytes / 1024 |
| Attributes / incomplete entity | 32 per tag / 16 characters |
| Lexical depth / paired groups | 8 / 128 |
| Pending sentence text | 2000 UTF-8 bytes, independent of soft character limits |
| Native argument JSON | No fixed byte ceiling; string, numeric and boolean values |

UTF-8 decoding handles arbitrary byte boundaries. Text segmentation uses sentence/safe-word boundaries and explicit soft limits of 1–2000 Characters; no timer flush exists. Text mapping returns at most eight ordered events per chunk; generation permits 256 calls. A generation admits up to 128 paired groups nested at most eight deep. Native Tool parsing is separate and creates no XML aliases or Channel/wait membership.

Tree-backed XML resolution checks all original attributes, including undeclared keys. Fixed registries without a manifest retain their own argument filtering. Syntax parsing rejects duplicate attributes and enforces the limits above. For self-closing calls, an unknown alias or invalid required argument produces a non-executable CallRejection and counts toward the call bound. Invalid openings and mismatched closes terminate generation. Malformed XML, resource limits and cancellation terminate parsing. Finish flushes only normal completion; failed/cancelled models do not finish partial syntax or replay emitted effects.

GenerationTrace retains exact raw fragments up to 256 KiB/8192 fragments, including empties, without eviction. It retains the first parse error/location, stops interpretation and continues bounded raw collection. append throwing does not partially recover events. Trace retains ordered calls, including paired boundaries, and rejection events and owns no worker, persistence or dispatch.

## Prompt resources and rendering

PromptTemplates compiles and renders caller-supplied bytes. A JSON document provides named templates, while UTF-8 Markdown and plain text compile as one `body` template. Placeholders use `{{name}}`. Substitution is single-pass and treats inserted values as literal text. Agents owns file loading and caching. See [System prompt resources](../../../README.md#prompts-and-localization).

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

The role supplies its XML grammar or native Tool schemas. Actions supplies the published catalog and App instructions. Role instructions govern conversation policy, speech and captions.

Known multi-step output can include consecutive waits. Actions on different Channels can overlap within a group. Decisions that depend on results require actual feedback. All tasks share the Shell FIFO for each Channel. The generator validates the grant and tag form and forwards the declared arguments. The Wait handler validates the duration and sleeps when execution reaches it.

SentenceFunctionBuffer preserves the first-segment state across XML and scope flushes. It flushes at sentence or safe word boundaries using explicit length limits. Chat configures speech segmentation.

AgentGenerator preserves presentationText for role-owned audio preparation, marks the generated caption as runtimeAction and emits explicit XML calls as action. The actionCall accessor reads both kinds of executable call. GenerationTrace and history previews preserve their origin so shared Chat can select model observations.

AgentGenerator resolves tree-backed XML through the installed Action index. A fixed provider uses its declared aliases. When supplied with a rendered manifest it verifies the original attributes, including undeclared keys, before returning a resolved member. Invalid single calls yield a rejection. For a Node missing from the expanded prompt, an invalid opening argument produces one rejection at the matching close. The generator skips the entire group, including nested calls and speech, while the parser checks balanced tags across fragments. Malformed pairs, invalid openings on expanded Nodes (including System) and invalid fixed-registry openings abort the stream immediately. Each ActionCall carries its canonical function path, arguments and optional start/end boundary. Actions resolves its scheduling node at admission. Context commands (`route == .context`) support a single call outside paired groups. An attempt inside a paired group produces the stable feedback code `mountedActionInsideGroup`. A closing tag has no arguments. The originating role tracks one logical call for a pair.
