# Actions tree discovery

Discussion draft. The goal is to give a model the declarations it needs on the first decision while preserving explicit directory navigation.

## Presentation and lifetime

| Role configuration or selection | Prompt behavior | Lifetime |
| --- | --- | --- |
| Visible headings | Configured paths appear collapsed with a canonical name and summary. The first level can be partial. | Role configuration |
| Startup selections | Existing pinned selections include required content and navigation ancestors. | Session |
| On-demand selections | Other eligible paths are discoverable by search or browsing. A confident automatic match contributes context to one decision. Explicit load and unload retain the existing dynamic mount and replacement rules. | Decision or session according to selection source |

Expanded content takes precedence over a collapsed heading. Merge overlapping paths once. Host binding and caller discovery eligibility constrain every projection and search result. Prompt visibility governs presentation. Execution retains its own admission checks. Keep System discovery and load reachable even with no business headings configured.

## Index and models

Actions exports static localized records for each node summary, each workflow instruction section, each Action with purpose and arguments, and each State with purpose and field schema. Carry the canonical member path, owning node, ancestor path, record kind, locale and content digest. Use a shared logical ID for translations and chunks of the same declaration. Include a bounded ancestor summary to distinguish similar leaf names. Runtime State values, media and user inputs stay out of the persisted index.

Precompute document vectors and lexical postings. Publish an immutable version keyed by catalog and content digest, language coverage, encoder revision, tokenizer, pooling and normalization. Intersect it with current bindings on every query. Replace complete generations atomically. A stale or incompatible vector generation leaves live directory browsing and exact path lookup available.

Evaluate multilingual-e5-small as a bilingual baseline. It emits 384-dimensional vectors and uses query and passage prefixes for retrieval across languages. Benchmark exact cosine search over normalized vectors before choosing a dedicated vector database. Measure tokenizer and query encoder cost on target devices. [Model card](https://huggingface.co/intfloat/multilingual-e5-small)

Graph embeddings such as node2vec encode neighborhoods. A text query needs a compatible text-to-node encoder or a separate text retrieval stage. First compare plain text retrieval with ancestor-aware text and explicit tree aggregation. Consider learned graph reranking if labeled queries reveal persistent structural confusion and provide enough examples to evaluate it. [node2vec paper](https://arxiv.org/abs/1607.00653)

## Proposed interfaces and owners

| Owner | Proposed interface | Contract |
| --- | --- | --- |
| Actions capability tree | discoveryRecords(language), browse(parent, cursor) | Static metadata and paginated eligible child summaries independent of mounted visibility |
| ModelKit | embed(texts, purpose, revision) | Bounded batch of compatible vectors or a typed failure. App injects the encoder at composition. |
| Actions discovery | search(query, scope, mode, limit) | Shared by Swift callers and a proposed model-facing System search command. Return bounded canonical paths, summaries, matched members, evidence and availability. Modes cover exact path, keyword, semantic and hybrid. Search has no mount effects. |
| Actions projection | project(selectedPaths, options) | Stateless. Freeze one request view with required instructions, matching declarations, ancestors, State samples, callable tool schemas and the render manifest from explicit caller-supplied paths. Selection, retention and eviction accounting belong to the Agent, as described in the [prompt selection ownership proposal](Actions-Prompt-Selection-Ownership.md). |
| Agents | prepare decision context | Supply current intent, resolve follow-up references from bounded active-task context, consume the single projection and freeze the callable registry for that decision. |

Actions owns index identity and ranking policy. Persist derived index files through an injected persistence facility where needed. ModelKit and Storage remain independent of Action paths. Initial implementation review should cover the Actions capability tree and System commands, Agents context assembly and role configuration, the ModelKit inference port, and App wiring. Reconcile their owning READMEs when implemented.

## Pipeline and ranking

```mermaid
flowchart TD
    T[Localized capability declarations] --> I[Instruction, Action and State records]
    I --> V[Versioned vectors and lexical postings]
    Q[Current intent and bounded task context] --> R[Exact, lexical and vector retrieval]
    V --> R
    R --> A[Filter eligible paths and aggregate by owner]
    A --> D{Sufficient evidence and budget?}
    D -->|Yes| P[Project one or two nodes with matching members]
    D -->|No or retrieval unavailable| B[Base prompt with search, browse and load]
    B --> L[Model discovers a path and explicitly loads it if needed]
    L --> M[Next decision with updated session mount]
    P --> F[Freeze prompt, State and tool schemas together]
    F --> E[Model reads State or proposes an Action through normal admission]
```

Use exact paths first. Fuse semantic and keyword ranks, group evidence by owner, and score the best member plus capped support from distinct relevant members or record kinds. Deduplicate translations, chunks, and parent/child overlap. A large node should gain little from many weak matches. Tune evidence thresholds and the margin over competing interpretations on held-out queries. Select one clear node by default. Add a second when it covers a distinct part of the request within the byte budget. Treat competing interpretations as ambiguous. Return no automatic expansion for weak evidence, unrelated conversation or unresolved ambiguity. Scores are ranking signals until calibrated.

Search and browse return loadable paths even when their root heading was omitted. An empty query can browse the eligible root in bounded pages. Explicit load remains available by known path. A missing encoder or timeout degrades to lexical retrieval with an observable reason. If the catalog changes before publication, discard stale selections and resolve against the current generation. Cancel retrieval when its decision is superseded. Sample States only once after projection. Include owner workflow guidance and required members when projecting an exact hit. If that context cannot fit, use the discovery fallback.

## Evaluation and decisions

1. Capture a baseline with the current mount and load flow. Label bilingual queries with acceptable paths, required members and whether automatic expansion is appropriate. Include exact names, paraphrases, state-only queries, multi-node workflows, follow-ups, competing siblings and unrelated chat.
2. Replay identical queries against lexical-only, semantic-only, hybrid and tree-aware ranking. Report top-1/top-2 recall, incorrect automatic expansions, abstentions and per-case failures. Calibrate on a separate split from the final replay.
3. Compare end-to-end task success, first-decision valid calls, explicit load rounds, prompt tokens, and cold/warm p95 latency and peak memory. Exercise offline recovery, omitted headings, version changes and concurrent caller isolation. Verify that sampling and callable declarations use the same snapshot.
4. Decide the encoder, per-role visible headings, automatic expansion budget and thresholds from these results. Enable partial first-level presentation after miss recovery works end to end. Retain a role configuration that reproduces existing presentation for comparison.

[Current mount and snapshot contract](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md) · [Existing prompt optimization work](Actions-Prompt-Optimization.md) · [Actions open items](../../../MobileHarness/Actions/TODO.md)
