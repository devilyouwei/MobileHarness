# System capability trees, typed Node clients and Shell rounds

**Status** — Active technical requirement, 2026-12-14. See the [implementation evidence and outstanding acceptance work](../../validation/Typed-Node-Client.md). Speech is the first migration. The Swift examples describe the target API. [External dependency injection](#external-dependency-injection) uses typed provider paths on the installed Shell and macros.

A workflow should be able to find a capability, invoke it, observe its output and stop its work without constructing protocol envelopes or retaining its implementation. The same installed operation must serve Swift callers, dynamic host calls and authorized model calls. The caller's identity, execution order and completion contract must survive every path.

**Design decision** — ActionsContainer exposes one System root and one Shell per installation. All Agents navigate the same Nodes. OwnerRegistry retains a sparse selection for each registered Swift type. Sessions open PromptTree handles and use separate root Channels for scheduled work. The trusted input carries authority. Prompt changes affect subsequent publications only.

[Two trees](#21-two-trees-rooted-at-system) · [Lookup](#22-mapping-lookup-and-invocation) · [Prompt reflection](#23-loading-unloading-and-prompt-reflection) · [Scaling](#24-cost-model-and-scaling-targets) · [Shell API](#42-scoped-shell-interface) · [Injection](#external-dependency-injection) · [Streaming XML](#43-streaming-xml-into-the-shell)

## 1. Caller experience

A native caller navigates the installed root and uses it directly. Reuse the role prompt and Channel across requests from the same live owner. Close the Channel at owner retirement. PromptTree implements the [Agent provider protocol](#external-dependency-injection) for prompt-only callers.

~~~swift
let root = try actions.root
let shell = try actions.shell
let playback = try root.node(Speech.Playback.self)
let credential = try actions.registerOwner(self)
let prompt = try root.makePromptTree(credential: credential)
try prompt.load(Speech.Playback.self)

try await playback.call(Speech.Playback.setVolume(volume: 0.8))
let channel = try await shell.register(credential: credential, dependencies: .init(agent: prompt))
let round = try await channel.start(roundID: roundID)
do {
    try await round.push(Speech.Playback.speak(audioID: audioID))
    let report = try await round.end().results()
    consume(report)
} catch {
    let primary = error
    do { try await round.cancel() }
    catch { throw RoundFailure(primary: primary, cleanup: error) }
    throw primary
}
~~~

~~~mermaid
flowchart LR
    Container[ActionsContainer] --> Root[System]
    Container --> Shell[ActionShell]
    A[Assistant PromptTree] -->|selected paths| Root
    B[Second owner PromptTree] -->|selected paths| Root
    Root --> Node[Canonical Node]
    Caller[Native caller] -->|direct call| Node
    Shell --> CA[Assistant RootChannel]
    Shell --> CB[Second owner RootChannel]
    CA --> Round
    CA -->|bound at registration| A
    CB -->|bound at registration| B
    Round -->|context command| A
    Node --> Engine[Installed operation]
    Round -->|scheduled| Engine
~~~

| Method | What the caller receives | When it completes |
| --- | --- | --- |
| `node.call(request)` | The declared Swift result, including `Void` | The direct Tool operation reaches its declared completion point |
| `node.read(key)` | A single typed value, which can be optional | The owner samples existing State once |
| `node.observe(key)` | A cancellable stream of typed State values | Registration establishes the initial snapshot and subsequent updates |
| `node.listen(key)` | A cancellable stream of typed Event payloads | Registration attaches to future emissions synchronously |

For ordered execution, `channel.start(roundID:)` opens a round, `round.push(_:)` returns a typed execution handle at admission and `round.end()` returns a settlement to await.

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
    Role["Agent input, workflow and output"] --> Client["Shared Node"]
    Host["Authorized native host"] --> Client
    Role --> Mapping["PromptTree selection"]
    Mapping -->|references| Tree["Shared CapabilityTree rooted at System"]
    Mapping -->|publish| Snapshot["PromptSnapshot"]
    Snapshot -->|verified calls| Adapter["AgentOutputRouter"]
    Role -->|start, push, end| Adapter
    Client -->|resolve| Tree
    Client -->|call| Port["Caller execution adapter"]
    Port --> Direct["Direct Tool execution"]
    Adapter --> Session["System context command"]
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

Each installation has a single **CapabilityTree** rooted at **System**. Each session holds a **PromptTree** handle over the selection and paging history of the registered type. Use `actions.root` as the only installed navigation entry point. Navigation never consults prompt visibility. The scheduling hierarchy has separate roots per owner.

| Proposed name | Owner and lifetime | Representation | Existing implementation to evolve |
| --- | --- | --- | --- |
| `CapabilityTree` | Actions, one per installation | Canonical paths, topology, localized metadata and links to live bindings | ActionCapabilityDirectory and ActionCapabilityNode |
| `PromptTree` | Actions owner registry, accessed through a session handle | Startup and dynamic selections, visible edges, expansion, retention and revision | [AgentPromptRegistry](../../../MobileHarness/Agents/Support/Context/AgentPromptRegistry.swift), [PromptSelection](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/PromptSelection/README.md) and [PromptTree](../../../MobileHarness/Actions/PromptTree.swift) |
| `NodeRef` | Value copied into a PromptTree or client | Installation identity and a compact node ID. Canonical path is recoverable from the shared index. | Replace repeated path strings in hot selection and lookup operations |
| `Node<Owner>` | One instance per installation and path | Shared identity, static reflection and context-bound operations | [CapabilityTree](../../../MobileHarness/Actions/CapabilityTree.swift) |
| `PromptSnapshot` | One publication for a model request | Revision, language, visible references, sampled facts, rendered content and manifest | [ActionCapabilitySnapshot](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilitySnapshot.swift) and the existing role publication |
| `Round` and `RoundSettlement` | Shell, one model request through terminal settlement | Opaque identity for admission and a separate completion handle | Existing execution boundaries and feedback ledger |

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
    subgraph AgentA["Assistant PromptTree · selected paths only"]
        A["System ref"] --> AS["Speech ref"]
        AS --> AP["Playback ref"]
    end
    subgraph AgentB["Second owner PromptTree · selected paths only"]
        W["System ref"] --> WE["Editor ref"]
    end
    A -.-> S
    W -.-> S
    AS -.-> Sp
    AP -.-> P
    WE -.-> E
    A --> PA["Assistant prompt and manifest"]
    W --> PW["Second prompt and manifest"]
```

Solid edges inside a tree show parentage. Dotted edges resolve references into the shared tree. The diagram omits other startup selections and shows Assistant after loading Playback. A second Agent may load Playback without constructing a second player or subscribing to audio. The two roles can use different languages, grants, startup paths and budgets.

#### System identity and stable addresses

[SystemActions](../../../MobileHarness/Actions/Tree/SystemActions.swift) currently declares `@Node(path: "", doc: "System")`. [SystemActionApp](../../../MobileHarness/Actions/Tree/SystemActionApp.swift) supplies the root functions and session commands. Use System as the concrete root, with no synthetic parent. Reserve one root ID per installation. Keep the empty string as its canonical wire path to preserve XML aliases, resource keys, manifests, persisted configuration and scheduler channels.

| Swift access | Display hierarchy | Canonical address |
| --- | --- | --- |
| `system` | System | `""` |
| `round.push(System.load(path: ...))` | System → load | `load` |
| `system.node(Speech.Playback.self)` | System → Speech → Playback | `Speech.Playback` |
| `round.push(Speech.Playback.speak(...))` | System → Speech → Playback → speak | `Speech.Playback.speak` |

Use `try actions.root` for System. Typed lookup and exact path lookup of a child return the same Node object. Node operations capture the active installation lifetime. They have no implicit role context.

#### Registration and initial references

The host registers a class or actor instance. Role settings supply startup policy. Only the dynamic Swift type determines ownership. [Assistant](../../../MobileHarness/Agents/Assistant/Resources/Assistant.bundle/Agent.json) currently starts with Expression, Device, UI, Speech and AgentTask. [Writer](../../../MobileHarness/Agents/Writer/Resources/Writer.bundle/Agent.json) uses a fixed Tool projection. The following example uses a second fixture type for Editor.

```swift
let system = try actions.root
let assistantGrant = try actions.registerOwner(assistantInstance)
let editorGrant = try actions.registerOwner(editorInstance)
let assistant = try system.makePromptTree(configuration: .init(
    startup: ["Expression", "Device", "UI", "Speech", "AgentTask"]
), credential: assistantGrant)
let editor = try system.makePromptTree(configuration: .init(startup: ["Editor"]), credential: editorGrant)
let playback = try system.node(at: "Speech.Playback")
let editorPrompt = try await editor.snapshot()
```

Registration resolves System plus each startup path, required children and ancestors in the shared index. Keep selection references and paging history in the type entry. Validate all paths and grants before committing. Report missing startup capabilities with the owning role and path. Roll back a failed registration. Session closure invalidates that session’s handles and input contexts. A reopened session receives a new handle over the retained selection. A configuration change keeps eligible live selections and usage history under the existing [retention policy](../../../MobileHarness/Agents/Support/Context/README.md).

A role’s allowed capabilities, its expanded prompt content and its native execution permissions answer different questions. A role may discover an authorized summary before loading its details. A private native operation may be callable by an authorized Swift workflow while omitted from the model view. Loading a path never grants execution rights. Reflection and prompt generation must filter inaccessible children, names, counts and instructions before rendering.

### 2.2 Mapping, lookup and invocation

At installation, derive a single immutable index from the registered tree. Canonical paths select nodes and members. Use one table of compact parent IDs and stable child ranges, an exact path index and a member lookup keyed by node ID, member kind and name. The latter may reuse the function registry, bound State readers and Event keys. Keep the business instances and their closures in Actions. An owner-scoped selection must never retain a service, raw pointer, bound reader or handler closure.

```text
CapabilityTree for installation 7                 Assistant PromptTree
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
3. Dispatch to that binding through the appropriate execution route. State and Event operations use the same identity checks. A context operation such as `load` resolves the shared System declaration and applies it to the PromptTree bound at Channel registration.
4. Stop admitting work before retiring an installation. Join outstanding work, close subscriptions and invalidate IDs. Initially support immutable installations. Future host-driven replacement can swap an index generation atomically. Live plug-in installation is outside this migration.

### 2.3 Loading, unloading and prompt reflection

`load` and `unload` edit references in the caller’s PromptTree. Their System declarations use the context route. A convenience method on PromptTree should forward the canonical path to the same command implementation. Only the host installs or retires actual capabilities. Releasing prompt visibility never unloads a model, closes a shared endpoint or cancels admitted work.

```swift
let before = try await assistant.snapshot()
try assistant.load(Speech.Playback.self)
let after = try await assistant.snapshot()
let treeDocs = try assistant.docs()
let speechGuide = try assistant.instructions()
let playbackDocs = try system.node(Speech.Playback.self).docs()
let exactPrompt = try after.markdown(.subtrees(["Speech.Playback"]))
try assistant.unload(Speech.Playback.self, recursive: true)
```

`before` remains stable. `after` contains the expanded Playback section subject to model visibility and the final output budget. Writer is unaffected. The unload removes the dynamic selection and its dynamic descendants in Assistant. A future publication still includes paths retained by another selection. For native code that only needs a reference, `node(at:)` performs no load, expansion, State I/O or usage accounting.

| Request | Source and output |
| --- | --- |
| `prompt.docs()` | All selected and discoverable documentation within the role’s current mapped tree, respecting collapsed summaries |
| `node.docs(scope: .current)` | One installed node’s metadata and direct members |
| `node.instructions(scope: .subtree)` | Installed subtree guidance in stable traversal order, once per owning path |
| `root.docs(scope: .subtree)` and `root.instructions(scope: .subtree)` | Static inspection of the full CapabilityTree with a byte bound |
| `snapshot.markdown(.subtrees(paths))` | Exact published sections from the captured samples, without live reads or additional expansion |
| `prompt.snapshot()` | One coherent model request including rendered Markdown, Tool schemas, State samples and a manifest of the actual presented members |

Use the receiver to distinguish the installed catalog, live mapping and frozen publication. Support `.current`, `.children` and `.subtree` on reflection queries. Full-catalog inspection cannot become a model prompt by default. Static documentation reads have no State, session-window or usage side effects. Independent of the registered tree size, prompt assembly starts at the mapped System root and visits only selected references plus bounded discovery summaries.

#### Incremental mutation and publication

- Keep resident contributions separate from explicit dynamic selections. For each selection retain its identity and compact contribution IDs. Distinguish ancestor visibility from expansion. Shared ancestors remain reachable when one of several contributing paths is unloaded. Release a contribution only once. Repeated load refreshes the selection’s usage rather than accumulating ownership.
- Preserve existing semantics for required nodes, repeated loads, recursive unload, retention windows and eviction tie-breaks. Keep the default of 8 dynamic loads and the configured range of 1–128. Use the existing role and session limits. An independently loaded child survives a nonrecursive parent unload. A recursive unload releases matching dynamic selections without deleting resident content.
- Serialize updates per role. Calculate the selection delta, validate rights, required paths and budget, then atomically commit or leave the previous revision intact. Change the mapping revision only for projection-affecting mutations. Usage accounting may change independently. Never traverse or lock other roles to update one PromptTree.
- Freeze references, language and effective policy revision at publication. Sample each included State once in its required isolation domain. Render declarations, examples, Instructions and Tool schemas from those references and build the manifest from the final budgeted rendering. Verify the session and permission generation before release. A concurrent load affects the next publication. A permission revocation fails closed even for an older snapshot.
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

1. Direct Native Nodes use the live installation without an Agent identity. Calls share preparation, input checking, resource arbitration and cancellation. Private resources require explicit access. The provider Tool boundary authenticates the producer and preserves its grants and result correlation.
2. Register an execution owner and optional dependencies. When the role supplies a PromptTree, verify installation, owner, prompt identity and lifetime before effects. Retain original input correlation in the Round. Never store role state on a shared Node. Invalidate subscriptions on suspension and the installation on stop.
3. Check operation, mode, scope and attachment authority before admission. Recheck live permits and business conditions at execution. Validate controls against the original owner and execution ID. Knowing a path, event key or audio ID grants no rights.
4. Issue separate permissions for observing and controlling sensitive services. A transcript subscription requires explicit read access. A valid microphone observation grant cannot open hardware. Scope close rejects new work, cancels owned subscriptions and joins admitted work before dropping the adapter.
5. The installed binding is the source of dispatch authority. Generate model discovery from the same declarations, honoring existing host-only metadata. Keep private observations such as `Recognition.transcript` in the authorized native binding. Replace path-specific projection exclusions with declaration metadata during migration. Never expose raw IDs, attachments or private transcript text through expanded model State.

## 3. Generated Swift API

### 3.1 Generic contracts

Navigate directly from ActionsContainer. The generic parameter identifies the declaring Node namespace. A role identifier has no place in this lookup or invocation.

```swift
let playback = try actions.root.node(Speech.Playback.self)
try await playback.call(Speech.Playback.setVolume(volume: 0.8))
let volume = try await playback.read(Speech.Playback.States.volume)
```

The following signatures illustrate the types shared by generated clients. `Owner` is a compile-time node marker. Constructors that accept raw paths, closures or identities stay inside trusted composition.

```swift
struct NodeRequest<Owner, Output: Sendable>: Sendable { /* generated member and arguments */ }
struct StateKey<Owner, Value: Sendable>: Sendable { /* bound reader identity */ }
struct NodeEventKey<Owner, Value: Sendable>: Sendable { /* canonical member and delivery */ }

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

Use `Node<Owner>` as the native facade and `NodeExecution<Output>` as the handle. Declare generated Swift result types at least as visible as the client API. Preserve the existing `EventKey<Value>` overloads for installed-directory callers. Add a grouped overload using the current `EventSelection` mechanism.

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
    static var audioReady: Self { Speech.Synthesis.Events.audioReady }
}

extension StateKey where Owner == SpeechPlaybackID, Value == Double {
    static var volume: Self { .init(SpeechPlaybackNode.volumeState) }
}
```

| Authoring surface | Required output and checks |
| --- | --- |
| `@Node` | Stable marker, canonical path, member bindings and node-specific type information. Validate duplicate addresses and Swift name collisions. |
| `@Action` | Derive request fields, labels, optionality and result from the same signature that generates the execution decoder. Exclude `@Inject` parameters and runtime inputs. Generate a single parameter codec for both directions. |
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
    let handle = try await round.push(change)
    try await handle.wait()
} else {
    try await system.node(Speech.Playback.self).call(change)
}
```

Prefer `round.push(Speech.Playback.speak(audioID: audioID))`. The namespace mirrors the actual node path and Swift infers the output. Preserve the Playback component so new Speech children cannot collide with the same leaf name. A factory can use an enum namespace or a generated nested type. It forwards to the same typed request factory used by contextual shorthand such as `.speak(audioID:)`.

Avoid `round.push(node.call(...))`. Swift evaluates the argument first, so an eager call would already have run before admission. Accept only a request value at `push`. This also rejects an accidental double execution at compile time. No node method owns a scheduler or a mutable current round.

### 4.2 Scoped Shell interface

Expose the shared ActionShell in FunctionContracts. Its registry maps authenticated owners to RootChannel objects. Native callers register in a trusted input scope. AgentOutputRouter installs a lease acquired atomically with AgentManager validation. Reuse a live lease, and reject retirement races.

```swift
let channel = try await shell.register(credential: credential)
let round = try await channel.start(roundID: roundID)
try await round.push(Speech.Playback.setVolume(volume: 0.8))
try await round.push(Speech.Playback.speak(audioID: audioID))
let settlement = try await round.end()
let report = try await settlement.results()
```

Round is a reference with a private issuer. Each call targets the explicit Round object. A Channel accepts up to 128 active rounds and remembers the most recent 128 retired IDs. Close drains those rounds and releases only the matching lease. Cancellation of a single round preserves siblings and direct Tools.

| Operation | Completion |
| --- | --- |
| `channel.start(roundID:)` | The owner root lease is valid and the Action batch has opened. On failure, retire any partial opening and report one terminal failure. |
| `round.push(_:)` | One scheduled request has been admitted in source order. The returned handle tracks later execution. Admission failure is explicit and produces no live handle. |
| `round.end()` | Admission is closed. Accepted Actions remain tracked through delivery. The caller receives a settlement handle without waiting for audible playback or long-running work. |
| `settlement.results()` | The Shell joins the scheduled batch once. Return the ordered logical Action results, including execution failures and cleanup confirmation. A broken settlement throws. |
| `settlement.wait()` | Wait for the same settlement and discard the value. |
| `round.events` | Subscribe to bounded execution-order replay and live events until the single terminal or error. |
| `round.cancel()` | Fence new admission, cancel outstanding operations, unwind open groups and join cleanup. Preserve terminal errors. |

Serialize admission and end for the same round. Reserve a sequence slot before any suspension during admission. End waits for prior in-flight admission decisions and prevents later pushes. Reserve capacity for end and cancellation when opening the round. Repeated end returns the same settlement. Cancellation racing normal settlement may take over until the single terminal result commits. Once committed, late control cannot rewrite that result. Closing the owning scope joins unfinished rounds even if the caller drops the handle.

```mermaid
stateDiagram-v2
    [*] --> Opening: channel.start
    Opening --> Open: Action batch accepted
    Opening --> Failed: rollback complete
    Open --> Open: round.push
    Open --> Sealed: round.end
    Sealed --> Settling: Action batch sealed
    Settling --> Completed: work and cleanup complete
    Settling --> Failed: failure recorded
    Open --> Cancelling: round.cancel
    Sealed --> Cancelling: round.cancel
    Settling --> Cancelling: round.cancel
    Cancelling --> Cancelled: cleanup joined
    Cancelling --> Failed: cleanup failed
    Completed --> [*]
    Failed --> [*]
    Cancelled --> [*]
```

A model round spans one provider request. A user input can produce several rounds. The runtime creates start and end boundaries. The model emits no round markup. Opening or closing an XML group such as `<wait>…</wait>` affects lexical scheduling inside the current round only.

#### Root Channel registration and round metadata

System is the root of the **capability tree**. The scheduling tree has a separate source root for each registered execution owner. The source root is shared by overlapping rounds of that owner. The [Channel Tree](../../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelTree.swift) derives business Channels from the actual Action path at admission. For example, pushing `Speech.Playback.speak` visits the owner root, Speech and Speech.Playback. A scheduled System wait stays on the owner root. A session load uses no business Channel.

[AgentOutputRouter](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift) asks [AgentManager](../../../MobileHarness/Agents/Support/Core/Runtime/AgentManager.swift) to validate the live owner and acquire the root at Shell start. [ChannelScheduler](../../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelScheduler.swift) already uses a locked get-or-create operation keyed by [ExecutionOwner](../../../MobileHarness/Actions/Support/Contracts/ExecutionOwner.swift). Reuse this lease for each push in the round. Reject scheduled Agent work outside an Assistant generation round. Keep fixed host registration at assembly.

```mermaid
sequenceDiagram
    participant A as Agent
    participant P as AgentOutputRouter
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
        P->>S: Open the Action batch
        S-->>P: Accepted or rolled back
        P-->>A: Round on success
    end
    A->>P: push request in round
    P->>S: Check open round and live lease, admit by path
```

1. **Authenticate.** Agent registration and channel registration have separate lifetimes. Only an already registered Agent can start a round. Use the bound owner, input and session generation. Reject duplicate live round IDs for an owner before opening the batch. Reserve opening state before suspension.
2. **Acquire once.** Keep validation and the synchronous acquire inside the manager’s isolation boundary. Under the scheduler’s root lock, reuse a live registration or create one if missing. Never implement a separate check followed by registration. Do not revive a retiring registration. The existing default budget is 64 active owner leases. A full pool rejects a new owner even if a round would have produced only text. An existing valid owner can still reuse its lease. Registration reserves identity only. Queue storage and business Channels can remain lazy.
3. **Open.** Derive the batch ID with `ExecutionScope.batchID(forRound:)`. Open one Action batch for that owner. Recheck liveness after suspension. On partial failure, cancel and join only the work opened for this round, free its reservation and expose no live handle. An acquired root belongs to the owner until retirement, including after a failed opening. Never delete a shared lease as part of round rollback.
4. **Admit.** Verify the handle’s issuer, open state, input, owner generation and lease against the live scheduler entry on each push. Recheck after asynchronous preparation. A stale handle fails without reacquiring. A new lease requires a new authorized start. Assign per-call IDs, sequence and group information inside the ordered admission path.
5. **Retire.** Ending or cancelling a round retires its own boundaries and receipts. Leave sibling rounds and the owner root intact. Session cancellation, incarnation replacement or shutdown fences matching leases, rejects new admissions, joins work and then removes registrations. Fixed host sources retain their assembly lifetime.

```swift
// Public identity on the issued Round
let identity = (round.id, round.batchID, round.owner, round.inputID, round.rootChannelID)
let startedAt = round.startedAt
```

Keep metadata immutable and available to trusted native code. The owner already contains endpoint, incarnation and session ID. The root ID identifies the lease generation for correlation. It cannot authorize calls by itself. Do not project these values into prompts, allow XML to set them or let a caller reconstruct a handle from metadata. Keep publication identity and Agent-specific diagnostics on the Agent side.

Keep mutable state, sequence allocation, paired scopes, outstanding executions and Action settlement in one bounded runtime record. Resolve per-call business Channels on push. Attaching a list of possible business Channels to every round would duplicate the capability index and become stale. For example, rounds A and B of the same owner have different round and batch IDs, the same rootChannelID and independent settlement. Ending A must leave B able to push.

#### Direct calls and scheduled Actions

Use the existing System root and Shell as the two public entry points. `node.call` executes a Tool immediately without registering a root Channel or waiting for a scheduled phase. `round.push` uses the ordered Shell. The same installed definition and resource coordinator protect both paths.

~~~mermaid
flowchart LR
    Swift[Native Node] --> Direct[Direct execution]
    Agent[Authenticated Tool adapter] --> Direct
    Round[Shell Round] --> Scheduler[Channel scheduler]
    Direct --> Prepare[Prepare and validate]
    Scheduler --> Prepare
    Prepare --> Resources[Shared ResourceCoordinator]
    Resources -->|permit| Handler[Installed handler]
    Resources -->|conflict| Failure[Explicit failure before effect]
    Handler --> Result[Completion]
    Failure --> Result
    Result -->|direct| Caller[Swift caller or ToolResponse]
    Result -->|scheduled| Ledger[Action round ledger]
~~~

- **Actions.** Keep the scheduling, control and Action result contracts in FunctionContracts. Remove CallLane and the Tool batch protocol. ActionShell opens, ends, cancels and replays a single Action batch. Round results never include direct calls. Direct execution carries optional round correlation only for distinguishing concurrent requests. The direct port cannot schedule work. ActionsContainer supplies a package-only pair of Shell and DirectNodeExecuting ports to AgentRuntimeAssembly. ActionShell and AgentManager consume ActionScheduling. The router supplies the direct port to ToolDispatcher independently of Shell. Migrate the Agent execution and Writer fixtures with these bindings. A failure in a direct call leaves the Action batch intact. In particular AgentOutputRouter must reject an unauthorized Node request without cancelling any scheduled work.
- **Execution.** Move ActionExecutionCoordinator, ActionsAdmission, DirectExecutionDispatcher, ResourceCoordinator and shared Config into Support/Execution within ExecutionRuntime. Keep ExecutionBatches, Scheduling, Results and scheduling prompts in Support/Shell. Maintain a single admission gate and resource table per installation. Preserve existing authorized preemption, permits, deadlines, cancellation, shutdown and joined cleanup. Direct callers never join a scheduled wait queue.
- **Failure.** A conflicting unprivileged call throws ResourceError.busy before invoking its handler. Preserve typed native errors for cancellation, stale lease, unavailable resource, capacity and permission failures. ResourceError supplies the common report codes resourceBusy, permissionDenied and resourceUnavailable. Keep the specific reason in the report. Retain the existing scheduled resourceUnavailable terminal category and direct busy reply text. Authenticated Tool dispatch returns a correlated error response for the model or native caller. Agents controls recovery and further inference. Never replay a side effect on a receipt failure.
- **Agents.** Retain the owning producer's Tool tasks, per-round correlation, independent work and bounded transport. Seal Action admission as soon as ordered pushes finish, even with a blocked Tool. Only the current generation waits for its Tools and its Action settlement. Abort and shutdown cancel and join their owned work. AssistantGenerationTransport retains sibling Tool tasks until they have all finished, including when one Tool stops early. Remove branch-only controls and feedback from AgentCore, the router, Assistant and fixtures.
- **Acceptance.** Exercise blocked Tools during Action settlement and the inverse, missing or expired authority, direct versus scheduled contention in both directions, late admission, duplicate IDs, overlapping rounds, cancellation and feedback errors. Check resource release, one Action-only ledger and the model's Tool failure observation. Update the Actions, Execution, Shell, Contracts, Agents, Assistant, test and architecture guides, package membership, Xcode references and source checks. Keep the pending injection extension independent of this change.

#### External dependency injection

**Goal.** Keep the shared System root and business Nodes independent of the caller. A trusted host supplies optional protocol implementations at Shell registration. An Action declares the particular interface it requires with `@Inject`. Swift callers and the model supply only business arguments. A missing dependency fails the affected execution. Other Actions remain discoverable and executable under their usual permissions.

**Binding boundary.** [Dependencies](../../../MobileHarness/Actions/Support/Injection/Dependencies.swift) extends ActionShell with `register(credential:dependencies:)`. [ChannelBindings](../../../MobileHarness/Actions/Support/Contracts/ChannelBindings.swift) holds the restricted prompt transaction factory and service references for the lease. The [macro](../../../Macros/BehaviorDefinitions/BehaviorDefinitionMacro.swift) derives required slots from explicit provider paths. AgentTask, Speech and System install their caller-dependent declarations once. [AssistantInvocationPorts](../../../MobileHarness/Agents/Assistant/AssistantActionBindings.swift) binds writes to the original worker and invocation.

**Scope after the execution split.** Context commands run at ordered Shell admission. Scheduled work uses the root lease. A trusted producer can explicitly bind a restricted set of services to one authenticated direct call. A plain Node call supplies none. Native hosts may pass explicit dependencies to Node.call for that invocation only. ActionsContainer forwards them through CapabilityTree without changing Node identity, adding an owner or granting workspace permissions. Direct calls never inherit a root lease, prompt transaction or another invocation's service. Both paths validate required slots before resource acquisition and invalidate the generated invocation adapter on return.

#### Writer native tools and direct injection

Writer uses the provider's native function format throughout. A task must be able to ask for information or request completion without opening a Shell round. Move every declaration, localized schema, parameter check and executable function to Actions. Typed @Action methods can constrain string arguments through a literal values dictionary keyed by Swift argument labels. Generate the native enum schema and validate the same choices before invocation. Retire AgentLocalTool, WriterLocalTools, local translations, coverage exceptions and invented fallback paths. Keep historical stored paths unchanged.

1. In Actions/Support/Contracts, Injection, Execution and the BehaviorDefinitions macro, separate the invocation resolver from the scheduled lease. Bind explicit direct dependencies only on the trusted producer path in AgentOutputRouter and ToolDispatcher after owner and task validation. Keep parameters, history and media attachments free of service references. Use per-call ports bound to one live delegation, never a shared current delegate. Reject stale or missing access before effects. Preserve cancellation, direct capacity, resource contention and call identity.
2. Use AgentTask.update, AgentTask.finish and AgentTask.cancel for the caller’s work. Use System.send for questions and verified reports. Writer supplies the authenticated requester route, handles follow-ups and cancellation, and controls execution scope lifetime. No task operation has workspace or delivery effects. See [shared tasks](Assistant-Writer-Task-Routing.md).
3. Workspace.open, create, close and render coordinate the configured editing port and Web renderer. Expose .agent.workspace for the current assignment’s reservation, backend choice and attribution. Keep allocation retries, message attribution, preview barriers, partial window failure and workspace grants. Use the underlying services without recursively acquiring a Node resource. Vim.prepareInsert returns ArtifactEditPreparation from the same transaction as beginInsert. Writer owns image adaptation, content inference and streaming cleanup.
4. WriterToolProjection selects installed contexts and projects registered aliases across the appropriate layers. WriterToolRouting adapts real receipts. Preserve actionable localized diagnostics using workspace failure codes. Keep exclusive rounds, late-input checks and a single terminal model receipt after real work. Update control history, fixtures, the Xcode navigator references for both removed files, the source boundary check and installation tests. Reconcile MobileHarness, Actions, Agents, Writer, Workflow, macro and execution guides.
5. Verify the model-facing Writer aliases and schema localization, per-App prompt byte budgets, absent and expired bindings, native call correlation, workspace selection, Vim streaming, message recovery and finalization. Run engineering checks and simulator builds separately from model experiments.

**Register by module and inject by capability.** The host supplies at most one Agent provider and one Gateway provider for each live owner. Each provider is a small protocol implementation owned by the host. Registration reads Channel providers once. An authenticated direct call can separately supply an invocation provider with no access to the Channel or its prompt. A handler receives just its declared capability for the current invocation.

```swift
// Target public protocols in Actions.
public protocol AgentDependencies: AnyObject, Sendable {
    var prompt: PromptTree? { get }
    var workspace: (any WorkspaceControlling)? { get }
}

public extension AgentDependencies {
    var prompt: PromptTree? { nil }
    var workspace: (any WorkspaceControlling)? { nil }
}

public protocol GatewayDependencies: AnyObject, Sendable {
    var sender: (any PeerMessageSending & AnyObject)? { get }
}

public extension GatewayDependencies {
    var sender: (any PeerMessageSending & AnyObject)? { nil }
}
```

A host can use an existing owner-scoped adapter as the provider. It implements only the capabilities it offers. For example, an Agent that manages only a prompt needs no AgentTask, Speech or messaging setup.

```swift
let credential = try actions.registerOwner(self)
let prompt = try actions.root.makePromptTree(credential: credential)
let channel = try await actions.shell.register(credential: credential, dependencies: .init(agent: prompt))
```

Declare every optional property in the protocol itself and give it a default `nil` implementation in the extension. Swift dispatches through the protocol requirement when the resolver uses an existential. An extension-only property would always select the default. A conformer's property must match the optional requirement exactly. Test it through `any AgentDependencies` or `any GatewayDependencies`.

**Registration.** Keep `ExecutionOwner(endpoint:incarnation:sessionID:)` mandatory for lease lookup, cancellation, control and feedback. Injected services never authenticate the caller. The trusted host authenticates the producer before asking the Actions container’s registry to issue a credential. A host without an Agent can own a Channel through the same issuance boundary.

```swift
extension ActionShell {
    public struct Dependencies: Sendable {
        public let agent: (any AgentDependencies)?
        public let gateway: (any GatewayDependencies)?

        public init(
            agent: (any AgentDependencies)? = nil,
            gateway: (any GatewayDependencies)? = nil
        ) {
            self.agent = agent
            self.gateway = gateway
        }
    }

    public func register(
        credential: OwnerCredential,
        dependencies: Dependencies = .init()
    ) throws -> RootChannel {
        try install(credential: credential, bindings: dependencies.bind())
    }
}
```

```swift
// The host has already verified the producer and obtained this credential.
let channel = try await actions.shell.register(
    credential: credential,
    dependencies: .init(agent: agent, gateway: gateway)
)
let round = try await channel.start(roundID: roundID)
try await round.push(System.load(path: "Camera"))
try await round.push(System.send(agent_id: "writer", text: "Summarize the notes"))
let report = try await round.end().results()
```

At registration, `bind()` reads the ports once into an immutable binding and preserves their identities. Getters must return existing references without starting work. Convert the prompt to a restricted ChannelPrompt with the trusted candidate-view validator. A missing provider and a missing property both leave that individual capability unavailable. Later calls use the binding without consulting the provider again.

**Extending a provider.** To add an Agent capability, add a protocol requirement with a default `nil`, its typed slot and resolution overload, and the owner adapter that implements it. Extend the per-lease conversion once. Existing Shell registration calls and providers that omit the new property remain unchanged. The Action opts in with the full path of the new property. Keep the same rule for future Gateway capabilities. The macro recognizes the annotation independently of protocol names.

**Messaging.** The `gateway.sender` slot supplies the Actions-owned [PeerMessageSending](../../../MobileHarness/Actions/Tree/PeerMessageSending.swift) protocol. For Assistant, [the existing sender](../../../MobileHarness/Agents/Assistant/Workflow/AssistantChatTaskCommunication.swift) checks the live input and peer policy, correlates the interaction and dialog, and calls the Agent communication port. Gateway transports the message. Keep Gateway, AgentCore and Agents imports out of Actions.

```mermaid
sequenceDiagram
    participant A as System.send
    participant P as Bound GatewayAccess
    participant R as Agent sender
    participant G as Gateway
    A->>P: send(target, text)
    P->>R: PeerMessageSending.send with original input
    R->>R: Validate sender, target and interaction
    R->>G: Submit authorized task message
    G-->>R: Delivery report
    R-->>P: Confirm target delivery or throw
    P-->>A: Complete once or propagate failure
```

An accepted enqueue alone cannot complete this Action. Preserve the sender's checks for failure, rejection and delivery to the requested target. The peer's eventual work result follows the existing message protocol. Do not hold the Action open for that result. A failure delivering the Action receipt must never resend the message.

```mermaid
flowchart LR
    Host["Trusted owner and optional ports"] --> Register["Shell registration"]
    Register --> Channel["RootChannel and lease generation"]
    Channel --> Round["Round with original input identity"]
    XML["XML Action arguments"] --> Check["Installed Action schema validation"]
    Check --> Request["Business arguments"]
    Swift["Typed request factory"] --> Request
    Request --> Round
    Round --> Route{"Installed route"}
    Route -->|context| Tx["Ordered prompt transaction"]
    Route -->|scheduled| Queue["Business Channel"]
    Tx --> Resolve["Resolve declared protocols for this call"]
    Queue --> Resolve
    Resolve -->|present| Handler["Shared Action implementation"]
    Resolve -->|missing| Failure["Failed execution with no effect"]
    Handler --> Ledger["Round results"]
    Failure --> Ledger
```

**Explicit dependency paths.** Every injected argument spells out `.<provider>.<property>`, including capabilities with only one possible source. The full path selects the service. The parameter type checks the interface exposed to the handler. Local variable names have no role in resolution. Omit the redundant root type. The macro accepts exactly two named components with a leading dot and emits typed Swift expressions for validation and execution.

The registration value holds the optional providers. The contextual static members `.agent` and `.gateway` mirror those providers using typed path descriptors. Each leaf is a `DependencyPath<Route, Value>` with a distinct internal slot ID, an allowed route and the invocation-facing value type. A path contains no service instance. For example, `.agent.prompt` yields a staged `any PromptContext` even though the provider holds a `PromptTree`. Keep descriptor construction internal and define the paths once in Actions.

Two providers may have the same property name and protocol. This fixture illustrates how to request both without relying on parameter order.

```swift
@Action(name: "record")
func record(
    @Inject(.agent.logger) _ agentLog: any LoggerAccess,
    @Inject(.gateway.logger) _ gatewayLog: any LoggerAccess,
    text: String
) async throws {
    try await agentLog.write(text)
    try await gatewayLog.write(text)
}
```

Only `text` is a business argument. The two loggers are test fixtures. If the Gateway logger is absent, the call fails with `missingDependency` for `.gateway.logger` before either write. Never substitute a different slot of the same type.

**Action authoring.** Actions owns the protocols. The host supplies implementations. Generated adapters expose a narrow interface for the duration of the call. For example, a context command sees only its staged prompt, and a scheduled send sees a sender already bound to the original invocation.

```swift
public protocol GatewayAccess: Sendable {
    func send(to target: String, text: String) async throws
}

// In SystemActions. Retain the existing argument limits and validation.
@Action(name: "load", route: .context)
public func load(
    @Inject(.agent.prompt) _ prompt: any PromptContext,
    path: String
) throws {
    guard path.utf8.count <= 256 else {
        throw ActionArguments.ValidationError.invalidValue("path")
    }
    try prompt.load(path)
}

@Action(name: "send")
public func send(
    @Inject(.gateway.sender) _ gateway: any GatewayAccess,
    agent_id target: String,
    text: String
) async throws {
    let args = ActionArguments(["agent_id": target, "text": text])
    try await gateway.send(
        to: args.requiredString("agent_id", maximumUTF8Bytes: 128),
        text: args.requiredString("text", maximumUTF8Bytes: 65_536)
    )
}
```

Use the existing wire spelling `agent_id` even though Swift uses `target` inside the handler. In the generated request factory the argument label is `agent_id`. The injected values have no XML or provider Tool representation.

```xml
<load path="Camera"/>
<send agent_id="writer" text="Summarize the notes"/>
```

| Handler declares | Source and lifetime | Business arguments | Route |
| --- | --- | --- | --- |
| `@Inject(.agent.prompt) _ prompt: any PromptContext` | `agent.prompt` supplies a fresh prompt transaction for each command | `path` and optional `recursive` | `.context` for load and unload |
| `_ state: ActionStateContext` | Owner-scoped AgentTask.list | `text`, `summary` or `reason` | Scheduled or authenticated direct AgentTask.update, AgentTask.finish and AgentTask.cancel |
| `_ state: ActionStateContext` | Shared Speech.speaking | `enabled` and optional `wakeCondition` | Speech.setSpeaking |
| `@Inject(.gateway.sender) _ gateway: any GatewayAccess` | `gateway.sender` supplies a sender bound to this invocation | `agent_id` and `text` | Scheduled or direct send |
| `@Inject(.agent.workspace) _ assignment: any WorkspaceAssignment` | A reservation and attribution port for the active task | `workspaceID`, creation arguments or no arguments for render | Direct Workspace operations |
| No injected parameters | Installed playback service | `volume` | Existing direct and scheduled setVolume |

Pass the staged `PromptContext` directly to prompt commands. Only the container supplies ActionStateContext, outside injection. AgentTask and Speech use it to commit their own fields. The generated request contains business parameters only.

**Macro and request generation.** Implement `@Inject` as a parameter property wrapper `Inject<Value: Sendable>` with `init<Route>(wrappedValue: Value, _ path: DependencyPath<Route, Value>)`. The wrapper stores only the already resolved value. The generated call adapter uses the same typed path expression to resolve it. The `@Action` and `@Node` expansions must share the same parameter classification.

1. Partition the Swift signature into explicit `@Inject` parameters, existing runtime inputs (`FunctionInput` and `ActionExecutionContext`), and business parameters. Use only business parameters for `ActionParameter`, request factories, codecs, localization keys, XML, Tool schemas, prompt text and manifests. Keep object references out of serialized requests, snapshots, logs and receipts.
2. Require exactly the leading-dot provider and property on every `@Inject`. Diagnose a bare wrapper, abbreviated path, string, alias or computed expression in the macro. Generate `try scope.require(.gateway.sender)` for the send example. The scheduled scope accepts only scheduled paths and the context scope accepts only transaction paths. Swift checks that the member exists and the returned interface matches the parameter. Do not search by metatype, parameter name, string or fallback priority.
3. Resolve every required path before entering the handler. Reject duplicate full paths, optional or defaulted injected parameters and collisions with explicit wire declarations at build time. Allow distinct paths for the same protocol. An optional registration slot always corresponds to a required argument on the consuming method. Reject forged XML attributes and unexpected Tool keys through normal argument validation.
4. Add the explicit `route: .context` authoring option for synchronous System transactions. Retain the prohibition on async work, phase callbacks and `FunctionInput` inside a prompt transaction. Restrict the context resolver to transaction-safe types. Ordinary handlers use the scheduled resolver. The presence of `@Inject` alone never changes scheduling, control support or direct-call eligibility.
5. Generate a private list of required slots on the executable definition from the same classification. Derive the required slot IDs and resolver calls from the same ordered path expressions. Do not encode slots in `ActionDeclaration` or copy service references into a request. Use the existing Swift external label for business keys, including `agent_id`. Check both typed and explicit `parameters:` declarations. Keep method-specific validation such as task length limits and speaking wake conditions.

For the first migration the context resolver exposes only `PromptContext` for the staged transaction. The invocation resolver exposes `WorkspaceAssignment` and `GatewayAccess`. A declaration cannot read an undeclared slot through public `FunctionInput`. Keep the existing domain port definitions in FunctionContracts. Implement wrappers around the original input in Actions. The generated adapter calls `require`, then invokes the method with ordinary Swift arguments. No runtime reflection is needed.

**Execution and failure.** Determine the route from the installed declaration even when the dependency set is empty. Carry the validated lease and a restricted resolver through the existing Round, scheduled request and preparation path. Preserve it when rebuilding a prepared request. Keep `ActionExecutionContext` as correlation data and `attachment` for existing per-request payloads. Resolve on the current execution path without a new queue, ambient task-local caller, global registry or lookup by endpoint name.

| Condition | Required result |
| --- | --- |
| Omitted dependency at registration | Register normally. Keep the installed Action, its docs and its schema. Apply ordinary prompt selection, permissions and host availability rules. |
| Invalid owner, foreign prompt, stale lease, unauthorized route, schema rejection or full queue | Reject through existing validation and admission rules. A rejected push has no execution handle. |
| Valid admitted call lacks a required port | Produce `missingDependency` for the missing slot before external effects. Record one failed execution with effect `.notStarted`. The handle's `wait()` throws. Keep the failure distinguishable from denial, cancellation and a provider error. |
| Present dependency fails or is revoked | Propagate the original failure or cancellation. Preserve completed effects, join cleanup and never retry against another owner's binding. |
| Plain `node.call` | Use no implicit Channel or caller. Ordinary direct calls remain available. A context-only operation has no direct route. An otherwise eligible operation requiring an unavailable caller port fails locally. |
| Authenticated provider Tool | Preserve producer authorization and the direct receipt. Use the round ID only for correlation. Never acquire or borrow Channel dependencies, even if that same owner has an open round. An otherwise eligible Tool requiring a missing port returns a correlated `missingDependency` failure. |

For prompt commands, reserve the ordered result slot first. Missing prompt, failed command or invalid candidate leaves the selection and revision unchanged. A successful command commits once. The current manifest stays frozen. Explicit `prompt.load` and `prompt.unload` keep their existing local transaction path.

For scheduled work, distinguish **checking availability** from **using a service**.

1. Preparation validates the request and copies the required slot identifiers onto the in-process [PreparedAction](../../../MobileHarness/Actions/Support/Contracts/ActionsExecutionPort.swift) ticket without calling any adapter. The direct dispatcher checks these requirements against the explicit invocation binding or an empty binding before resource acquisition and discards an unusable ticket. Schema errors follow existing admission rules. A check implemented inside the business method remains an execution check.
2. Once admitted, check the live lease and all required slots in declaration order before [PhaseExecution](../../../MobileHarness/Actions/Support/Shell/Scheduling/PhaseExecution.swift) marks the phase running, reports a start or requests resources. An absent slot retires the admitted call once with `.notStarted`. Discard the preparation ticket. Do not wait on a busy device, preempt another writer or emit a start for that call. Check context commands at the equivalent point after reserving the result slot. No prompt is needed to identify their installed route.
3. Under the usual permits, revalidate the lease and cancellation before entering the generated handler. Bind the adapters to this invocation. A revoked binding is distinct from a missing slot. A failure after an effect starts must preserve the actual effect and any cleanup error. Preserve the existing obligations of closing phases.
4. Use `missingDependency` in the failure report, [ExecutionResult.Failure](../../../MobileHarness/Actions/Support/Contracts/ExecutionResult.swift) and [Agent ActionResult.Failure](../../../MobileHarness/Agents/Support/Core/Output/ActionResult.swift). Preserve it through [PhaseTerminal](../../../MobileHarness/Actions/Support/Shell/Scheduling/PhaseTerminal.swift), RoundGate, handle, terminal event, feedback and history. Identify the missing slot by its full declaration path, for example `.gateway.sender`. Never include the bound object or owner identity. A failed Action leaves sibling admission and settlement intact. Delivery and cleanup failures retain their throwing contracts.

**Example with no Gateway.** Register only `.init(agent: agent)`. Assume an authorized owner, a valid Camera path and working playback. The caller can submit all three requests without awaiting each individual completion.

```swift
let round = try await channel.start(roundID: roundID)
try await round.push(System.load(path: "Camera"))
let send = try await round.push(System.send(agent_id: "writer", text: "Hello"))
try await round.push(Speech.Playback.setVolume(volume: 0.5))
let report = try await round.end().results()
```

The report contains three ordered results, `succeeded, failed, succeeded`, and status `.partialFailure`. `try await send.wait()` throws for the missing Gateway. No message is sent. A subsequent round may start on the same Channel.

**Isolation and lifetime.** Bind an immutable set of references per live root lease. Repeating registration with the same owner, lease and identical slots returns the existing Channel. A changed slot requires closing the old Channel and registering again. Bind each PromptTree handle to one execution owner and require its credential to match the Channel. A shared stateless transport may serve multiple owners through separately authorized invocations.

Compare the underlying prompt and port identities, including absent slots, on repeated registration. A new wrapper around identical references can reuse the lease. A provider returning a different port cannot silently replace a live binding. Require reference identity at registration. Value-based services can use a stable host-owned adapter. Do not compare temporary wrappers or generated closures.

The current [AssistantActionBindings](../../../MobileHarness/Agents/Assistant/AssistantActionBindings.swift) can be rebound to another worker. A reference to that mutable holder alone cannot prove incarnation identity. Pin the authorized producer and its generation when creating each host adapter. Validate them at each operation. Replacing or clearing the worker invalidates the adapter. Never re-read the newest worker as the destination of an older invocation.

Keep one revocable reference per live lease. Each Round captures its generation and verifies it after suspension and before effects. Invalidate each invocation adapter at handler return, including failure and cancellation. An escaped adapter must reject later use. Retiring one round leaves sibling rounds intact.

On lease retirement, fence new calls and clear the live ports even if a completed Round or RoundResult remains reachable. Cancel and join outstanding work, including operations already using a port. Preserve the existing bounds on leases, rounds, queued admissions and replay. The owner controls the lifetime of its services and prompt. Never store a caller reference on a canonical Node.

#### Shared Speech controls

Speech.speaking is an installation-wide output gate. Speech.listening reflects the existing independent microphone policy. Keep both shared across roles, sessions and Channels. Keep AgentTask.list owner-scoped. Move speaking changes from ChannelBindings, ActionShell, Dependencies and ChannelState to the Speech Node’s own event. Remove the role-specific policy reader and writer from OwnerPersistence and AssistantInvocationPorts.

SpeechActionApp uses shared managed storage. SpeechTypes associates one Speech gate with the installed cell in ManagedState. SpeechPlayerCommands checks it for cached speech and saved files, including scheduled and direct work. Reject muted playback before native access. On closure cancel and join the single active playback, including a paused player. Queued operations check again at execution. Reopening permits new speech. Listening, capture, wake decisions and unrelated UI feedback retain their own policy.

AssistantSpeakingPolicy and AssistantChatLifecycle connect persistence and quiet episode effects once per Assistant lifetime. Restore the saved policy via Speech.setSpeaking, use the same Action for host changes and consult the shared State at normal Chat admission, dispatch and continuation. Preserve cancellation of the initiating audio without cancelling the model’s own round. Update AssistantChatPeerEvents and the output workflow. Agent storage is a restart snapshot. Synthetic fixtures must use a real shared policy and exercise the Action for changes.

Align the architecture, Actions Contracts, Injection, Shell, Speech and Playback, Agents and Assistant guides. Update the contract, execution, Agent context, Assistant and support tests and their guides. In BehaviorAssemblyTests verify that two sessions share listening consent and its revision, and that closing speaking leaves them unchanged. Verify owner-private AgentTask isolation, active and muted playback, wake and Chat admission, installation isolation, engineering checks and simulator builds.

#### AgentTask and installation-owned credentials

Use Actions/Tree/AgentTask for the renamed task App. Migrate the App entry, source paths in Package.swift, presentation, composition, bilingual catalogs and instructions, Assistant startup and XML examples, Writer projections and tool routing. Publish AgentTask.update, AgentTask.finish, AgentTask.cancel and AgentTask.list. Expose System.AgentTask and AgentTask as Swift aliases of one namespace. Preserve bare root commands, existing Writer tool aliases, Swift concurrency Task, persistence records, UI copy, peer protocols and recorded experiment inputs. Remove the retired App paths from live catalogs and fixtures. Update source-index checks and test installed names and XML.

Move OwnerCredential and its registry into ManagedState in FunctionContracts. ActionsContainer creates the registry with the capability installation, independently of execution configuration. The registry owns issuance, reuse, the 64-owner bound, observation invalidation, revocation and shutdown. It retains only installation identity and a weak lifetime check. ActionShell verifies issued credentials at registration and owns only scheduling and lease cleanup. Credential retirement fences access before lease cleanup. Channel closure preserves grants. Shutdown revokes all grants, including owners that never opened a Channel.

Pass the registry and direct executor through AgentRuntimeAssembly and AgentActionPorts independently of optional scheduling. AgentOutputRouter validates the producer on both sides of asynchronous persistence lookup. Perform the final validation and synchronous registry issuance on the AgentManager actor without yielding. Stopping the producer must prevent late grants and leave the stop observer responsible for retiring existing grants and leases. Bind OwnerStateAccess without capturing Shell. Writer reads private State and dispatches direct Tools with no Shell or Channel. Preserve scoped writes, stop, session cancellation, cleanup, stale generation checks and independent test installations. Exercise a direct-only Writer and an installation with no execution engine, foreign credentials, revocation, Channel reuse, XML and installation shutdown.

Reconcile architecture, Actions, Contracts, Injection, Shell, AgentTask, Agents, Writer, Assistant, support, source index and test READMEs. Verify with source-index checks, Swift tests, simulator builds, composition acceptance and offline Assistant tool tests.

#### Owner credentials and managed State

System and Speech must share values across callers while AgentTask isolates values by owner, without a mutable current caller. The old zero-argument readers and task and speaking injection slots cannot bind a value, its observation source and its writer to a single lifetime. Extend ActionMacros and BehaviorDefinitionMacro with explicit shared and owner State storage, a typed initial-value factory and a reserved ActionStateContext parameter. Exclude the context from every request format. Preserve computed shared readers. Bind managed fields to the installation, allocate instances lazily and commit validated changes atomically with one notification per changed value. A failed operation cannot publish a candidate. Keep the existing GlobalState capacity and shutdown semantics.

In FunctionContracts, the container-owned OwnerRegistry issues opaque in-process OwnerCredential objects after trusted host validation. Use registry membership and object identity, never a caller-selected owner string or serialized bearer secret. Bound live owners independently of root leases, reject overflow and foreign or revoked credentials, and revoke before cleanup. Closing a Channel ends its leases and subscriptions. Reopening with the same live credential preserves its private data. Retiring the instance revokes its credential. The type’s private State and prompt selection survive until installation shutdown. A new incarnation cannot use old handles. Keep the scheduler root ID separate from the owner credential.

ActionCapabilityDirectory owns a dedicated identity object per installation. In ActionShell and ManagedState, compare that object by reference for credential checks and projection binding. A retained credential must not retain the directory or its services. Keep generation UUIDs for Node references and lease UUIDs for scheduling. Update Contracts, CapabilityTree and the contract test guides. Exercise mismatched projections at issuance and private reads across installations in ActionDeclarationTests.

Use the same access check for Channel read, observe, PromptTree sampling, diagnostics and generated Action adapters. Check validity around suspension points. Anonymous Nodes can only access shared State. Authenticated direct Tools carry the credential independently of the root lease. Remove per-path reader switches, caller-supplied private prompt samples and the task and speaking slots from the injection API. Execution identity stays outside Inject. Preserve gateway, workspace and prompt transaction dependencies.

Update ActionsContainer, CapabilityTree contracts, FunctionInput, ChannelBindings, Shell, direct dispatch, System, AgentTask and Speech. Migrate AgentOutputRouter, ToolDispatcher, Assistant and Writer workflows, AgentPromptRegistry and runtime logs. Preserve durable task history, active input checks, Writer revision checks, host speech controls and wake behavior with scoped persistence and effect adapters. Only the host UI may aggregate tasks. The caller's AgentTask.list is private. Keep pre-round prompt sampling independent of scheduling. Update module and affected directory READMEs and the authoring guides.

Synthetic Agent fixtures assemble separate projection and execution catalogs. Pin the detached Shell to the producer's projection identity. ContainerExecutionFixtures must obtain an independent grant for its recording host and copy only the trusted persistence adapter. Live credentials must always match the issuing installation. Update Tests/Agents/Support and its README.

Use AgentTaskTypes.swift in the existing contracts target and update Package.swift. Add ManagedState.swift to the Xcode Contracts navigator group without a second compilation owner and align the project guide. Filter durable Task rows in Actions using the credential endpoint and session. Reject AgentTask writes to a read-only projection without a scoped writer. Bind the speaking policy once per Actions installation. Revalidate the producer after issuance and retire stale grants. When AssistantTaskActions or WriterTaskReports settles active work outside an Action, notify only existing observers for that owner through OwnerRegistry. Native policy changes use Speech.setSpeaking. Cleanup must never issue credentials or create State. The worker’s grant lookup must hold the manager, registry and producer weakly so it cannot extend their lifetimes. Cover this in ContainerContextTests and the workflow, support and Writer output guides.

Exercise two simultaneous owners, shared reads, independent observations, default creation, failed and unchanged writes, prompt isolation, typed direct calls, lease replacement, revocation, cross-installation denial and shutdown in Actions and Agents tests. Verify with the engineering checks, production composition acceptance and simulator builds.

### 4.3 Streaming XML into the Shell

Freeze the PromptTree publication before opening a round. It controls prompt content, sampled State, visible Tool schemas, decision history and usage credit. XML Action resolution uses exact canonical paths in the immutable installed Capability Tree. Loading, unloading and eviction change future prompt content only. An exact installed XML Action path loads the owning Node for future publication, even on argument rejection. Access does not sample State.

ActionCapabilityDirectory indexes installed Action declarations, generation-bound member references and paired paths once. ActionTreePrompt and ActionCallManifest retain the shared index independently of the rendered inventory. Use the existing verification and resolution path for required and unexpected arguments, scalar types, allowed literals and scope. The AgentCore CapabilityRegistry and AgentGenerator use this index for tree-backed XML only. AssistantPromptBinding attaches it to the round, including parked rounds. Preserve fixed alias registries, native Tool grants, internal grants, owner checks, dependency injection, resource admission and cancellation. AgentPromptRegistry credits only presented calls. Neither decoding nor authorization may walk the full tree per request or token.

Align the architecture, Actions directory and Shell guides, AgentCore, Assistant and context READMEs, bilingual instructions and rejection feedback. Cover hidden members, unknown paths, invalid calls, paired tags, immutable request snapshots, ordered automatic loads and dispatch with the directory and Agent integration tests. Align the default Assistant offline simulation while preserving dated evidence.

```xml
<Speech.Playback.setVolume volume="0.8"/>
<wait time="0.5"/>
<Expression.express emotion="smile"/>
```

A fragment ending at `<Speech.Playback.setVol` produces no Action. Completing the tag resolves the installed Action, checks its canonical member and argument schema, then produces a neutral ResolvedAction carrying the owner node reference, member identity, validated arguments, source span, call ID, sequence and optional group phase. Verify the live installation and execution grants again on dispatch. A dynamic request cannot provide its own owner or choose a Channel.

```mermaid
sequenceDiagram
    participant A as Agent workflow
    participant T as PromptTree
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
    D->>D: Resolve and validate against installed Actions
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
    S-->>A: Ordered Action results
```

The host adapter below wraps [AgentGenerator](../../../MobileHarness/Agents/Support/Core/Generation/AgentGenerator.swift) and the incremental [FunctionTokenParser](../../../MobileHarness/Agents/Support/Core/Generation/FunctionTokenParser.swift). `admit` handles the remaining routes in the table below. `RoundFailure` illustrates preserving both errors.

```swift
let publication = try await assistant.snapshot()
var decoder = try workflow.makeDecoder(publication: publication)
let round = try await channel.start(roundID: roundID)
do {
    let stream = try await model.generate(using: publication)
    for try await bytes in stream {
        for event in try decoder.append(bytes) {
            try await workflow.admit(event, in: round)
        }
    }
    for event in try decoder.finish() {
        try await workflow.admit(event, in: round)
    }
    let settlement = try await round.end()
    await workflow.track(settlement, for: round)
} catch {
    let failure = error
    do { try await round.cancel() }
    catch { throw RoundFailure(primary: failure, cleanup: error) }
    throw failure
}
```

The admission loop awaits each **admission** to preserve source order and backpressure. It does not await individual execution results or spawn an independent task per token. A full-duplex workflow can track a settlement while accepting another input. The workflow joins it before any continuation that requires that outcome. A sequential workflow can immediately call `try await settlement.wait()`.

| Decoded input | Agent-side handling |
| --- | --- |
| Complete scheduled Action | Resolve against the installed Action index and call `round.push(resolved)`. Validate each Action independently. |
| Group start or end | Preserve both boundaries, nesting and paired identity. Push the corresponding phase and reserve closing capacity. Count model usage on opening only. |
| Text | Flush sentence fragments in order. Apply the role’s text mapping, such as caption and speech requests. Route generated Actions through the same ordered branch without model usage credit. |
| Provider-native Tool call | Validate the frozen Tool schema. Use the existing direct Tool path with round correlation. Join its response in Agents before continuing inference. |
| System context command | Apply `load` or `unload` in emission order on the bound PromptTree. Reject selection mutation inside a scheduled group. Never enqueue it on a business Channel. |
| Unknown alias or invalid argument | Emit a bounded rejection receipt with no executable target. Preserve earlier admissions and follow the existing recoverable rejection policy. |
| Fatal malformed stream, incomplete group, capacity failure or interruption | Stop decoding, cancel the round and join cleanup. Record effects already committed. Never replay earlier device operations automatically. |

Keep the existing round and queue bounds. The [Assistant transport](../../../MobileHarness/Agents/Assistant/Output/AssistantGenerationTransport.swift) submits `actionsSubmitted` after the ordered Action queue drains and sends `roundFinished` after joining its direct calls. The [output router](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift) joins the Action settlement and delivers one correlated receipt. Saturation rejects admission explicitly. Cancellation joins outstanding work before retiring the owner.

### 4.4 Loading during a round

```mermaid
sequenceDiagram
    participant L as Model
    participant D as Decoder
    participant R as Round
    participant P as Bound PromptTree
    L->>D: Complete load tag
    D->>D: Check frozen manifest and scope
    D->>R: Submit verified Action
    R->>P: Stage load through the injected PromptContext
    P->>P: Validate candidate declarations
    alt Valid
        P-->>R: Commit and return receipt
    else Invalid
        P-->>R: Preserve prior state and report failure
    end
    R->>R: Record one ordered terminal result
    Note over D,P: Next request publishes the new selection
```

If the prompt shows only a Camera summary, the model can emit `<Camera.takePhoto/>` immediately. The installed declaration supplies the schema. The Shell still checks permissions, camera readiness and resource availability. If the model needs documentation or State, `<load path="Camera"/>` exposes them in the next request. Either command can appear first in a stream. Unloading Camera does not revoke execution authority. Revoking a grant takes effect immediately.

### 4.5 Execution obligations

- `node.call` performs direct Tools under the installed lifetime and rejects context-only commands. A native caller can change its own PromptTree explicitly. Provider Tool calls preserve their scoped authorization and receipt policy.
- `round.push` resolves business Channels from installed paths under the [Channel Tree rules](Node-Scheduling-Channels.md). Run context commands in admission order through the bound prompt transaction. Preserve source ordering, lexical groups, barriers and reserved cleanup.
- Caller intent and the installed [declaration route](../../../MobileHarness/Actions/Support/Contracts/ActionDeclaration.swift) are distinct. Existing `scheduled` and `context` routing describes Action dispatch. Direct Tool eligibility is checked separately. A single business handler can support both permitted paths.
- Reserve correlation before dispatch so an immediate result cannot outrun handle creation. An accepted submission that loses its caller during admission must be cancelled and joined by the adapter. A failed admission returns no usable handle.
- `wait()` returns the same settled result on repeat reads. Cancelling one waiting task detaches that waiter. Explicit `cancel()` requests execution cancellation and joins terminal cleanup. A completed execution retains its original outcome. Pause and resume return after acknowledgment. Unsupported controls fail explicitly.
- Reuse the existing execution ledger and admission limits. Reserve one completion per accepted execution. Do not add an unbounded global handle registry. Keep the settled result with the handle and retire ledger correlation after delivery. Closing an input cancels or joins every owned execution, including handles the caller dropped.
- A native caller receives the result through its requested completion path. It must not trigger a second model continuation, duplicate usage accounting or an extra peer message. External interruption requests still arrive via Gateway. An Assistant decision to interrupt itself acts on its own handles directly.

### Dynamic calls and model calls

```swift
let candidate = try system.node(at: "Speech.Synthesis")
guard let synthesis = candidate as? Node<Speech.Synthesis> else { throw NodeError.typeMismatch }
let status = try await synthesis.read(Speech.Synthesis.States.status)
```

Path lookup returns AnyNode for navigation and reflection. Recover the typed Node before native invocation. Provider calls use a package-only member binding after validating the request, owner, grant, attachments and route. The public interface accepts no raw caller identity or unchecked function name.

Provider-native Tools use their declared aliases and frozen schemas. XML calls use the installed Action index to verify the address, arguments and route before dispatch. A model cannot reach a native operation by spelling its dynamic path. Application-facing references use the existing stable domain identifiers. Resolve internal UUIDs only inside the authorized owner. Native Swift calls never count as model-selected calls.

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
let playback = try system.node(Speech.Playback.self)
let initial: Double = try await playback.read(Speech.Playback.States.volume)
let changes = try await playback.observe(Speech.Playback.States.volume)
defer { changes.cancel() }

for try await volume in changes {
    await display.showVolume(volume)
}
```

The explicit read above illustrates independent sampling. A subscriber that only wants the live display can skip it. Each observable State must supply an initial sample and a change source with an atomic registration boundary. Register and snapshot on the owner’s isolation domain or reconcile buffered changes against a monotonic revision. Ignore stale revisions. Maintain one latest pending update per subscriber after the initial sample. Do not poll unsupported readers. Return `observationUnavailable` for a read-only State without change support. Implement observable Speech listening policy and playback volume in the first migration.

Events have no initial replay. Subscribe before the triggering operation. Preserve the existing limit of 64 listeners per source, ordered capacity 32 by default and configurable capacities of 1–1,024. A latest-only stream retains one pending update. Ordered overflow terminates only the affected subscriber with an explicit error. A group accepts 1–64 distinct keys and one FIFO of capacity 64 by default, with the same 1–1,024 buffer range. Successful registration attaches all keys before returning. Roll back partial registration on failure.

```swift
let recognition = try system.node(Speech.Recognition.self)
let updates = try recognition.listen(Speech.Recognition.Events.finalResult)
defer { updates.cancel() }
for try await update in updates {
    await captions.apply(update)
}
```

The example uses a single typed subscription on the active installation. The installed Event source also supports grouped selections. The grouped API orders events by acceptance into one queue. Independent producers require a shared owner or revision to establish causal order. Run payload mapping on the reader outside producer locks. Always retain per-session, utterance and revision checks. Do not infer timing from the arrival order of separate tasks.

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
let detection = try system.node(Speech.Detection.self)
let recognition = try system.node(Speech.Recognition.self)
let input = try await workflow.bindSpeechInput(to: recognition)
let detectionID = try await detection.call(
    Speech.Detection.start(voiceActivity: true, keyword: true, soundDirection: true)
)
let recognitionID = try await recognition.call(
    Speech.Recognition.start(detectionID: detectionID, locale: "en-US")
)
let status = try await recognition.read(Speech.Recognition.States.status)
await display.showBufferedSeconds(status.bufferedDuration)

// On a graceful stop, keep the handler alive through final publication.
try await recognition.call(Speech.Recognition.stop(recognitionID: recognitionID, mode: "finish"))
try await detection.call(Speech.Detection.stop(detectionID: detectionID))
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
let synthesis = try system.node(Speech.Synthesis.self)
let audio = try await synthesis.call(Speech.Synthesis.synthesize(text: replyText))
do {
    let execution = try await round.push(Speech.Playback.speak(audioID: audio))
    await replyOwner.retain(execution)
} catch {
    let submissionFailure = error
    do {
        try await synthesis.call(Speech.Synthesis.cancel(audioID: audio))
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
| 3a. Shared index and Agent projection | CapabilityTree, AgentPromptRegistry, PromptSelection, ActionCapabilitySnapshot and ActionCallManifest | Build System once. Register sparse per-type references, preserve retention, support bounded discovery and prove publication isolation. |
| 4. Execution | [AgentExecutionPort](../../../MobileHarness/Agents/Support/Execution/AgentExecutionPort.swift), [AgentOutputRouter](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift), ToolDispatcher and [ActionShell](../../../MobileHarness/Actions/Support/Contracts/ActionShell.swift) | Adapt start, push, end, settlement and cancellation to existing Shell boundaries. Verify split XML, group ordering, model Tool receipts and overlapping rounds. Preserve exact owner and input identity. |
| 5. Observation | State readers, change sources, scope retirement and grouped Event subscriptions | Read, observe and listen use the same service instance with bounded delivery, cancellation and privilege checks. |
| 6. Speech input | [Speech](../../../MobileHarness/Actions/Tree/Speech/README.md), [VoiceInteractionBindings](../../../MobileHarness/Agents/SpeechPerception/VoiceInteractionBindings.swift) and [SpeechPerception](../../../MobileHarness/Agents/SpeechPerception/README.md) | Install before capture, retain acknowledgment semantics and prove isolation across restart and diagnostics. |
| 7. Speech output | [Assistant output](../../../MobileHarness/Agents/Assistant/Output/README.md), Synthesis, Playback and voice composition | Demonstrate independent production and playback, handle cleanup and interruption with no per-job Agent access to the queue. |
| 8. Cleanup and documentation | Agents root, scoped adapters, source guards, tests and technical READMEs | Remove superseded role dependencies and duplicate bindings. Publish evidence and audit model visibility. |

Update the linked implementation READMEs when their code changes. Also reconcile [architecture](../../../MobileHarness/README.md), [Actions](../../../MobileHarness/Actions/README.md), [Agents](../../../MobileHarness/Agents/README.md), [node authoring](../../../MobileHarness/Actions/Tree/README.md), [scripts](../../../scripts/README.md) and [tests](../../../Tests/README.md). Preserve existing deployment and dependency boundaries. No Gateway dependency belongs in the Node client.

### Integration details

Use the System root for Swift navigation. NodeMacro still supplies Requests, State and Event keys. In scripts/resources/index-action-apps.py, expose the empty-path root as System and nest App namespaces under that root. Offer each top-level App as a short alias of its System member. Use AgentTask for the task App to keep Swift concurrency Task unambiguous. Preserve child aliases on their declaring parents. Remove the Nodes wrapper and migrate ActionsContainer, PromptTree, WorkspaceActionApp, Agent callers and test fixtures. Where the UI alias shadows module qualification, use scoped imports or inferred UI types in CameraCoordinator and the affected presentation tests.

The generated aliases must resolve to the original namespace types, paths and cached instances. Preserve the wire contract for XML, Tool mapping, prompts and permission checks. Keep existing tags such as `<AgentTask.update text="Review"/>`, `<Speech.setSpeaking enabled="false"/>` and `<wait time="1"/>`. No System segment enters an address. Check the generator with scripts/checks/test_action_app_index.py and the runtime paths, State keys, identity and XML decoding with ActionAuthoringTests. Align scripts, Macros, Actions, Tree, Memory and contract test guides. Verify engineering checks and simulator builds.

 Preserve custom decoder inventories as dynamic arguments where the declaration is computed. Use an opt-in in-process result slot on FunctionReporting to carry original values alongside the existing receipt through PhaseExecution retirement. Bind native State readers in ActionStateSchema. Revoke container clients on suspension or shutdown, including a buffered initial observation. Foreground recovery issues fresh bindings. Expose a privileged directory child page of up to 128 localized summaries with a cursor bound to the installation, parent and language. Bound static catalog exports by combined UTF-8 bytes and omit State samples. Keep the index on ActionCapabilityDirectory and the alias lookup on CapabilityRegistry. Bind the Shell to the existing execution engine and the manager's checked acquisition closure. AgentOutputRouter retains feedback policy, input correlation and Action settlement. Carry the published member through FunctionRequest into ActionsContainer.prepare so the installation owning the binding checks its generation and canonical path. An independently assembled Tool registry cannot attest to an Action installation. Native Speech status methods return domain facts. A scoped synthesis adapter binds typed calls to the voice session's own provider and rejects retired queue generations. Avoid cross-owner cycles in ChannelTree when one owner's pending body or close would enter a shared descendant and block a peer opening needed to release that body. Keep lexically blocked work at its source root before shared forwarding. Preserve ordering on affected paths and allow independent siblings to proceed. Exercise the two-owner randomized nested schedule including seed 38. Validate using contract fixtures, source-index regressions and Agent routing suites.

### Unified invocation and retirement of duplicate entry points

Only Assistant generation may publish a scheduled Action. Bind each scheduled call to the live Assistant owner, input and round. Reject missing, expired and foreign rounds before acquiring a Channel or preparing an effect. Use ActionShell for all such admissions and remove ActionDispatcher and its project and script references. AgentGenerator keeps presentation text separate from executable function tokens. Count the pending playback and caption in the same source span. Assistant text preparation reserves an audio ID before scheduling playback. For immediate transfers of peer text, use literal sentence segmentation without parsing XML. Peer notices and immediate transfers send direct presentation Tools in order and join playback before releasing audio. Verify scalar volume and camera argument validation at the typed boundary. Submit captions and reply presentation on their ordered channels. Model XML context commands go through Round admission into the registered PromptTree. Native provider Tools, deterministic workflows, wake acknowledgement, perception, internal presentation and every other role use direct Tool execution. Tool calls retain the originating ID, native scalar types, attachment and completion policy. Never grant a private Tool to a model because a workflow uses it.

Move the hand-built Speech prepare, update and runDetection, Camera performAlbum and History readFull bindings into native Node declarations. Preserve private attachments, reply completion, resource rules and timeouts. Generate member metadata alongside the request factories in BehaviorDefinitionMacro. Reuse the declaration in AgentCore capability grants and project NodeRequest to the corresponding Tool or scheduled token at the role boundary. Keep untrusted external data validation and restricted argument subsets. Resolve dynamic provider calls against frozen schemas. Retire redundant path and parameter tables, obsolete envelope adapters and duplicate direct dispatch code. Migrate static Agent State consumers to generated State keys and reuse the installed reader. Preserve dynamic model projection and the acknowledged semantic input contract. Use one owner-typed NodeEventKey for the source, client and grouped selections. Remove duplicate Events namespaces and the ownerless EventKey. Retain string lookup only for explicit dynamic host inspection. State readers and directory projections share one bound source. Update the Actions, Agents, role, macro, execution and contract READMEs and architecture. Verify strict routing, split XML, audio and caption order, direct Tool feedback, typed State and Event access, cancellation and shutdown through the owning test suites and repository checks.

BehaviorAssembly must bind each function once in FunctionRegistry and derive both route descriptors from that definition. ActionsContainer owns installed routes. Index immutable descriptors by ActionIdentifier and route once per catalog revision. Reuse those positions for permission coverage, direct result checks and Tool dispatch. Remove the duplicate Action and Tool module registries, executor facades and request wrappers from Support/Call and Support/Contracts. Use FunctionContracts.ActionIdentifier for AgentCore permissions, tokens and execution feedback. Remove ActionPath and the redundant component conversions. Keep localized descriptions for private native members in the owning node catalogs. Project AgentCore tokens directly to FunctionRequest and FunctionInvocation in Agents/Support/Execution. Keep synthetic installation and mutable handler substitution confined to Tests/Actions/Support. Update project references and boundary checks to enforce the single production path. Cover the installed catalog and injected fixture paths.

### Source and ownership audit

Remove the host-specific BehaviorAssembly initializer and CapabilityModules.builtIn compatibility catalog. ActionsBusinessAssembly and BehaviorAssemblyTests must use CapabilityModules.install so missing, duplicate and unused bindings fail equally. Update the Actions README and catalog boundary guard. Preserve structured cancellation when the Assistant failure stream closes before the reader.

Inventory every Swift file in Actions and Agents against these boundaries. Record declaration, route evidence, owner and exceptions in docs/validation. Remove derived channel fields from ActionRegistration, InternalAction, CapabilityRegistry, ActionCall and new Assistant capability snapshots. Preserve existing history and actual execution diagnostics. Use AgentRuntimePorts and AgentRuntimeAssembly for the shared runtime contract and binding of peer and execution facilities. Capture one admission authority at construction. Keep Island publication separate from generic stream consumption. Update the project index and structural checks.

Keep one protocol-feedback submission on AgentExecutionPort, plus distinct caller-only and restricted internal Tools. Replace executeReturning in UnifiedCapabilityTests. Move receipt deduplication from AgentCore to ContainerExecutionFixtures. Route generation fixtures through AssistantGenerationTransport and peer fixtures through consumeOutputs. Remove the alternate round pump, unused subscriber overload and duplicate work pool from IndependentOutputWorkflow. Use one structured group with at most 128 concurrent deliveries. Exercise ordinary rejection and cancellation through consumeOutputs. Keep ordered Action admission and independent Tool completion with an empty publication map. Surface throwing transport failures even before a seal arrives. Cancel and join active admission and unsealed Tool work for the failed input without crossing session boundaries. Verify Action settlement, Tool joins, error propagation, cancellation, isolation between inputs, peer delivery and direct execution. Reconcile Agents, Support, Core, Assistant and test READMEs and review the numbered cleanup candidates individually.

### Assistant round lifecycle corrections

In AssistantChatWorker, AssistantChatGeneration and AssistantChatRoundFeedback, reserve a single cancellable opening acknowledgment before publishing roundStarted. Only matched, persisted start feedback permits Chat dispatch. An opening failure or cancellation releases the waiter. On fatal decoding, capacity or stream failure, send an AgentOutput.roundAborted event through AgentOutputRouter. AssistantGenerationTransport cancels matching admission and outstanding Tools. AgentOutputRouter joins Shell cancellation and delivers one terminal before the worker finishes failure handling. Retain completed evidence and both primary and cleanup errors. Keep recoverable rejections and ordinary Tool results on their current paths.

AssistantExecutionSession must surface delivery failures to the affected worker, including parked rounds, and keep unrelated work available. Fence queued Action admissions during abort. If the shared output reader itself fails, retire its producer through AgentManager to release waiters and join cleanup. Update isolated worker tests that previously started inference without a boundary receiver. In ActionShell only the Action seal waits for scheduled admissions. Exercise real Shell sealing with suspended admission, failed opening before inference, malformed streams after admission, cancellation and transport failure in GenerationRoundTests and the owning Agent fixtures. Update architecture, Assistant, Workflow, Output, AgentCore Output, Support, Execution, FunctionContracts and test READMEs.

#### Interrupting a sealed reply

An Assistant may finish submitting Actions while playback still runs. AgentOutputRouter cancels the endpoint before joining the round. In Actions/Support/Contracts, RoundGate must keep the interrupted settlement visible to its original waiter and independently acknowledge explicit cancellation after joining work, matching all admitted results and confirming delivery. A replayed CancellationError from that settlement alone must not turn a confirmed stop into a cleanup failure. Missing terminals, delivery failures and unconfirmed native cleanup must still fail. An interrupted seal must not open another batch. Preserve admission limits and the Assistant barrier until actual confirmation.

Exercise the endpoint-first ordering in Tests/Actions/Execution/AgentExecutionBoundaryTests, including repeated cleanup, settlement replay and a new round through the same AgentOutputRouter after interruption. Verify the Assistant continues queued input only after confirmed cleanup. Reconcile the Contracts and Execution test READMEs and the Shell guide for batch transitions.

### Shell-owned round results

ActionShell and ScheduledAction bind each logical admission to a round-local result slot before enqueue. ActionResultLedger records start and terminal facts at source, independently of receipt delivery and its retries. Roll back refused admission. Paired close shares the opening slot. Results belong to the handle, with no global history lookup. Reject duplicate identities, cap calls at ActionCallLimits.callsPerScope, and never report a complete round with a missing terminal.

```swift
let round = try await channel.start(roundID: id)
let events = round.events
let execution = try await round.push(request)
let settlement = try await round.end()
let result = try await settlement.results()
for try await event in events { consume(event) }
```

RoundEvent delivers started and finished in occurrence order, then settled after Action delivery and cleanup. Replay at most two facts per call and one settlement per stream. Limit simultaneous subscriptions to eight. Explicit cancellation joins native work and delivery and closes streams. Preserve execution failures in RoundResult.executions in admission order. Propagate settlement, delivery and cleanup failures through throwing APIs. Keep typed execution.wait() and settlement.wait().

AgentOutputRouter passes the ordered projection through the local round receipt. Preserve immediate evidence and playback effects, including on interruption. AssistantChatRoundFeedback and AssistantChatGeneration merge these facts with direct Tools, admission rejections and session-local operations in model order for history and reasoning. Remove the duplicate AgentRoundCoordinator. Update the project index, module architecture, Contracts, Shell, Agents Support, Execution, Core, Assistant Workflow and Output guides and the Actions contract and Agents core tests. Cover live events, rejected admission, repeated reads, paired calls, cancellation, out-of-order completion and parked rounds.

### Single direct Node entry point

Use the installed Node for native calls. The provider adapter binds a single authorized member and returns its original completion. Direct calls cannot mutate a role prompt indirectly. Use explicit prompt operations or push context commands on the role’s Round.

In AgentCore replace the path-based ToolCall and its conversion with an identified NodeInvocation holding the original FunctionRequest. CapabilityRegistry and ToolCallParser resolve provider JSON once against the frozen schema. Preserve ChatToolCall as provider data. In Assistant, Writer, Memory, ApplicationControl, SpeechPerception, VisionPerception and Island publication, carry generated requests through the existing bounded output stream or producer-bound AgentExecutionPort. Replace callTool and callInternalTool with one call interface and explicit delivery policy. AgentOutputRouter retains grant and lifetime checks. ToolDispatcher binds the client, awaits node.call and projects exactly one completion to the caller or feedback receiver. Validate the candidate role registry before committing the System transaction.

Update architecture, Actions and Contracts, Agents, role, Support, Context, Execution, Core and test guides. Migrate routing and fixture tests, enforce the entry point in the boundary check and exercise wrong-member rejection, native scalar retention, shared execution, failure results and round isolation. Record script and simulator results in the validation record.

### Assistant cleanup after direct Node migration

AssistantChatRoundFeedback requires the original round ID on every incoming model Tool receipt. Active and parked rounds must match the call and causal identity before persistence. Independent presentation exits through AssistantToolReceipts. Local rejections and System results receive the originating round at creation. Keep history reconstruction for older records. Prove that missing and foreign round IDs fail without consuming the correct receipt.

In AssistantChatWorker and AssistantChatContext remove unused prompt injection, the stored observations callback and the usesActionTree switch. Bind production to Action sessions at initialization. Only a fixed provider catalog supplied by a conforming State may run without sessions. Keep its native schema construction and synthetic photo enrichment in Tests/Agents/Support and Core. Derive speaking, task and signal behavior from the bound sessions. In AssistantChatGeneration keep protected image IDs local to request preparation, release the manifest and catalog on retirement and retain only required parked data. In AssistantChatEmission dispatch individual events directly, with no synthetic string return or single-item arrays. Update the Assistant, Input, Output, Workflow and test guides and the validation record. Cover duplex parking, native continuation, projection failure and the production tree path.

### Restrict execution and text adapters

Remove the unused enqueue, execute and control forwarding methods from ActionsContainer. Keep coordinator access and the execution port inside the package for assembly, Node clients and Shell. Keep dynamic observation, path-based State reads and Event subscriptions in ActionsContainer, ActionCapabilityDirectory and NodeEvent available to package inspection. Public clients use generated keys. Preserve the host configuration lifecycle and persisted settings.

Use generated Camera and Avatar requests in CameraCaptureWorkflow, CameraPhotoSession and ListeningActivationFeedback. Carry the original FunctionRequest through AgentCore ActionCall and ExecutionProjections. Restrict text constructors to package adapters and fixtures, preserve scalar types and member references, and still verify the complete XML attribute set against the frozen manifest before execution. Test both paths in ActionAuthoringTests.

Limit ActionFeedback to none and terminal. ActionResultLedger shares a single terminal value between round collection and reliable delivery. Preserve admission limits, cancellation, cleanup failures, retries, expiry and batch settlement. Exercise both policies in ActionLifecycleTests. Update Actions, Contracts, CapabilityTree, Shell, Camera, Speech, Agent Context, Output, Execution and test guides and record validation in the typed Node report.

### Host wake-name configuration

Use a generated host-only Speech.WakeName Node in Speech/Detection/WakeNameProfile.swift. Keep its private directory outside model discovery. Document the generated members in Detection/Resources/Speech.WakeName.xcstrings for both supported languages. In scripts/checks/test_action_app_index.py verify this private registration against its exact Detection source, native-only actions and dedicated bilingual catalog. Retain path-based ownership checks for installed Nodes. Document the distinction in scripts/README.md. Give ApplicationControl an editor client for open, close, beginEnrollment, cancelEnrollment, save, delete and setQuietTimeout. Return bounded native recording progress, validate the editor and run, and preserve three-take validation, persisted settings, WAV preparation, replacement and rollback. Publish observable typed profile and quiet timeout State after commit. The Speech owner retains acoustic templates and connects capture diagnostics and recognition to the same enrollment. Leave saved audio generation in the file producer because live synthesis reserves a transient playback handle.

AgentContainer and AgentRuntime bind the owner, a settings client in ApplicationControlUI and a read-only client in AssistantChatWorker. Use State for prompt identity, match validation, timeout and the final revision check before independent Speech.Playback.speak. Preserve interruption cleanup, session and capture checks, command routing and the Shell lifecycle. Replace profile callback injection in SpeechPerception and SpeechInputSession with the Speech binding. Update module, role, Speech, Detection, tree and test guides. Exercise read authority, observation, editing, recognition, reply reuse and deletion in VoiceTests and the Assistant listening and decision tests. Record evidence in the typed Node validation report.

### Shared Capability Tree and Shell

ActionsContainer exposes root and shell. One installation owns a reference-identity Capability Tree, its immutable directory, canonical Nodes and one ActionShell. Preserve isolated hosts. Retire ActionSession and input-owned shells. Generate a namespace lookup with the Action app index for shared typed and runtime navigation. Use stable references, paged children and bounded static export. Keep NodeClient as a restricted implementation binding for private Speech capabilities and member-scoped calls.

The direct dispatcher needs no caller identity for local Nodes. The Agent Tool adapter preserves trusted producer identity and attachments outside the Node. The root Channel supplies the owner and prompt for scheduled rounds. Reject foreign prompt bindings and stale leases before effects.

Move PromptSelection and PromptTree to Actions. Keep the startup footprint, incremental visibility and expansion counts, usage window, eviction, global variables, transaction rollback and immutable publications. Index visible children of collapsed ancestors to avoid scanning wide hidden branches. OwnerRegistry retains one selection per registered type. AgentPromptRegistry manages session handles, configuration and publication attribution. Keep state sampling outside locks and revalidate after it.

ActionShell owns bounded idempotent RootChannel registration per execution owner. RootChannel.start binds an input and opens a single Action batch. Round owns push, seal, events, end and cancellation, with bounded live admission, terminal replay, cleanup and reliable feedback. Retire stale registrations and keep cancellation scoped. AgentRuntimeAssembly injects the host Shell. AgentOutputRouter retains only correlation and producer policy. ToolDispatcher uses the trusted member binding. Keep detached fixtures isolated.

Update FunctionContracts, Actions, Agents, contextual and execution guides, the source index, project navigation and boundary checks. Validate installation identity, independent grants and selections, load/unload, stale calls and subscriptions, root reuse, cross-owner isolation, round settlement, Speech and Vision through contract, execution, Agent core and Gateway tests. Record engineering and simulator results in the validation report.

### Caller-independent Nodes and Channel-bound context

Supersede the input-scoped Node binding. Native Node calls, reads and subscriptions use an installation lifetime, with no Agent owner, task-local grant or implicit access to leases. DirectExecutionDispatcher retains validation, preparation, resource arbitration and cancellation. Keep producer validation, attachments and receipt correlation at the provider Tool boundary. Remove PromptTree.root and the generic ActionContext wrapper.

Register an owner with optional [external dependencies](#external-dependency-injection) on the shared Shell. Reuse requires the same live bindings. Reject cross-installation, owner and generation mismatches. RootChannel.start(roundID:) supplies round metadata. The trusted Agent adapter preserves the original input and batch. The macro excludes runtime inputs and injected protocols from the wire signature. System prompt commands stage changes on the bound tree and commit after validation. Direct invocation without a target fails.

Assistant emits verified XML context commands in stream order. AgentOutputRouter binds the producer's prompt through a narrow port and validates the frozen registry. RoundGate serializes commands with Action admission and records one result per command without a business Channel. Keep rollback, logs, cancellation, paired-call rejection, bounded replay and next-publication visibility. Update the macro, Actions, Shell, Agent output, execution, context, test and project guides. Verify ownerless calls, command routing, distinct prompt identities, invalidation, cross-role isolation, ordered results, simulator builds and engineering regressions.

### Actions and Agents interface audit

First audit Actions from FunctionContracts through composition and the shipped Nodes. In ActionShell represent admission with named execution, output and prompt result fields. Reuse the opening admission for a closing tag. Keep one ordered receipt per command. Remove redundant Round identifiers and unused business forwarding helpers. SystemActionApp owns context declarations. SystemActions owns the observable GlobalState and its set/unset handlers. Restrict transaction dispatch to Actions. Reject duplicate GlobalState bindings. Preserve the installed addresses, private native permissions and lifecycle validation.

Then migrate Agents. Carry ActionDeclaration.Route through registration, validation, generation and diagnostic records. Bind scheduled work to an authenticated producer with declared Action output, execution feedback and its own open round. Authorize context commands independently of whether the Channel supplies a prompt. Require the live prompt before mutation and report its absence on the individual execution. Keep provider Tool authority, attachments and resource grants at the trusted adapter. Do not enable new outputs for existing roles.

Use AgentPromptRegistry and AssistantPromptBinding for session handles and Channel integration. Use PromptTree.Configuration and PromptTree.Publication directly where the target permits. Remove test-only mutation, publication, directory installation and inspection paths from production. Use one installed CapabilityTree for typed Assistant and Writer State reads. Keep Writer's fixed Tool projection independent of prompt loads. Isolate diagnostic State reads per role. Preserve publication generation checks, language, usage attribution and cleanup.

Bind AgentRuntimeAssembly to the catalog and executionPorts pair from the same ActionsContainer. AgentOutputRouter receives the Shell and direct executor separately in that pair. An observation scope has neither port and rejects execution. Supply both ports explicitly in execution fixtures. Remove the unused raw Settings operations facade and obsolete foreground model query while retaining the Settings owner and its shutdown. Keep the external interruption publisher and its authenticated transport. Drop unused transport and history references from AgentRuntime, the unused Speech diagnostics dependency, the old source channel sentinel and the redundant playback context argument. Keep the session guard in VoiceSessionCoordinator. Inspect compiler diagnostics across Actions and Agent workflows for unused forwarding, synchronous calls and redundant effects. Preserve intentional lifetime captures, persisted settings upgrades and journal recovery. Project diagnostic readers directly from the role view without Markdown rendering. Reject reintroduction of independent trees and Shells in the Agents boundary check.

Update the application architecture, Actions, Tree, Contracts, Agents, Support, Context, Assistant and Writer guides, test fixtures, project references, file inventory and boundary checks. Audit all Swift sources and resources in both modules. Exercise route validation, owner and role isolation, typed State reads, frozen publications, stale lifetimes, ordered settlement and failure handling. Run repository checks and simulator builds and report untested acceptance separately.

#### Agents consumer cleanup

Check all role sources and packaged startup paths against the current Node, PromptTree, Channel injection and execution contracts. Keep the installed CapabilityTree shared. Preserve authenticated direct calls, resource contention feedback, per-role publications, the manager-issued root identity and Shell-owned settlement. The internal installation passes the catalog, Shell and direct port together from one ActionsContainer. Observation sessions provide none of them.

- AgentRuntimeAssembly and AgentOutputRouter must represent absent execution explicitly. Remove the detached engine, empty installation, ignored shutdown option and duplicate lifecycle paths. Keep peer communication and observation diagnostics available. Reject execution, controls and resource acquisition without an installation. Use the management port for lifecycle work. Share owner retirement between suspension and shutdown, with resource closure on shutdown. Remove unused platform imports from Assistant and ApplicationControl input and output adapters. Join only owned work on shutdown. Retain both errors when returning a newly acquired lease fails after owner validation or cancellation.
- In Support/Execution, dispatch the existing AgentOutput cases directly. Share the interpretation of terminal Agent controls with AssistantExecutionSession, AssistantChatEmission and AssistantGenerationTransport. Only agent.finished, agent.cancelled and agent.error: terminate inputs. Keep agent.historyError: as a recording failure and round abort as its own transition. Retire the Assistant-specific aliases, including the corresponding cancellation check in Speech/VoiceSessionCoordinator. Keep durable history decoding and current platform error mappings.
- Reconcile the Agents, Support, Execution, Assistant output and Speech guides and the affected fixtures. Cover observation rejection, unrelated control values, authenticated routing, cancellation and isolation in execution boundary tests. Record source checks and engineering and build results in the [source audit](../../validation/Typed-Node-File-Audit.md).

### External dependency migration

#### Injection source layout

Keep the public providers and adapters in [Support/Injection](../../../MobileHarness/Actions/Support/Injection/README.md). Compile it in the existing `Actions` target. The providers reference `PromptTree` and the adapters use the Node-owned protocols, so this layer sits above FunctionContracts. The [Support guide](../../../MobileHarness/Actions/Support/README.md) defines the surrounding target boundaries.

| File in `Support/Injection/` | Responsibility |
| --- | --- |
| `Dependencies.swift` | `AgentDependencies` and `GatewayDependencies`, their defaults and the `ActionShell.Dependencies` registration surface. Convert provider references to the neutral lease binding. |
| `ChannelState.swift` | Credential-checked prompt sampling. Typed reads and observations belong to RootChannel. |
| `Inject.swift` | Parameter wrapper and narrow invocation interfaces for workspace and messaging. Reuse the existing `PromptContext` contract. |
| `DependencyResolver.swift` | `DependencyPath`, the static provider paths and typed resolution for prompt transactions and scheduled calls. Create invocation adapters, check scope and invalidate them after use. |
| `README.md` | Public registration and authoring examples, lifetime rules and how to extend a provider. |

Keep the macro expansion in [BehaviorDefinitionMacro](../../../Macros/BehaviorDefinitions/BehaviorDefinitionMacro.swift), host conformers in Agents, and original business protocols with their Nodes. Extend the existing neutral Channel and invocation contracts in place. The lower targets see only slot identifiers, restricted ports and lease validity. They cannot import Actions or retain a module provider. Add `Injection` to the Actions source ownership check in [check-modelkit-boundaries.py](../../../scripts/checks/check-modelkit-boundaries.py), update [Package.swift](../../../Package.swift) exclusions for the shared source roots and README, and add the corresponding Xcode navigation group. Each Swift source must compile in exactly one target.

#### Implementation sequence

Implement the [injection contract](#external-dependency-injection) in dependency order. Keep the installation usable throughout the migration. Do not introduce a second scheduler, a new Agent session facade or a permanent compatibility registration API.

1. **Contracts and authoring.** Extend [ActionMacros](../../../MobileHarness/Actions/ActionMacros.swift) and BehaviorDefinitionMacro together. Keep `PromptTree` and public binding construction in the Actions target. Translate references once into neutral, generation-checked ports in FunctionContracts, following the existing `ChannelPrompt` boundary. The implementation of `dependencies.bind()` must preserve the original identity tokens across registrations. Keep the typed resolver in `Support/Injection`. Verify the target split and the protocol-default dispatch before migrating business handlers.
2. **Execution.** Update ActionShell registration, RootChannel, Round and RoundGate together. Carry the restricted binding through [ScheduledAction](../../../MobileHarness/Actions/Support/Contracts/ScheduledAction.swift), preparation and the [handler input](../../../MobileHarness/Actions/Support/Contracts/FunctionInput.swift) without adding it to the serialized Action envelope. Replace the early missing-prompt rejection in `Round.push(ResolvedAction)` and the prompt-dependent route test in RoundGate. Resolve both typed and dynamic requests against the installed route. Map `missingDependency` to a stable failure code and bounded diagnostic even on the context path. Never include object descriptions or private identifiers in errors.
3. **System first.** Use `@Inject(.agent.prompt)` for `load` and `unload`. Keep [SystemActionApp](../../../MobileHarness/Actions/Tree/SystemActionApp.swift) responsible for their receipts and PromptTree responsible for selection commit. Preserve direct selection edits and candidate validation in [AssistantPromptBinding](../../../MobileHarness/Agents/Assistant/Output/AssistantPromptBinding.swift).
4. **Caller adapters.** Route [AgentOutputRouter](../../../MobileHarness/Agents/Support/AgentOutputRouter.swift) through the same binding conversion while preserving the manager-acquired lease. Replace `hasPrompt` as an authorization test with the trusted producer's context-command permission and live round validation. Keep independent manifest checks. Migrate `send` with the existing peer adapter and delivery checks. Then migrate AgentTask and speaking one at a time, including each capability’s private reads, observations, events and writes. Preserve host settings and speech publication callbacks that share the current adapter. Remove caller-specific filtering and redundant ports from [business assembly](../../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) and [AgentRuntime](../../../MobileHarness/Agents/AgentRuntime.swift) only after their consumers move. Retire raw owner registration and update callers and fixtures in the same migration.
5. **Verification and documentation.** Extend [ActionAuthoringTests](../../../Tests/Actions/Contracts/ActionAuthoringTests.swift), [PromptTreeTests](../../../Tests/Agents/Core/PromptTreeTests.swift), [root declaration tests](../../../Tests/Actions/Contracts/ActionDeclarationTests.swift) and [ContainerContextTests](../../../Tests/Agents/Core/ContainerContextTests.swift) with NC-22 through NC-37, including [Agent execution boundary](../../../Tests/Actions/Execution/AgentExecutionBoundaryTests.swift) and [generation round](../../../Tests/Agents/Core/GenerationRoundTests.swift) coverage. Update the [macro guide](../../../Macros/BehaviorDefinitions/README.md), [contracts](../../../MobileHarness/Actions/Support/Contracts/README.md), [Shell](../../../MobileHarness/Actions/Support/Shell/README.md), [Agent context](../../../MobileHarness/Agents/Support/Context/README.md) and the owning module and Node READMEs when implementation lands. Record checks and build results separately from live transport and model acceptance.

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
| NC-21 | Exhaust the root pool, race cancellation with preparation and fail batch opening | Reject the new owner, permit reuse by a live owner, never resurrect a retiring root, and release every failed round reservation without cancelling siblings. Verify that pushing never reacquires a retired lease. |
| NC-22 | Generate requests for load, send and a fixture requiring two protocols | Only business keys appear in Swift factories, XML, docs, manifest and provider schemas. Forged injected arguments fail. Invalid injection signatures produce build diagnostics. Neither port is called if the second is absent. |
| NC-23 | Register an owner with no dependencies | Start and finish a playback round. Compare the installed catalog with a fully bound registration. Authorized typed and resolved load calls both return handles with one missing-dependency failure each. No mutation occurs. |
| NC-24 | Submit load, send and playback with an Agent and no Gateway | The three ordered outcomes match the example. The handle, event, feedback and report agree on the failed send. Reuse the healthy Channel. Repeat with a Gateway and no Agent to verify independent slots. |
| NC-25 | Interleave owners using the same canonical Nodes and different bindings | Prompt, task and policy changes, sampled State and observations stay with the correct owner. Peer replies retain sender, session and input. A native call inherits no caller ports. |
| NC-26 | Repeat registration, replace one binding and retire during preparation | Identical bindings reuse the lease. Conflicting references fail. After close and re-registration, old handles cannot call replacement ports. Joined cleanup releases old adapters even while results remain retained. |
| NC-27 | Reject a candidate prompt and fail a scheduled adapter after admission | Failed validation rolls back selection, variables and revision. Later valid edits affect only the next publication. Preserve the provider's failure, completed effects and cleanup independently of missing-dependency errors. |
| NC-28 | Send a forged owner, a stale request, an unauthorized context command and a malformed argument | Existing rejection and correlation contracts hold. A supplied dependency grants no new permissions. No adapter runs before authorization. |
| NC-29 | Run a native call and an authenticated Tool while their matching owner has a fully bound Shell round | Neither sees a Channel service. Context-only calls remain unavailable. A permitted direct fixture requiring a port fails locally or returns a correlated error. The Action ledger is unchanged. |
| NC-30 | Omit a dependency from an admitted Action requiring an occupied, waitable resource | Return `missingDependency` and `.notStarted` without waiting, taking a permit, issuing a start or touching an adapter. Release preparation capacity. A fully bound invocation follows ordinary resource policy. |
| NC-31 | Sample two owners before a round and observe Speech and AgentTask changes | Speaking is shared. Only the task owner sees its private AgentTask.list values and revisions. |
| NC-32 | Exercise send with a missing sender, a forbidden target, rejected delivery, successful delivery and failed Action feedback | No message on missing or denied access. Preserve the delivery error or confirmed receipt and original reply metadata. A feedback retry never sends twice. |
| NC-33 | Rebind the same Assistant holder across incarnations and retain old handles and adapters | Stale invocations cannot reach the new worker. A saved adapter fails after its call returns even on a live Channel. Retiring the lease frees its ports without losing replayable results. |
| NC-34 | Register a prompt-only provider, a full Agent provider and a Gateway-only provider using the same registration API | Through the protocol existential each supplied property resolves to the original object. Omitted properties resolve to nil. Load receives only a staged PromptContext. Neither module provider can be requested via `@Inject`. |
| NC-35 | Add a fixture capability with a default nil property and a typed resolver | The original provider and registration source still compile unchanged. An adapter implementing the new requirement supplies the capability. Only the dependent Action fails for an older provider. No new macro type-name branch is needed. |
| NC-36 | Bind Agent and Gateway loggers of the same type and name, rename local parameters, reverse declaration order and omit one provider | Each full path selects only its own logger. A missing path fails before either write. No service path or argument appears in the generated business schema. |
| NC-37 | Compile fixtures with a bare injection, a missing provider, a redundant root prefix, an unknown path, a string, an alias, a duplicate full path, a mismatched type or an incompatible route | Each invalid declaration fails to compile. Two distinct fully qualified paths with the same protocol compile successfully. |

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
