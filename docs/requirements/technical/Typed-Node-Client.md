# System capability trees, typed Node clients and Shell rounds

**Status** — Proposed technical requirement, 2026-12-13. Speech is the first migration. The Swift examples describe the target API. Existing functionality is identified in the baseline below.

A workflow should be able to find a capability, invoke it, observe its output and stop its work without constructing protocol envelopes or retaining its implementation. The same installed operation must serve Swift callers, dynamic host calls and authorized model calls. The caller's identity, execution order and completion contract must survive every path.

**Design decision** — System roots both the shared CapabilityTree and each Agent’s reference-only AgentTree. The AgentTree determines model context. Actions resolves references to the original live bindings. Node clients handle direct calls, reads and subscriptions. The Shell owns ordered submission and round boundaries.

[Two trees](#21-two-trees-rooted-at-system) · [Lookup](#22-mapping-lookup-and-invocation) · [Prompt reflection](#23-loading-unloading-and-prompt-reflection) · [Scaling](#24-cost-model-and-scaling-targets) · [Shell API](#42-scoped-shell-interface) · [Streaming XML](#43-streaming-xml-into-the-shell)

## 1. Caller experience

A reply uses a System client and a Shell port bound to the same input. Here the host has already granted the required operations and opened the model round. The example waits for playback because the next step depends on it. Section 4 shows continuous admission without that wait.

```swift
let speech = system.speech
let audioID = try await speech.synthesis.call(.synthesize(text: "Good morning"))
let playback = try await shell.push(Speech.Playback.speak(audioID: audioID), in: round)
let volume: Double = try await speech.playback.read(.volume)
try await playback.wait()
```

The first await returns when Speech has reserved an audio handle. The second returns when the scheduler has accepted playback. The last returns after playback drains and the execution settles. A workflow that needs to continue immediately retains the handle and joins it at its own completion boundary.

| Method | What the caller receives | When it completes |
| --- | --- | --- |
| `node.call(request)` | The declared Swift result, including `Void` | The direct Tool or System session operation reaches its declared completion point |
| `node.read(key)` | A single typed value, which can be optional | The owner samples existing State once |
| `node.observe(key)` | A cancellable stream of typed State values | Registration establishes the initial snapshot and subsequent updates |
| `node.listen(key)` | A cancellable stream of typed Event payloads | Registration attaches to future emissions synchronously |

For ordered execution, `shell.start(roundID:)` opens a round, `shell.push(_:in:)` returns a typed execution handle at admission and `shell.end(_:)` returns a settlement to await. These operations span multiple nodes.

Use `read` for “what is true now?”, `observe` for “keep this display current” and `listen` for “which occurrences did I subscribe to?”. Two successive utterances can have identical text and must still produce distinct final events. A volume display may skip intermediate values while retaining the latest setting.

### Baseline and scope

- [ActionCapabilityNode](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityNode.swift) describes the installed tree. [ActionCapabilityDirectory](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityDirectory.swift) already resolves paths and reads projected State. Keep both useful for discovery and model context.
- [NodeEvent](../../../MobileHarness/Actions/Support/Contracts/NodeEvent.swift) already supports typed keys, dynamic addresses, grouped subscriptions and bounded delivery. Reuse the source instances and queues. [Node Events](../../completed/Node-Events.md) describes the original contract.
- [AgentExecutionPort](../../../MobileHarness/Agents/Support/Execution/AgentExecutionPort.swift) already binds execution to a live role. The [execution adapters](../../../MobileHarness/Agents/Support/Execution/README.md) and [Shell](../../../MobileHarness/Actions/Support/Shell/README.md) handle receipts, resources, cancellation and scheduling.
- [Speech workflows](../../completed/Speech-Action-Workflows.md) moved media and provider ownership into Actions. [SpeechPerception](../../../MobileHarness/Agents/SpeechPerception/SpeechPerceptionAgent.swift) still calls a SpeechInputSession and [AssistantSpeechOutput](../../../MobileHarness/Agents/Assistant/Output/AssistantSpeechOutput.swift) calls SpeechOutputActions. Those are the first client migrations.
- Keep current scheduling, peer protocols, provider selection and PCM algorithms. This requirement covers framework support and the Speech migration. Other Apps can adopt generated clients incrementally.

## 2. Ownership and binding

```mermaid
flowchart TD
    Role["Agent input, workflow and output"] --> Client["Scoped NodeClient"]
    Host["Authorized native host"] --> Client
    Role --> Mapping["AgentTree rooted at System"]
    Mapping -->|references| Tree["Shared CapabilityTree rooted at System"]
    Mapping -->|publish| Snapshot["PromptSnapshot"]
    Snapshot -->|verified calls| Adapter["Scoped Shell port"]
    Role -->|start, push, end| Adapter
    Client -->|resolve| Tree
    Client -->|call| Port["Caller execution adapter"]
    Port --> Direct["Direct Tool execution"]
    Port --> Session["System session command"]
    Session -->|load or unload| Mapping
    Adapter --> Scheduler["Channel Tree scheduler"]
    Direct --> Admission["Resource and execution checks"]
    Scheduler --> Admission
    Admission --> Handler["Bound Action handler"]
    Handler --> Owner["Node service"]
    Client -->|read or observe| Reader["Bound State reader"]
    Reader --> Owner
    Owner --> Events["Bound Event sources"]
    Events -->|listen| Client
    Role -->|authenticated peer message| Gateway["Gateway"]
```

| Owner | Responsibilities |
| --- | --- |
| FunctionContracts | Generic request and key types, client interfaces, scope and execution handles, typed results and errors. No Agent or scheduler imports. |
| Actions authoring macros and source index | Generate member factories, typed paths and accessors from existing declarations. Keep domain payloads in their owning targets. |
| Actions composition and Shell | Resolve installed bindings, validate invocation rights, run the existing direct or scheduled execution path and join cleanup. |
| Agents root and Support/Execution | Bind the live incarnation and input to an adapter backed by AgentExecutionPort. Preserve output validation, round correlation, causality, cancellation and receipt delivery. |
| Role workflow | Select operations, maintain logical turn and control policy, own subscriptions and execution handles, and route authorized peer messages. |
| Speech nodes | Own capture, recognition turns, synthesis jobs, buffered audio, provider cancellation, playback and the facts they publish. |

### 2.1 Two trees rooted at System

There are two tree types. An Actions container owns one **CapabilityTree**. Each registered Agent context owns a sparse **AgentTree** over that same capability tree. Both start at **System**. A model request receives an immutable **PromptSnapshot** derived from its AgentTree. A snapshot is a publication record with a lifetime bounded by its consumers. It has no mutable hierarchy or service ownership.

| Proposed name | Owner and lifetime | Representation | Existing implementation to evolve |
| --- | --- | --- | --- |
| `CapabilityTree` | Actions, one per installation | Canonical paths, topology, localized metadata and links to live bindings | ActionCapabilityDirectory and ActionCapabilityNode |
| `AgentTree` | Agents, one per session generation and role, bound to its live incarnation | Startup references, dynamic selections, visible edges, expansion state, retention counters and a revision | [AgentActionSessions](../../../MobileHarness/Agents/Support/Context/AgentActionSessions.swift) and [AgentPromptSelection](../../../MobileHarness/Agents/Support/Context/AgentPromptSelection.swift) |
| `NodeRef` | Value copied into an AgentTree or client | Installation identity and a compact node ID. Canonical path is recoverable from the shared index. | Replace repeated path strings in hot selection and lookup operations |
| `NodeClient<Owner>` | Caller scope | NodeRef and scoped execution access | The four client operations in section 1 |
| `PromptSnapshot` | One publication for a model request | Revision, language, visible references, sampled facts, rendered content and manifest | [ActionCapabilitySnapshot](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilitySnapshot.swift) and the existing role publication |
| `RoundHandle` and `RoundSettlement` | Shell, one model request through terminal settlement | Opaque identity for admission and a separate completion handle | Existing execution boundaries and feedback ledger |

These are target API names. Evolve the current owners in place. Keep the ephemeral ActionCapabilityView as a rendering adapter while callers migrate. Avoid parallel registries, duplicated selection policies and a second implementation of the execution engine.

```mermaid
flowchart LR
    subgraph Source["CapabilityTree · one installation"]
        S["System"] --> Sp["Speech"]
        Sp --> P["Playback"]
        P --> V["setVolume · bound handler"]
        S --> E["Editor"]
        S --> C["Camera"]
    end
    subgraph AgentA["Assistant AgentTree · selected paths only"]
        A["System ref"] --> AS["Speech ref"]
        AS --> AP["Playback ref"]
    end
    subgraph AgentB["Writer AgentTree · selected paths only"]
        W["System ref"] --> WE["Editor ref"]
    end
    A -.-> S
    W -.-> S
    AS -.-> Sp
    AP -.-> P
    WE -.-> E
    A --> PA["Assistant prompt and manifest"]
    W --> PW["Writer prompt and manifest"]
```

Solid edges inside a tree show parentage. Dotted edges resolve references into the shared tree. The diagram omits other startup selections and shows Assistant after loading Playback. A second Agent may load Playback without constructing a second player or subscribing to audio. The two roles can use different languages, grants, startup paths and budgets.

#### System identity and stable addresses

[SystemActions](../../../MobileHarness/Actions/Tree/SystemActions.swift) currently declares `@Node(path: "", doc: "System")`. [SystemActionApp](../../../MobileHarness/Actions/Tree/SystemActionApp.swift) supplies the root functions and session commands. Use System as the concrete root, with no synthetic parent. Reserve one root ID per installation. Keep the empty string as its canonical wire path to preserve XML aliases, resource keys, manifests, persisted configuration and scheduler channels.

| Swift access | Display hierarchy | Canonical address |
| --- | --- | --- |
| `system` | System | `""` |
| `system.call(.load(path: ...))` | System → load | `load` |
| `system.speech.playback` | System → Speech → Playback | `Speech.Playback` |
| `shell.push(Speech.Playback.speak(...), in: round)` | System → Speech → Playback → speak | `Speech.Playback.speak` |

Use `agentTree.system` for the scoped root client and `agentTree.node(at:)` for reference lookup. A client can also be injected as `system` directly. Never prepend `System.` during dispatch. A missing or malformed path must fail instead of resolving to System. Keep IDs internal to an installation. Persist paths only.

#### Registration and initial references

The Agent root registers each role using its existing `Agent.json` settings and effective grants. [Assistant](../../../MobileHarness/Agents/Assistant/Resources/Assistant.bundle/Agent.json) currently starts with Expression, Device, UI, Speech and Task. [Writer](../../../MobileHarness/Agents/Writer/Resources/Writer.bundle/Agent.json) starts with Editor. Read these from configuration in production. The following example makes the startup values explicit for a fixture.

```swift
let assistant = try await sessions.register(
    owner: assistantOwner,
    startup: ["Expression", "Device", "UI", "Speech", "Task"]
)
let writer = try await sessions.register(owner: writerOwner, startup: ["Editor"])
let system = assistant.system
let playback = try assistant.node(at: "Speech.Playback")
let writerPrompt = try await writer.publish()
```

Registration resolves System plus each startup path, required children and ancestors in the shared index. Store only references and role-local bookkeeping. Validate all paths and grants before committing. Report missing startup capabilities with the owning role and path. Roll back a failed registration. Session closure removes the role views and invalidates their clients. A reopened session gets a fresh generation. A configuration change keeps eligible live selections and usage history under the existing [retention policy](../../../MobileHarness/Agents/Support/Context/README.md).

A role’s allowed capabilities, its expanded prompt content and its native execution permissions answer different questions. A role may discover an authorized summary before loading its details. A private native operation may be callable by an authorized Swift workflow while omitted from the model view. Loading a path never grants execution rights. Reflection and prompt generation must filter inaccessible children, names, counts and instructions before rendering.

### 2.2 Mapping, lookup and invocation

At installation, derive a single immutable index from the registered tree. Canonical paths select nodes and members. Use one table of compact parent IDs and stable child ranges, an exact path index and a member lookup keyed by node ID, member kind and name. The latter may reuse the function registry, bound State readers and Event keys. Keep the business instances and their closures in Actions. A caller-owned selection must never retain a service, raw pointer, bound reader or handler closure.

```text
CapabilityTree for installation 7                 Assistant AgentTree
path index                                       selected references
""                         ->  0                 (7,  0)  System, resident
"Speech"                   -> 14                 (7, 14)  Speech, resident
"Speech.Playback"          -> 19                 (7, 19)  Playback, dynamic

member index
(19, action, "setVolume")  -> installed Action binding
(19, state,  "volume")     -> installed State reader
(19, event,  "started")    -> installed Event source
```

The numeric values are illustrative. Paths are the stable contract. A resolved ID accelerates subsequent access to the same binding. Swift may move or release objects. Raw memory addresses are neither identity nor authorization. An authorized invocation acquires a scoped lease on the live binding before using it, and releases that lease after completion or subscription teardown. Reject mismatched generations. A replacement installation must never redirect a previously accepted call to a new object with the same path.

1. A typed accessor resolves its generated path once per installation. Dynamic lookup canonicalizes and validates an exact path once. A model token first resolves through the frozen manifest, including aliases and argument checks.
2. Carry a NodeRef and verified member identity into the existing execution adapter. Check the live owner, installation, grants, route and attachments. Resolve the original binding through the shared index. Recheck resource permits when the handler runs.
3. Dispatch to that binding through the appropriate execution route. State and Event operations use the same identity checks. A session operation such as `load` resolves the shared System declaration and applies it to the caller's own role context.
4. Stop admitting work before retiring an installation. Join outstanding work, close subscriptions and invalidate IDs. Initially support immutable installations. Future host-driven replacement can swap an index generation atomically. Live plug-in installation is outside this migration.

### 2.3 Loading, unloading and prompt reflection

`load` and `unload` edit references in the caller’s AgentTree. Their existing System declarations use the session route. A convenience method on a node should forward the canonical path to the same command implementation. Only the host installs or retires actual capabilities. Releasing prompt visibility never unloads a model, closes a shared endpoint or cancels admitted work.

```swift
let before = try await assistant.publish()
_ = try await assistant.system.call(.load(path: "Speech.Playback"))
let after = try await assistant.publish()

let treeDocs = try assistant.system.docs(scope: .subtree)
let speechGuide = try assistant.system.speech.instructions(scope: .subtree)
let playbackDocs = try assistant.system.speech.playback.docs(scope: .current)
let exactPrompt = try after.markdown(.subtrees(["Speech.Playback"]))

try await assistant.system.call(.unload(path: "Speech.Playback", recursive: true))
```

`before` remains stable. `after` contains the expanded Playback section subject to model visibility and the final output budget. Writer is unaffected. The unload removes the dynamic selection and its dynamic descendants in Assistant. A future publication still includes paths retained by another selection. For native code that only needs a reference, `node(at:)` performs no load, expansion, State I/O or usage accounting.

| Request | Source and output |
| --- | --- |
| `agentTree.system.docs(scope: .subtree)` | All selected and discoverable documentation within the role’s current mapped tree, respecting collapsed summaries |
| `node.docs(scope: .current)` | One visible node’s metadata and permitted direct members |
| `node.instructions(scope: .subtree)` | Localized guidance on expanded nodes in stable traversal order, once per owning path |
| `capabilities.system.docs(scope: .subtree)` and `capabilities.system.instructions(scope: .subtree)` | Privileged host inspection of the full authorized CapabilityTree, with explicit pagination or a byte bound |
| `snapshot.markdown(.subtrees(paths))` | Exact published sections from the captured samples, without live reads or additional expansion |
| `agentTree.publish()` | One coherent model request including rendered Markdown, Tool schemas, State samples and a manifest of the actual presented members |

Use the receiver to distinguish the installed catalog, live mapping and frozen publication. Support `.current`, `.children` and `.subtree` on reflection queries. Full-catalog inspection cannot become a model prompt by default. Static documentation reads have no State, session-window or usage side effects. Independent of the registered tree size, prompt assembly starts at the mapped System root and visits only selected references plus bounded discovery summaries.

#### Incremental mutation and publication

- Keep resident contributions separate from explicit dynamic selections. For each selection retain its identity and compact contribution IDs. Distinguish ancestor visibility from expansion. Shared ancestors remain reachable when one of several contributing paths is unloaded. Release a contribution only once. Repeated load refreshes the selection’s usage rather than accumulating ownership.
- Preserve existing semantics for required nodes, repeated loads, recursive unload, retention windows and eviction tie-breaks. Keep the default of 8 dynamic loads and the configured range of 1–128. Use the existing role and session limits. An independently loaded child survives a nonrecursive parent unload. A recursive unload releases matching dynamic selections without deleting resident content.
- Serialize updates per role. Calculate the selection delta, validate rights, required paths and budget, then atomically commit or leave the previous revision intact. Change the mapping revision only for projection-affecting mutations. Usage accounting may change independently. Never traverse or lock other roles to update one AgentTree.
- Freeze references, language, GlobalState and effective policy revision at publication. Sample each included State once in its required isolation domain. Render declarations, examples, Instructions and Tool schemas from those references and build the manifest from the final budgeted rendering. Verify the session and permission generation before release. A concurrent load affects the next publication. A permission revocation fails closed even for an older snapshot.
- Retain only publication data and references needed for rendering, verification and receipt attribution. Release them when the round and any owning history projection are done. Count verified model-originated calls against original selection identities, once per opening. Do not credit a later reload with the same path.

### 2.4 Cost model and scaling targets

The current [directory](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityDirectory.swift) walks segments and uses `children.first(where:)`. Its projection can enumerate every child of an expanded node. The current snapshot also retains a directory and a recursive view. Avoid multiplying this work by every role, token or publication. The following costs are design targets to test, not measured results.

Let `N` be installed nodes and members, `P` total indexed path bytes, `L` bytes in one input path, `D` its depth, `K` contribution IDs touched by an update, `M` dynamic selections in one role, `V` visible entries including discovery summaries, `B` emitted bytes and `S` sampled State work.

| Operation | Target and qualification |
| --- | --- |
| Install shared indexes | O(N + P) time and space for preordered generator output, plus shared documentation bytes. Sorting unsorted input may add O(N log N). |
| Dynamic path lookup | O(L) to validate and hash the address, then expected constant-time dictionary access. Verify equality on hash collisions. |
| Lookup by resolved reference | O(1) slot and generation check, plus member, grant and resource checks. No repeated string splitting or sibling scan per token. |
| One role’s storage | O(V + M + retained contribution IDs), independent of hidden branches. Reuse static text and topology. A reference still consumes memory. |
| Load or release a selection | O(D + K) for indexed path updates after resolution. Recursive release or bounded eviction may inspect O(M) entries. Account separately for any prompt-byte comparison. |
| Publish | O(V + B + S) for an ordered visible traversal and rendering. No live reads from hidden nodes. Rerendering a frozen section performs zero State I/O. |
| Enumerate the entire catalog | O(N + B). Require explicit scope, stable ordering and bounded pages. Do not run this on the generation path. |

Use a sparse map keyed by NodeID for touched nodes with separate visibility and expansion counts. Keep direct-child references in canonical order or use a shared ordered index with sparse selection iterators. For wide nodes, pre-index authorized discovery pages, cap summary count and bytes, and provide a continuation cursor tied to installation, visibility policy, language and mapping revision. Preserve direct path lookup for an authorized off-page capability. Expanding System must never require scanning every hidden descendant. Reject stale cursors explicitly.

Cache static localized fragments by installation, node, language and rendering options. Include visibility policy in the key for filtered fragments. Keep session State, credentials, private attachments and effective grants out of shared caches. Bound caches by entries and bytes, evict least recently used fragments and allow a cache miss to recompute the same result. Avoid caching full subtree text at each ancestor. Measure memory retained by Swift copy-on-write collections across concurrent snapshots. Keep mutable maps private and update touched entries without cloning the entire mapped tree per load.

### 2.5 Scope and authority

1. Composition creates a client for an authenticated owner. A long-lived role may retain its session client. An admitted input gets a derived client with the same owner and narrower lifetime. Bind source, incarnation, session, input, round, parent execution and applicable grants from trusted runtime state. A caller cannot supply these as ordinary parameters.
2. Each generated child accessor preserves that scope. Accessing `system.speech.recognition` creates a lightweight reference. Resolve availability against the current installation on use. An unavailable child fails explicitly. A stale client cannot silently bind to a replacement incarnation.
3. Check operation, mode, scope and attachment authority before admission. Recheck live permits and business conditions at execution. Validate controls against the original owner and execution ID. Knowing a path, event key or audio ID grants no rights.
4. Issue separate permissions for observing and controlling sensitive services. A transcript subscription requires explicit read access. A valid microphone observation grant cannot open hardware. Scope close rejects new work, cancels owned subscriptions and joins admitted work before dropping the adapter.
5. The installed binding is the source of dispatch authority. Generate model discovery from the same declarations, honoring existing host-only metadata. Keep private observations such as `Recognition.transcript` in the authorized native binding. Replace path-specific projection exclusions with declaration metadata during migration. Never expose raw IDs, attachments or private transcript text through expanded model State.

## 3. Generated Swift API

### 3.1 Generic contracts

The following signatures illustrate the types shared by generated clients. `Owner` is a compile-time node marker. A separate runtime binding carries authority. Constructors that accept raw paths, closures or identities stay inside trusted composition.

```swift
struct NodeRequest<Owner, Output: Sendable>: Sendable { /* generated member and arguments */ }
struct StateKey<Owner, Value: Sendable>: Sendable { /* bound reader identity */ }
struct NodeEventKey<Owner, Value: Sendable>: Sendable { /* wraps EventKey<Value> */ }

protocol NodeAccess: Sendable {
    associatedtype Owner
    func call<T: Sendable>(_ request: NodeRequest<Owner, T>) async throws -> T
    func read<T: Sendable>(_ key: StateKey<Owner, T>) async throws -> T
    func observe<T: Sendable>(_ key: StateKey<Owner, T>) async throws -> StateStream<T>
    func listen<T: Sendable>(_ key: NodeEventKey<Owner, T>) throws -> EventStream<T>
}

protocol ExecutionControl: Sendable {
    associatedtype Output: Sendable
    var id: String { get }
    func wait() async throws -> Output
    func pause() async throws
    func resume() async throws
    func cancel() async throws
}
```

Use `NodeClient<Owner>` as the concrete conformer and `NodeExecution<Output>` as the handle. Declare generated Swift result types at least as visible as the client API. Preserve the existing `EventKey<Value>` overloads for installed-directory callers. Add a grouped overload using the current `EventSelection` mechanism.

### 3.2 Authoring and generation

Author a business method once. A simplified declaration for a synthesis operation is shown below. The production signature also accepts optional voice and rate and currently rejects overrides.

```swift
@Node(path: "Speech.Synthesis", doc: "Speech.Synthesis")
final class SpeechSynthesisNode {
    @Action(name: "synthesize", native: true, timeout: .seconds(10))
    func synthesize(_ input: any FunctionInput, text: String, locale: String?) async throws -> String {
        try await service.enqueue(input, text: text, locale: locale)
    }

    @Event("audioReady") private var audioReady: Event<SynthesisIdentity>
}
```

The generated call side should be equivalent to these constrained factories. They illustrate why the compiler can infer both the member and the output in `let id = try await synthesis.call(.synthesize(text: "Hello"))`.

```swift
extension NodeRequest where Owner == SpeechSynthesisID, Output == String {
    static func synthesize(text: String, locale: String? = nil) -> Self {
        .init(member: SpeechSynthesisNode.synthesizeDeclaration,
              arguments: SynthesizeArguments(text: text, locale: locale))
    }
}

extension NodeEventKey where Owner == SpeechSynthesisID, Value == SynthesisIdentity {
    static var audioReady: Self { .init(SpeechSynthesisNode.Events.audioReady) }
}

extension StateKey where Owner == SpeechPlaybackID, Value == Double {
    static var volume: Self { .init(SpeechPlaybackNode.volumeState) }
}
```

| Authoring surface | Required output and checks |
| --- | --- |
| `@Node` | Stable marker, canonical path, member bindings and node-specific type information. Validate duplicate addresses and Swift name collisions. |
| `@Action` | Derive request fields, labels, optionality and result from the same signature that generates the execution decoder. Exclude injected FunctionInput. Generate a single parameter codec for both directions. |
| `@State` | Retain a typed value reader and generate a key with its exact type, including optionality. Derive the existing projection from the same sampled value. Track observation support and visibility. |
| `@Event` | Keep the private emitter and generated public key. Add the node-scoped shorthand, preserving canonical names such as `final` even if the Swift property is `finalResult`. |
| Project source index | Generate the root and cross-file child accessors in the existing index build step. Sort deterministically and report collisions with both source locations. Verify SwiftPM and Xcode generate the same paths. |

The [current macro implementation](../../../Macros/BehaviorDefinitions/BehaviorDefinitionMacro.swift) accepts strings, integers, doubles, booleans and their optionals for inferred arguments. Extend its syntax analysis and share the resulting member description with the generator. An attached macro cannot freely add extensions to unrelated generic types. Emit constrained extensions in the generated source, or generate node-local factories with equivalent inference. Compile representative call sites to prove the chosen expansion works.

For handlers taking only FunctionInput or a dictionary, require explicit parameter and result metadata or an owner-supplied typed adapter. For example, `Playback.speak` must accept exactly one of `audioID` and `fileID`. Generate separate factories so Swift callers cannot pass both. Convert the closed recognition stop mode into a Swift enum with wire values `finish` and `cancel`. Preserve dynamic validation for unknown keys, invalid numbers and unsupported enum cases. A declaration lacking enough information stays dynamically callable within its existing grant until migrated. Never infer an empty request from missing metadata.

### 3.3 Typed completion and State

[ActionCompletion](../../../MobileHarness/Actions/Support/Contracts/ActionCompletion.swift) currently includes string values, reports and activity transitions. A typed call must preserve provider values before localization. Carry a checked, type-erased Sendable value through the existing completion record alongside its protocol projection when needed. Bind a result codec to each generated member. Decode a legacy string only with an explicit, lossless codec. Never parse a localized description to reconstruct a Swift value.

| Result | Native behavior |
| --- | --- |
| Successful void completion | Return `()` only for a declared void operation |
| Typed output | Check the declared type and return the original value |
| Partial failure or report | Preserve the structured report and status. Throw for an unsuccessful operation unless the signature explicitly returns the report. |
| Activity transition | Preserve the activity identity and declared start or stop semantics |
| Cancellation, missing value or wrong type | Throw a distinct terminal error. Keep correlation and cleanup errors. |

[BoundAppState](../../../MobileHarness/Actions/Support/Contracts/ActionStateSchema.swift) currently reads MultimodalContextSnapshot. Add a typed read closure alongside projection. Migrate snapshot-only Speech readers to return their domain structs before projection. Preserve MainActor isolation where required. A read must never start capture, load a model or emit an event. An optional `nil` is a successful value distinct from denied access or an unavailable reader.

## 4. Shell execution and round boundaries

### 4.1 Construct a request once, choose how it runs

A generated Action factory constructs a value. Calling a factory never starts a task, retains a service or performs I/O. The client’s `call` executes a direct Tool or session operation immediately. The Shell owns scheduled admission. The same declaration and parameter codec support both modes where allowed.

```swift
let change = Speech.Playback.setVolume(volume: 0.8)

// Choose one path for this request.
if requiresOrdering {
    let handle = try await shell.push(change, in: round)
    try await handle.wait()
} else {
    try await system.speech.playback.call(change)
}
```

Prefer `shell.push(Speech.Playback.speak(audioID: audioID), in: round)`. The namespace mirrors the actual node path and Swift infers the output. Preserve the Playback component so new Speech children cannot collide with the same leaf name. A factory can use an enum namespace or a generated nested type. It forwards to the same typed request factory used by contextual shorthand such as `.speak(audioID:)`.

Avoid `shell.push(node.call(...))`. Swift evaluates the argument first, so an eager call would already have run before admission. Accept only a request value at `push`. This also rejects an accidental double execution at compile time. No node method owns a scheduler or a mutable current round.

### 4.2 Scoped Shell interface

Expose a narrow caller-bound Shell port in FunctionContracts, backed by the existing Actions Shell. Inject the port through the Agents execution adapter. The port binds the authenticated owner and input before the model request. Keep the model prompt, token parser, selection accounting and role-specific text conversion in Agents.

```swift
protocol ShellAccess: Sendable {
    func start(roundID: String) async throws -> RoundHandle

    @discardableResult
    func push<Owner, Output: Sendable>(
        _ request: NodeRequest<Owner, Output>,
        in round: RoundHandle
    ) async throws -> NodeExecution<Output>

    @discardableResult
    func push(_ request: ResolvedAction, in round: RoundHandle)
        async throws -> NodeExecution<ActionCompletion>

    func end(_ round: RoundHandle) async throws -> RoundSettlement
    func cancel(_ round: RoundHandle) async throws
}
```

A complete successful round with two admissions looks like this. Each push awaits admission only. Both requests use the Speech.Playback Channel. Section 4.3 shows the error and cancellation path.

```swift
let round = try await shell.start(roundID: roundID)
try await shell.push(Speech.Playback.setVolume(volume: 0.8), in: round)
try await shell.push(Speech.Playback.speak(audioID: audioID), in: round)
let settlement = try await shell.end(round)
let result = try await settlement.wait()
```

A RoundHandle pairs immutable metadata with an opaque token issued by `start`. A caller cannot forge it by supplying a string to `push`. Bind it to owner, incarnation, session generation, input and round ID. Pass it explicitly with `in:` so two overlapping requests cannot accidentally share an implicit current round. A separate one-operation host entry may continue using existing non-model execution scopes without creating a fake model round.

| Operation | Guarantee on return |
| --- | --- |
| `shell.start(roundID:)` | The owner root lease is valid and both Action and Tool start boundaries have been accepted. On partial failure, retire the opened branch and report one terminal failure. |
| `shell.push(_:in:)` | One scheduled request has been admitted in source order. The returned handle tracks later execution. Admission failure is explicit and produces no live handle. |
| `shell.end(round)` | Admission is closed. Accepted calls and both branch seals remain tracked. The caller receives a settlement handle without waiting for audible playback or long-running work. |
| `settlement.wait()` | The required branch outcomes, execution receipts and cleanup have settled. Return the retained round result, including failure and cleanup status. |
| `shell.cancel(round)` | Fence new admission, cancel outstanding operations, unwind open groups and join cleanup. Preserve terminal errors. |

Serialize admission and end for the same round. Reserve a sequence slot before any suspension during admission. End waits for prior in-flight admission decisions and prevents later pushes. Reserve capacity for end and cancellation when opening the round. Repeated end returns the same settlement. Cancellation racing normal settlement may take over until the single terminal result commits. Once committed, late control cannot rewrite that result. Closing the owning scope joins unfinished rounds even if the caller drops the handle.

```mermaid
stateDiagram-v2
    [*] --> Opening: shell.start
    Opening --> Open: both branches accepted
    Opening --> Failed: rollback complete
    Open --> Open: shell.push
    Open --> Sealed: shell.end
    Sealed --> Settling: both branches sealed
    Settling --> Completed: work and cleanup complete
    Settling --> Failed: failure recorded
    Open --> Cancelling: shell.cancel
    Sealed --> Cancelling: shell.cancel
    Settling --> Cancelling: shell.cancel
    Cancelling --> Cancelled: cleanup joined
    Cancelling --> Failed: cleanup failed
    Completed --> [*]
    Failed --> [*]
    Cancelled --> [*]
```

A model round spans one provider request. A user input can produce several rounds. The runtime creates start and end boundaries. The model emits no round markup. Opening or closing an XML group such as `<wait>…</wait>` affects lexical scheduling inside the current round only.

#### Root Channel registration and round metadata

System is the root of the **capability tree**. The scheduling tree has a separate source root for each registered execution owner. The source root is shared by overlapping rounds of that owner. The [Channel Tree](../../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelTree.swift) derives business Channels from the actual Action path at admission. For example, pushing `Speech.Playback.speak` visits the owner root, Speech and Speech.Playback. A scheduled System wait stays on the owner root. A session load uses no business Channel.

Today [AgentOutputRouter](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift) asks [AgentManager](../../../MobileHarness/Agents/Support/Core/Runtime/AgentManager.swift) to validate and acquire the root before each scheduled dispatch. [ChannelScheduler](../../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelScheduler.swift) already uses a locked get-or-create operation keyed by [ExecutionOwner](../../../MobileHarness/Actions/Support/Contracts/ExecutionOwner.swift). Move this acquisition to the scoped `shell.start` adapter for round-bound work. Keep existing acquisition for scheduled Agent work outside a round and fixed host registration at assembly.

```mermaid
sequenceDiagram
    participant A as Agent
    participant P as Scoped Shell port
    participant M as AgentManager
    participant S as Actions Shell
    A->>P: start with roundID
    P->>P: Reserve unique opening and terminal capacity
    P->>M: Validate bound owner and acquire root
    M->>S: Atomic acquireRootChannel
    alt Live matching registration
        S-->>M: Existing lease
    else Missing and capacity available
        S-->>M: New lease
    else Retiring, closed or full
        S-->>M: Reject acquisition
    end
    M-->>P: Lease or error
    opt Valid lease
        P->>S: Open Action and Tool boundaries for batch
        S-->>P: Both accepted or rollback
        P-->>A: RoundHandle on success
    end
    A->>P: push request in round
    P->>S: Check open round and live lease, admit by path
```

1. **Authenticate.** Agent registration and channel registration have separate lifetimes. Only an already registered Agent can start a round. Use the bound owner, input and session generation. Reject duplicate live round IDs for an owner before opening either lane. Reserve opening state before suspension.
2. **Acquire once.** Keep validation and the synchronous acquire inside the manager’s isolation boundary. Under the scheduler’s root lock, reuse a live registration or create one if missing. Never implement a separate check followed by registration. Do not revive a retiring registration. The existing default budget is 64 active owner leases. A full pool rejects a new owner even if a round would have produced only text. An existing valid owner can still reuse its lease. Registration reserves identity only. Queue storage and business Channels can remain lazy.
3. **Open.** Derive the batch ID with `ExecutionScope.batchID(forRound:)`. Open both lanes under that owner and batch. Recheck liveness after suspension. On partial failure, cancel and join only the work opened for this round, free its reservation and expose no live handle. An acquired root belongs to the owner until retirement, including after a failed opening. Never delete a shared lease as part of round rollback.
4. **Admit.** Verify the handle’s issuer, open state, input, owner generation and lease against the live scheduler entry on each push. Recheck after asynchronous preparation. A stale handle fails without reacquiring. A new lease requires a new authorized start. Assign per-call IDs, sequence and group information inside the ordered admission path.
5. **Retire.** Ending or cancelling a round retires its own boundaries and receipts. Leave sibling rounds and the owner root intact. Session cancellation, incarnation replacement or shutdown fences matching leases, rejects new admissions, joins work and then removes registrations. Fixed host sources retain their assembly lifetime.

```swift
struct RoundMetadata: Sendable {
    let id: String
    let batchID: String
    let owner: ExecutionOwner
    let inputID: String
    let rootChannelID: UUID
    let lanes: Set<CallLane>
    let startedAt: ContinuousClock.Instant
}

struct RoundHandle: Sendable {
    let metadata: RoundMetadata
    var id: String { metadata.id }
    fileprivate let token: RoundToken
    fileprivate init(metadata: RoundMetadata, token: RoundToken) {
        self.metadata = metadata
        self.token = token
    }
}
```

`RoundToken` is an issuer-owned opaque value bound to the live round record. Only the trusted issuing adapter constructs handles. Keep metadata immutable and available to trusted native code. The owner already contains endpoint, incarnation and session ID. The root ID identifies the lease generation for correlation. It cannot authorize calls by itself. Do not project these values into prompts, allow XML to set them or let a caller reconstruct a handle from metadata. Keep publication identity and Agent-specific diagnostics on the Agent side.

Keep mutable state, sequence allocation, paired scopes, outstanding executions and branch settlement in one bounded runtime record. Resolve per-call business Channels on push. Attaching a list of possible business Channels to every round would duplicate the capability index and become stale. For example, rounds A and B of the same owner have different round and batch IDs, the same rootChannelID and independent settlement. Ending A must leave B able to push.

### 4.3 Streaming XML into the Shell

Freeze the AgentTree publication before opening a round. Provide its prompt and Tool schemas to the model, and its alias index and manifest to the Agent-side decoder. Compile the alias-to-member mapping once per publication. Never traverse the full capability tree or regenerate a prompt for each token.

```xml
<Speech.Playback.setVolume volume="0.8"/>
<wait time="0.5"/>
<Expression.express emotion="smile"/>
```

Assume all three declarations appear in the publication. A fragment ending at `<Speech.Playback.setVol` produces no Action. Completing the tag resolves the published alias, checks the canonical member and argument schema, then produces a neutral ResolvedAction carrying the owner node reference, member identity, validated arguments, source span, call ID, sequence and optional group phase. Verify the live installation and execution grants again on dispatch. A dynamic request cannot provide its own owner or choose a Channel.

```mermaid
sequenceDiagram
    participant A as Agent workflow
    participant T as AgentTree
    participant M as Model stream
    participant D as Agent decoder
    participant S as Actions Shell
    participant P as Playback
    A->>T: Publish selected references and State
    T-->>A: Frozen prompt and manifest
    A->>S: start with round ID
    S-->>A: Round handle
    A->>M: Request using frozen prompt
    M-->>D: Partial XML tag
    M-->>D: Remaining attributes and closing delimiter
    D->>D: Resolve and validate against manifest
    D->>S: push setVolume in round
    S-->>D: Accepted, execution handle
    S->>P: Execute when eligible
    M-->>D: Two more complete tags
    D->>S: push wait in round
    D->>S: push express in round
    M-->>D: End of stream
    D->>D: Finish parser and flush text
    D-->>A: All admission decisions recorded
    A->>S: end round
    S-->>A: Settlement handle
    P-->>S: Terminal receipt
    A->>S: Await settlement when needed
    S-->>A: Final branch outcomes
```

The host adapter below wraps [AgentGenerator](../../../MobileHarness/Agents/Support/Core/Generation/AgentGenerator.swift) and the incremental [FunctionTokenParser](../../../MobileHarness/Agents/Support/Core/Generation/FunctionTokenParser.swift). `admit` handles the remaining routes in the table below. `RoundFailure` illustrates preserving both errors.

```swift
let publication = try await assistant.publish()
var decoder = try workflow.makeDecoder(publication: publication)
let round = try await shell.start(roundID: roundID)
do {
    let stream = try await model.generate(using: publication)
    for try await bytes in stream {
        for event in try decoder.append(bytes) {
            try await workflow.admit(event, in: round, using: shell)
        }
    }
    for event in try decoder.finish() {
        try await workflow.admit(event, in: round, using: shell)
    }
    let settlement = try await shell.end(round)
    await workflow.track(settlement, for: round)
} catch {
    let failure = error
    do { try await shell.cancel(round) }
    catch { throw RoundFailure(primary: failure, cleanup: error) }
    throw failure
}
```

The admission loop awaits each **admission** to preserve source order and backpressure. It does not await individual execution results or spawn an independent task per token. A full-duplex workflow can track a settlement while accepting another input. The workflow joins it before any continuation that requires that outcome. A sequential workflow can immediately call `try await settlement.wait()`.

| Decoded input | Agent-side handling |
| --- | --- |
| Complete scheduled Action | Resolve against the frozen manifest and call `shell.push(resolved, in: round)`. Validate each Action independently. |
| Group start or end | Preserve both boundaries, nesting and paired identity. Push the corresponding phase and reserve closing capacity. Count model usage on opening only. |
| Text | Flush sentence fragments in order. Apply the role’s text mapping, such as caption and speech requests. Route generated Actions through the same ordered branch without model usage credit. |
| Provider-native Tool call | Validate the frozen Tool schema. Use the existing direct Tool path with round correlation. Track it on the Tool branch and join it before that branch closes. |
| System session command | Apply `load`, `unload`, `set` or `unset` in emission order on the bound session. Reject selection mutation inside a scheduled group. Never enqueue it on a business Channel. |
| Unknown alias or invalid argument | Emit a bounded rejection receipt with no executable target. Preserve earlier admissions and follow the existing recoverable rejection policy. |
| Fatal malformed stream, incomplete group, capacity failure or interruption | Stop decoding, cancel the round and join cleanup. Record effects already committed. Never replay earlier device operations automatically. |

Keep the existing round and queue bounds. A saturated branch must backpressure within its budget or explicitly fail admission. Reuse the opened round’s terminal path even on saturation. The existing [Assistant generation transport](../../../MobileHarness/Agents/Assistant/Output/AssistantGenerationTransport.swift) and [output router](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift) already handle `roundStarted`, `roundBranchSealed` and `roundFinished`. Adapt them behind the scoped port. Use the existing ExecutionBoundary and batch identity for each lane. Exactly one component opens and closes each lane during migration. The model stream’s end requests sealing. ExecutionEnd confirms actual settlement.

### 4.4 Loading during a round

Suppose the current prompt exposes a Camera summary and the System load command. A first round emits `<load path="Camera"/>`. System resolves the command against the current manifest and updates the caller’s AgentTree. If `Camera.takePhoto` was absent from that manifest, a following photo tag in the same stream is rejected. Publish the updated mapping for the next request. Only then can the model invoke a newly presented member. An unload likewise affects later publications. Revoking a grant takes effect immediately. Neither operation rewrites another role’s mapping.

### 4.5 Execution obligations

- `node.call` selects the System session route for session commands and direct Tool semantics for other eligible requests. It may overlap following work. It must still honor permissions, resource contention, timeouts and cleanup. An internal presentation Tool retains its fixed authority and receipt policy.
- `shell.push` requires scheduled eligibility. Resolve the Channel from the installed node path under the existing [Channel Tree rules](Node-Scheduling-Channels.md). Preserve source ordering, lexical groups, barriers and reserved cleanup. Session-local commands remain on the session route. Reject incompatible requests without trying a different mode.
- Caller intent and the installed [declaration route](../../../MobileHarness/Actions/Support/Contracts/ActionDeclaration.swift) are distinct. Existing `scheduled` and `session` routing describes Action dispatch. Direct Tool eligibility is checked separately. A single business handler can support both permitted paths.
- Reserve correlation before dispatch so an immediate result cannot outrun handle creation. An accepted submission that loses its caller during admission must be cancelled and joined by the adapter. A failed admission returns no usable handle.
- `wait()` returns the same settled result on repeat reads. Cancelling one waiting task detaches that waiter. Explicit `cancel()` requests execution cancellation and joins terminal cleanup. A completed execution retains its original outcome. Pause and resume return after acknowledgment. Unsupported controls fail explicitly.
- Reuse the existing execution ledger and admission limits. Reserve one completion per accepted execution. Do not add an unbounded global handle registry. Keep the settled result with the handle and retire ledger correlation after delivery. Closing an input cancels or joins every owned execution, including handles the caller dropped.
- A native caller receives the result through its requested completion path. It must not trigger a second model continuation, duplicate usage accounting or an extra peer message. External interruption requests still arrive via Gateway. An Assistant decision to interrupt itself acts on its own handles directly.

### Dynamic calls and model calls

```swift
let synthesis = try system.node(at: "Speech.Synthesis")
let result = try await synthesis.call("synthesize", arguments: ["text": "Hello"])
```

A dynamic host call resolves a canonical installed member and returns a structured result. Resolve relative names only within the selected subtree. Apply the same argument, attachment, ownership and routing checks as typed calls. Reject unknown members and disallowed modes before side effects. Do not expose the raw registry or permit caller-selected identity overrides.

Model-originated Tool and Action calls continue to use the frozen publication for that round. The manifest verifies the address, arguments and route before dispatch. A model cannot reach a native operation by spelling its dynamic path. Application-facing references use the existing stable domain identifiers. Resolve internal UUIDs only inside the authorized owner. Native Swift calls never count as model-selected calls.

## 5. State and Event delivery

```mermaid
flowchart LR
    Write["Action or native callback"] --> Commit["Commit value and revision"]
    Commit --> Value["Current typed State"]
    Value --> Read["read returns one sample"]
    Value --> Model["Authorized projection"]
    Commit --> Changes["observe delivers latest State"]
    Commit --> Emit["Explicit event emission"]
    Work["Intermediate progress"] --> Emit
    Emit --> Queue["Per-listener bounded queue"]
    Queue --> Listen["listen delivers occurrences"]
```

```swift
let playback = system.speech.playback
let initial: Double = try await playback.read(.volume)
let changes = try await playback.observe(.volume)
defer { changes.cancel() }

for try await volume in changes {
    await display.showVolume(volume)
}
```

The explicit read above illustrates independent sampling. A subscriber that only wants the live display can skip it. Each observable State must supply an initial sample and a change source with an atomic registration boundary. Register and snapshot on the owner’s isolation domain or reconcile buffered changes against a monotonic revision. Ignore stale revisions. Maintain one latest pending update per subscriber after the initial sample. Do not poll unsupported readers. Return `observationUnavailable` for a read-only State without change support. Implement observable Speech listening policy and playback volume in the first migration.

Events have no initial replay. Subscribe before the triggering operation. Preserve the existing limit of 64 listeners per source, ordered capacity 32 by default and configurable capacities of 1–1,024. A latest-only stream retains one pending update. Ordered overflow terminates only the affected subscriber with an explicit error. A group accepts 1–64 distinct keys and one FIFO of capacity 64 by default, with the same 1–1,024 buffer range. Successful registration attaches all keys before returning. Roll back partial registration on failure.

```swift
enum TranscriptUpdate: Sendable {
    case preview(RecognitionText)
    case final(RecognitionText)
    case failed(RecognitionFailure)
}

let recognition = system.speech.recognition
let updates = try recognition.listen([
    EventSelection(SpeechRecognitionNode.Events.partial, TranscriptUpdate.preview),
    EventSelection(SpeechRecognitionNode.Events.finalResult, TranscriptUpdate.final),
    EventSelection(SpeechRecognitionNode.Events.failed, TranscriptUpdate.failed)
])
defer { updates.cancel() }

for try await update in updates {
    await captions.apply(update)
}
```

The grouped API orders events by acceptance into one queue. Independent producers require a shared owner or revision to establish causal order. Run payload mapping on the reader outside producer locks. Always retain per-session, utterance and revision checks. Do not infer timing from the arrival order of separate tasks.

A committed mutation can emit a domain event even if the resulting value equals the previous State. Producers can also emit progress mid-operation. State getters and projections remain pure. A cancelled subscription unregisters promptly. Scope revocation prevents buffered private data from reaching a retired consumer. Normal host shutdown finishes streams and joins owned consumption tasks. Observers have no authority to emit.

## 6. Speech migration

### 6.1 Streaming recognition

```mermaid
sequenceDiagram
    participant P as SpeechPerception
    participant N as Scoped Speech client
    participant D as Detection
    participant R as Recognition
    participant G as Gateway
    P->>N: Bind ordered workflow input and listeners
    P->>N: Apply listening consent
    N->>D: Attach to authorized capture
    D-->>P: detectionID
    P->>R: Start or reuse recognition for detectionID
    R-->>P: recognitionID
    loop Ordered native frames
        D->>R: Admitted voice samples
        R->>R: Buffer while provider prepares
        R-->>P: Preview with utterance and revision
    end
    alt Finish
        P->>R: Finish current recognition
        R-->>P: Final semantic result
        P->>G: Publish authenticated observation
        P-->>R: Acknowledge publication or failure
        R-->>P: Stopped
    else Revoke or cancel
        P->>R: Fence generation and cancel
        R->>R: Join provider and discard stale output
        R-->>P: Stopped
    end
    P->>D: Stop owned observation
```

Use the role's input owner to install the acknowledged handler before starting work. The following example assumes an authorized microphone session. The helper `workflow.bindSpeechInput` represents the privileged subscription described below. It belongs to the workflow adapter.

```swift
let speech = system.speech
let input = try await workflow.bindSpeechInput(to: speech)
let detectionID = try await speech.detection.call(
    .start(voiceActivity: true, keyword: true, soundDirection: true)
)
let recognitionID = try await speech.recognition.call(
    .start(detectionID: detectionID, locale: "en-US")
)
let status = try await speech.recognition.read(.status)
await display.showBufferedSeconds(status.bufferedDuration)

// On a graceful stop, keep the handler alive through final publication.
try await speech.recognition.call(.stop(recognitionID: recognitionID, mode: .finish))
try await speech.detection.call(.stop(detectionID: detectionID))
await input.cancelAndJoin()
```

This is the successful path. Production startup installs cleanup as each step succeeds. The session owner unwinds only resources acquired by that run, including on task cancellation. If recognition startup fails, release its detection observation and subscription. If finalization fails, still attempt detection retirement and listener cleanup. Preserve the primary error and each cleanup failure.

- **One native stream.** VoiceSessionCoordinator owns hardware and permission. [Detection](../../../MobileHarness/Actions/Tree/Speech/Detection/README.md) observes authorized capture and performs validation, preprocessing, VAD, enhancement, direction and keywords. No audio frames cross into the role or Gateway.
- **Cold start.** Accept admitted samples while recognition prepares. Reuse the existing 2,048-item and 30-second bounds. Report overflow and retire the failed turn. Preserve the prefix and ordering through delayed startup.
- **Identity.** The detection ID selects a live capture. The recognition ID selects a recognition generation. An utterance ID and increasing revision distinguish replacements within a turn. Attach before detection starts because current capture can open recognition automatically. An explicit compatible start must reuse the session. Reject stale commands and incompatible changes during an active turn.
- **Semantic delivery.** Retain the single privileged, acknowledged input from [SpeechInputSession](../../../MobileHarness/Actions/Tree/Speech/Detection/SpeechInputSession.swift) behind a scoped binding. Its pending queue remains bounded at 64 with explicit rejection. Include timing, turn identity, activity, keyword and failure facts needed for publication. A final waits for the role's publication outcome. Ordinary `listen` subscribers never participate in that acknowledgment. Do not publish a second final from the public event stream.
- **Safe shutdown.** The consumer must remain runnable while `finish` awaits acknowledgment. Never await that stop from the handler that owes the acknowledgment. On revocation, fence the generation before waiting for provider cleanup. Ignore late callbacks and reject attempts to stop a newer session. Half-duplex admission and full-duplex interruption retain current semantics.
- **File transcription.** `transcribe(fileID:locale:)` requires matching authorized file access injected by the host. Reject an arbitrary UUID, a mismatched attachment and audio beyond the current 30-second limit. Keep the recording and PCM conversion inside Speech.

### 6.2 Synthesis and playback

```mermaid
sequenceDiagram
    participant A as Assistant
    participant S as Synthesis FIFO
    participant B as Audio cache
    participant P as Playback scheduler
    A->>S: call synthesize A
    S->>B: Reserve owned handle A
    S-->>A: audioID A
    A->>P: Shell push speak A in round
    P-->>A: execution A
    A->>S: call synthesize B
    S-->>A: audioID B
    par One producer
        S->>B: Append first frame A and emit audioReady
        S->>B: Append remaining A and seal
        S->>B: Produce B in FIFO order
    and Independent playback
        P->>B: Checkout A and wait for first frame
        B-->>P: Provide frames as available
        P->>P: Schedule audio and drain device
        P-->>A: Execution A settles
    end
```

```swift
let speech = system.speech
let audio = try await speech.synthesis.call(.synthesize(text: replyText))
do {
    let execution = try await shell.push(Speech.Playback.speak(audioID: audio), in: round)
    await replyOwner.retain(execution)
} catch {
    let submissionFailure = error
    do {
        try await speech.synthesis.call(.cancel(audioID: audio))
    } catch {
        throw ReplyFailure(primary: submissionFailure, cleanup: error)
    }
    throw submissionFailure
}
```

`replyOwner` and `ReplyFailure` illustrate caller-owned lifetime and error handling. Registration must handle an already cancelled reply by immediately cancelling and joining the new handle. Never leave an unclaimed reservation after failed admission.

1. [Synthesis](../../../MobileHarness/Actions/Tree/Speech/Synthesis/README.md) reserves audio before returning. Preserve 2,000 UTF-8 bytes per request, 32 live or pending jobs, one producer and existing per-stream limits of 2,048 frames and 8 MiB. Reject overflow. Never evict a live handle because the model is slow.
2. [Playback](../../../MobileHarness/Actions/Tree/Speech/Playback/README.md) checks source, session and input. A successful checkout permits a single reader. `audioReady` means first buffered frame. Playback `started` follows actual native scheduling. Synthesis `completed` can precede playback drain.
3. A paused execution retains its lease and identity. Control acknowledgments precede corresponding events. On interruption, fence new admissions, request cancellation of playback and synthesis, join both and release handles. Never depend on a normal audio drain to unblock cancellation.
4. Keep locale support and explicit unsupported-option errors for voice and rate. This migration does not add new provider capabilities.

### 6.3 Current dependencies and removal criteria

| Current integration | Target | Required proof before removal |
| --- | --- | --- |
| SpeechPerceptionAgent calls SpeechInputSession | Scoped detection, recognition and listening clients plus acknowledged semantic input | Consent, pause, restart, stale generation checks, keyword timing and final settlement survive |
| AssistantSpeechOutput calls SpeechOutputActions | Input-scoped synthesis calls, scheduled playback and role-owned presentation | FIFO production overlaps playback, failed submissions release handles, island follows actual playback |
| VoiceInteractionBindings passes SpeechReplySession through role startup | Composition binds one installed voice endpoint to both scoped clients | Startup rollback, diagnostic isolation, shared cache identity and joined shutdown |
| Raw path and dictionary construction in migrated workflows | Generated requests, State keys and Event keys | No duplicate dispatch or manual member list. Authorized dynamic and model paths still work. |

Remove role-facing references after parity. The underlying actors, cache, provider factories and internal control ports remain inside Actions where their responsibilities still exist.

## 7. Implementation plan

Deliver in dependency order. Each step must leave existing callers working until its migration gate is met. Reuse existing directories and compiled targets.

| Step | Implementation owner and affected files | Exit condition |
| --- | --- | --- |
| 1. Contracts | [FunctionContracts](../../../MobileHarness/Actions/Support/Contracts/README.md), ActionDeclaration, ActionCompletion, ActionStateSchema and NodeEvent | Define the four Node methods, scoped Shell interface, reference identity, errors, mode checks and lifetime. Add type-safe fixtures for two nodes sharing a member name. |
| 2. Member generation | [ActionMacros.swift](../../../MobileHarness/Actions/ActionMacros.swift) and [BehaviorDefinitions](../../../Macros/BehaviorDefinitions/README.md) | Generate request factories, output codecs, State keys and Event shorthand. Preserve existing provider declarations and argument decoders. |
| 3. Navigation | [index-action-apps.py](../../../scripts/resources/index-action-apps.py), [CapabilityModules](../../../MobileHarness/Actions/Composition/CapabilityModules.swift) and [CapabilityTree](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md) | Generate stable paths across files. Reject collisions, preserve localization and validate the actual installation on each operation. |
| 3a. Shared index and Agent projection | CapabilityTree, AgentActionSessions, AgentPromptSelection, ActionCapabilitySnapshot and ActionCallManifest | Build System once. Register sparse per-role references, preserve retention, support bounded discovery and prove publication isolation. |
| 4. Execution | [AgentExecutionPort](../../../MobileHarness/Agents/Support/Execution/AgentExecutionPort.swift), ActionDispatcher, ToolDispatcher and the existing Actions Shell | Adapt start, push, end, settlement and cancellation to existing Shell boundaries. Verify split XML, group ordering, model Tool receipts and overlapping rounds. Preserve exact owner and input identity. |
| 5. Observation | State readers, change sources, scope retirement and grouped Event subscriptions | Read, observe and listen use the same service instance with bounded delivery, cancellation and privilege checks. |
| 6. Speech input | [Speech](../../../MobileHarness/Actions/Tree/Speech/README.md), [VoiceInteractionBindings](../../../MobileHarness/Agents/SpeechPerception/VoiceInteractionBindings.swift) and [SpeechPerception](../../../MobileHarness/Agents/SpeechPerception/README.md) | Install before capture, retain acknowledgment semantics and prove isolation across restart and diagnostics. |
| 7. Speech output | [Assistant output](../../../MobileHarness/Agents/Assistant/Output/README.md), Synthesis, Playback and voice composition | Demonstrate independent production and playback, handle cleanup and interruption with no per-job Agent access to the queue. |
| 8. Cleanup and documentation | Agents root, scoped adapters, source guards, tests and technical READMEs | Remove superseded role dependencies and duplicate bindings. Publish evidence and audit model visibility. |

Update the linked implementation READMEs when their code changes. Also reconcile [architecture](../../../MobileHarness/README.md), [Actions](../../../MobileHarness/Actions/README.md), [Agents](../../../MobileHarness/Agents/README.md), [node authoring](../../../MobileHarness/Actions/Tree/README.md), [scripts](../../../scripts/README.md) and [tests](../../../Tests/README.md). Preserve existing deployment and dependency boundaries. No Gateway dependency belongs in the Node client.

## 8. Acceptance criteria

| ID | Scenario | Observable assertion |
| --- | --- | --- |
| NC-01 | Compile typed examples | Prove that factory construction has no effects and that an executed result cannot be pushed. Infer String, Double, optional State, domain structs and Void. Reject the wrong node, missing required arguments, wrong labels, unsupported combinations and mismatched output types at compilation. |
| NC-02 | Compare generated and dynamic calls | Each reaches the same handler exactly once. Unknown keys, malformed arguments and unavailable nodes fail before side effects. A missing codec reports an error. |
| NC-03 | Bind two roles and replace one incarnation | Cross-source, cross-input and stale controls fail. A retired subscriber receives no later private payload. A newly installed endpoint requires a new binding. |
| NC-04 | Inspect model discovery | Native actions, transcript text, internal identifiers and attachments stay out of model projections. A forged dynamic path cannot bypass the frozen manifest. |
| NC-05 | Exercise direct and scheduled work | Direct calls respect resource conflicts. Scheduled calls preserve FIFO, nested scope barriers and unrelated branch progress. Session-only requests reject scheduling. |
| NC-06 | Race immediate completion, cancellation and shutdown | A completion before handle delivery remains observable. Repeated waits agree. An abandoned waiter does not cancel shared work. Cleanup and terminal feedback occur once. |
| NC-07 | Read and observe State during mutation | The initial snapshot and next revision have no gap. A slow observer converges to the latest value. A read starts no service. Unsupported observation fails explicitly. |
| NC-08 | Emit mixed Events under load | Verify group order, duplicate-key rejection, rollback on failed attachment, latest-value delivery, isolated overflow, release on cancellation and close on shutdown. |
| NC-09 | Start recognition with a cold provider | The recognizer receives the first admitted samples in order. Overflow is explicit. Preview revisions replace earlier text. Exactly one final is published per accepted terminal turn. |
| NC-10 | Stop during finalization and restart | Finish waits for the role’s acknowledgment. Revocation suppresses stale publication. A late stop cannot terminate the replacement session. Failed cleanup remains visible. |
| NC-11 | Delay TTS production and playback separately | Handle admission precedes first PCM. Playback may begin before synthesis completes. Job B can produce while A drains. Pause, resume, cancellation and cache release preserve identity. |
| NC-12 | Audit role boundaries | Speech workflows depend on scoped clients and the privileged semantic input contract. No duplicate microphone consumer, direct model call, queue ownership, self-interruption message or second terminal publication appears. |
| NC-13 | Register Assistant and Writer from different startup paths | Both roots resolve to the same System binding. Shared paths resolve to identical services. Neither role retains service objects in its mapping. Loading and eviction in one role cannot affect the other. |
| NC-14 | Overlap parent, child and required selections | Verify exact release, recursive release, resident protection, repeated load, rollback and preservation of independently selected descendants. |
| NC-15 | Inspect one node, its subtree and the full catalog | Verify deterministic localized Docs and Instructions, scope filters, pagination, hidden metadata suppression and zero State reads for static queries. Published text, schemas and manifest agree after trimming. |
| NC-16 | Split XML at every byte boundary, including UTF-8 and entities | Emit each complete Action once in order. The first push occurs before provider EOF. Session mutations change the next prompt only. Incomplete markup never produces a partial call. |
| NC-17 | Interleave rounds A and B for the same role | End A while B admits work. Reject a late push to A. A slow Tool or playback in A cannot settle B. Repeated end, partial start failure, saturation and cancellation produce one terminal outcome per round. |
| NC-18 | Replace the installation or revoke a grant mid-round | Reject stale references and expired cursors. Never redirect an old request to a new handler. Shared caches cannot disclose old grants, private values or another role’s language. |
| NC-19 | Increase hidden catalog size at constant visible size | Meet the complexity and isolation checks below. Record separately any budget tradeoffs that affect rendered content. |
| NC-20 | Start concurrent rounds for one owner and then a new incarnation | Create one root lease for concurrent starts, keep distinct batches and reuse the root after end. Reject stale handles after replacement and reuse no old lease IDs. |
| NC-21 | Exhaust the root pool, race cancellation with preparation and fail a lane opening | Reject the new owner, permit reuse by a live owner, never resurrect a retiring root, and release every failed round reservation without cancelling siblings. Verify that pushing never reacquires a retired lease. |

### Scaling verification

Use deterministic synthetic services with counters for binding creation, path probes, visited nodes, sampled readers, cache hits, allocations and retained bytes. Compare the current directory and proposed index on identical hardware and build settings. Test 100, 1,000 and 10,000 installed entries, wide System fan-out and deep nested paths. Vary active role contexts from 1 to 16 and test default and maximum dynamic selections. Fix the visible paths, language, State payload and discovery page size when varying hidden size. Run cold installation and warm access separately.

- Capture build time and index bytes once. Record p50 and p95 for registration, load, unload, exact lookup, publication, repeated pushes and settlement. Report output bytes alongside time. Establish measured latency budgets before claiming gains.
- With the visible set fixed, require zero hidden State reads, zero new service instances per registration and no hidden subtree traversal on warm lookup, token admission or publication. A resolved push must make zero path-segment scans. A discovery page may visit only its indexed candidates within the configured page budget.
- Retain several simultaneous snapshots, mutate a shared prefix, then close all scopes. Confirm only touched selection records change, old publications remain byte-stable, cache occupancy stays bounded and per-role memory is released. Check repeated calls for unbounded task or handle growth.
- Test a full authorized export separately. Its work grows with the requested output. Reject an oversized response or return a continuation cursor. Never silently truncate callable members while leaving them in the manifest.

### Evidence required for delivery

- Add contract, expansion and negative compilation fixtures under existing test owners. Exercise the generated Swift surface from a consuming target. A textual expansion comparison alone cannot establish type inference.
- Cover source-index determinism and bilingual catalogs in script regressions. Run `./scripts/check.sh` and `./scripts/build-ios.sh` with full Xcode. Keep individual failures and isolated rerun outcomes in the validation record.
- Exercise delayed providers, overflow, cancellation and cleanup with deterministic fixtures. Run timing-sensitive suites independently of heavy model work. Report research-tool regressions and real-model experiments separately.
- Record physical-device microphone permission, route changes, speaker playback, duplex interruption and background recovery separately from simulator builds. Document any unperformed acceptance work explicitly.
- Keep this requirement under [technical requirements](README.md) until its implementation, cleanup and required validation are accounted for. Record actual evidence under [validation](../../validation/README.md) and follow the [archive rules](../../completed/README.md) when the scope is complete.
