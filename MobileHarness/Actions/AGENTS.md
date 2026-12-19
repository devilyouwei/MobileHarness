# Actions development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and the README for each affected capability.

## Ownership

| Area | Responsibility |
| --- | --- |
| Module root and [Composition](Composition) | Execution root, explicit bindings, business services and public ports |
| [Support](Support/README.md) | Neutral function contracts, typed [injection](Support/Injection/README.md), invocation adapters, scheduling, resources and result ledger |
| [Camera](Tree/Camera/README.md), [Speech](Tree/Speech/README.md) and [AgentTask](Tree/AgentTask/README.md) | Camera transactions, media disposition, speech policy/playback/listening, shared agent task lifecycle and progress |
| [NexArm](Tree/NexArm/README.md) and [Bluetooth](Tree/Settings/Bluetooth/README.md) | Arm operations and feedback, peripheral discovery and connections |
| [UI](Tree/UI/README.md) and [Web](Tree/Web/README.md) | Generic Home GUI operations, web interaction and capture |
| [Expression](Tree/Expression/README.md), [Avatar](Tree/Avatar/README.md), [Device](Tree/Device/README.md), [Settings](Tree/Settings/README.md) | Independent expressions, conversational presentation, local host facts and native settings |
| [History](Tree/History/README.md), [Editor](Tree/Editor/README.md) and [Vim](Tree/Vim/README.md) | Record queries and updates, workspaces and files; Vim reaches Editor's workspace sessions only through `WorkspaceDraftAccess` |
| [Diagnostics](Tree/Diagnostics/README.md) | Read-only projections of operational facts supplied by their owners |
| [App bundles](Tree/README.md#static-resources) | Resource layout and localization contract |

Keep ActionsContainer limited to lifecycle and execution ownership. App factories and State bindings belong with the App. Composition supplies typed inputs and connects independent owners. Keep domain-specific public contracts with the owning Node. When callers require the FunctionContracts import, select that source in the manifest and exclude it from the Actions target. Each App owns its direct Tool result policy. Binding indexing and immutable descriptor projection belong in Support/Call. The installed tree, stateless directory queries, projection, State sampling, Markdown rendering and the call manifest belong in Support/Contracts/CapabilityTree. Keep caller state out of shared Nodes and the Capability Tree. Bind caller service references to the owning Shell root lease or explicitly to one direct invocation. Keep private subscriptions and session validation on the lease. The caller supplies configuration and holds a revocable PromptTree handle. Keep selection, load history, usage and measurements in the hidden System.prompt owner field. Bind prompts to the Channel credential and isolate anonymous handles. Agents decides which uses to credit. Never observe how a caller uses its context. Keep Shell independent of prompt presentation. Only Actions Apps declare public State schemas and context projections. Foundation SDKs supply typed values and usage counters; never restore a cross-module State registry. Do not add app type checks or app-specific state paths to the container.

## Execution contracts

Use host-projected workspace grants and injected resource controller identities. Keep role selection and authorization policies with the producer. Admit scheduled calls only from registered hosts or the matching live root lease.

- Place each function with the capability that owns its effects. Use its App root and the existing [catalog](Composition/CapabilityModules.swift). App members share the execution root. Keep per-function containers, service locators and lifecycle roots out of handlers.
- Use injected public ports. Keep Agents, AgentCore, Gateway and App out of Actions imports. Callers choose the selections that control model context. Preserve the FunctionContracts, ExecutionRuntime and CallRuntime target boundaries.
- Use one protocol-neutral @Action declaration for scheduled and direct invocation. Tool receipt policy controls delivery. The caller chooses ordering. The Shell schedules ActionCall on the supplied Channel and wait scope. Direct ToolCalls may overlap following admission. Both paths honor resource limits, cancellation and cleanup.
- The complete installed catalog is callable. Derive discovery from the owning Node’s annotations. Expose every bound @Action and @State on expansion, including members also invoked through internal Tools. Do not maintain a second visibility list. Derive XML context and native Tool schemas from the same localized declarations. Expose structured metadata, sampled values and the manifest from one snapshot of an explicit selection. Keep provider request serialization in Agents and ModelKit.
- Expose application-owned identifiers in model-facing State, attachments and Action inputs/receipts as stable, domain-prefixed decimal references (for example window_1 or preview_2). The owner allocates and resolves the same reference throughout its supported lifetime. Keep internal UUIDs in native or storage contracts. Preserve user content and external protocol identifiers verbatim.
- Document parameters, resources, execution budget and completion point. Keep argument preparation pure. Recheck live permits and business conditions during execution. State readers observe held facts and must not create services or start hardware.
- Let reader and handler errors reach the shared framework. Prompt sampling renders a State read error at its own path. Action results carry handler errors with their failure status. Keep error formatting out of individual Nodes.
- Distinguish admission, submission, completed effects and cleanup. Return actual data, propagate failures and preserve completed effects. Join finite work and cleanup. Preserve the primary failure when a later cleanup step also fails, including during suspension. Correlate receipts using the original callID, executionID and roundID.

## Authoring an app

Node `Instructions` are a scenario manual for the Node's business: the recommended flow, examples that combine its Actions and States, rules and anti-patterns. Do not repeat Action, State or parameter documentation, and keep generic mechanics in the System guide. Call forms, Channel scheduling and `wait` belong only to the [Shell prompt](Support/Shell/README.md#model-facing-prompts). Keep English and Simplified Chinese equivalent. Omit parameter and State field descriptions that the name already states; keep ranges, units and literals. The per-App prompt budget test in `Tests/Actions/Contracts` must stay green and budgets should be lowered when a guide shrinks.

[System](Tree/README.md#root-capability-tree) is the permanent root. App startup loading is caller configuration, never an app default. Declare root commands as instance methods in SystemActions; SystemActionApp supplies generated functions and the synchronous Round adapter. Context commands (`load` and `unload`) keep their declarations and argument validation in SystemActions and commit through the hidden owner field on both invocation routes. Place each shipped child Node and its Resources in the Tree subdirectory matching its declared path. Keep shared App services with the parent App. Derive the execution Channel from the owning Node path. Route eligible phases from their source root through the shared path prefixes. Apply the same FIFO and forwarded-phase start barrier at every Channel.

1. Prefer keeping App Swift files directly under `Tree/<App>/`; Each Node owns its Resources, including localization and optional workflow guides. Each App has one public root Node and ordinary implementation service classes. Editor.Files and the Settings children demonstrate explicit hierarchical Nodes; Album remains flat. The source index discovers a compiled entry ending in `ActionApp.swift`. Folder placement is a convention. Declare the stable App path once with `@Node(path:doc:)`. Expose local members directly as App.action and App.state. The root uses an empty path; its commands and States have bare canonical names. System is only the root heading and documentation catalog name. Child app paths start with the app ID.
2. Name each exposed method or property with a single local identifier. The complete address combines the node path and member name. An instance Action or State property declared in the class body contributes to the generated `nodeFunctions` or `nodeStates`. Private helpers and ordinary properties remain internal. State readers are instance properties or zero-argument methods on the owning Node. Do not register static Action adapters or caller-scoped media readers.
3. Expose common business operations directly. Opening a known photo uses its media ID. Content zoom belongs to the photo operation. Generic window input is a fallback when a semantic operation is absent. Register controls inside Home business windows with the GUI SDK and share handlers with touch. Keep generic window chrome and shared presentation primitives in UI. An Actions App owns its business-specific window renderer and controls. Register the renderer with WindowState and route user business requests through perception. Return business data or a failure to the requesting Agent. Captions, expressions, Toast, Home indicators and Island activities can deliver feedback across routes.
4. Use typed business arguments or decode FunctionInput before effects. Request caller-owned services with `@Inject(.provider.property)`. Declare a fixed or dynamic budget. Return the owner’s generated nodeFunctions and nodeStates from its CapabilityModule implementation. Maintain translations and the owning technical README. See the [macro design](../../Macros/BehaviorDefinitions/README.md).
5. Cover invalid inputs without effects, real completion, cancellation and resource conflicts in [Actions tests](../../Tests/Actions/README.md). Verify ordering through the [Shell](Support/Shell/README.md). Use the [execution lifecycle](../../docs/requirements/technical/Action-Execution-Lifecycle.md) for pause, resume and cancellation.

For example, [ExpressionActionApp](Tree/Expression/ExpressionActionApp.swift) validates Expression.setExpression and invokes its injected port. Its receipt completes when the base expression has been committed.

```swift
let expression = ExpressionActionApp(presentation: presentation)
let functions = expression.nodeFunctions
let states = expression.nodeStates
```

### Node template

Use one owner per path in a host assembly. Inject services when the host creates the owner. Store windows, tabs and long-running sessions in the owning business service using stable IDs. Selections belong to individual callers. Presenting or hiding a Node changes capability visibility independently of the lifetime of those business objects.

```swift
@Node(path: "Notes", doc: "Notes")
final class NotesActionApp: CapabilityModule, SelfContainedActionApp {
    static func modules() -> [NotesActionApp] {
        [NotesActionApp(store: NoteStore())]
    }

    private let store: NoteStore

    init(store: NoteStore) { self.store = store }

    @State(name: "titles")
    var titles: [String] { store.titles }

    @Action(name: "read")
    func read(id: String) throws -> String { try store.text(for: id) }

    var definitions: [ActionFunction] { nodeFunctions }
    var appStates: [BoundAppState] { nodeStates }
}
```

The [compilable Notes fixture](../../Tests/Actions/Contracts/NotesActionApp.swift) includes a child Node, shared document, native page and collaborative window. The generated index discovers this self-contained App. Its Sendable NoteStore publishes a synchronous titles projection. An App with external dependencies uses an owner-local typed factory returning ActionAppBinding. On iOS an installed App can implement AppSurfaceProviding to register its pages and windows. An owner can adopt ActionAppLifetimeProviding to contribute a retained worker and joined shutdown. Both count toward the container limits, and shutdown runs before host dependencies are released. The factory binds one App instance. Derive typed parameter names and optionality from the Swift signature. Preserve scalarArguments when forwarding a Tool call so the shared decoder can distinguish wire strings from native values. Inject FunctionInput alongside scalars when execution identity is needed. Let conversion errors propagate to the shared report. Keep range and permission checks at the capability owner. Typed Action arguments support String, Int, Double, Bool and optionals. For closed string choices use @Action values keyed by argument label to keep the generated schema and decoder aligned. Use one FunctionInput or [String: String] argument with explicit parameters for custom decoding. Encodable return values become a text or JSON receipt. A State property needs an explicit type with a known schema or a supplied schema. Use a no-argument instance reader for asynchronous shared image/audio State.

Each Node owns its annotated interface methods in its class body. Inject ordinary command/observation services and delegate business implementation to them. Such services contain no member annotations, generated catalogs or CapabilityModule conformance. Use @State(fields:) on reflected value structures as needed. Do not add a Module merely to split source files. Most Apps remain flat. [EditorActionApp](Tree/Editor/EditorActionApp.swift) owns workspace operations and delegates file operations to [ArtifactFiles](Tree/Editor/Files/ArtifactFiles.swift). [SettingsActionApp](Tree/Settings/SettingsActionApp.swift) owns direct UI observations and aggregates Bluetooth, Models and Provider. Each child binds its own handlers and State. Each root explicitly supplies childDefinitions and combines both owners' definitions/appStates; each owner uses generated nodeFunctions/nodeStates. Keep child Actions, States, implementation and scoped Instructions together. Child localization keys remain App-relative within the child Node's own catalog, such as Files.viewLines.doc or Bluetooth.connection.doc; discovery uses Editor.Files.summary or Settings.Bluetooth.summary. Do not fabricate States or expose native-only operations to make an example symmetrical. Folder layout remains a convention rather than runtime identity.

Use SystemActions as the root example. Expose instance methods and computed State properties. Supply installation-wide services in init and request caller services with a fully qualified two-part path such as `@Inject(.gateway.sender)`. System prompt commands declare `route: .context` and take ActionStateContext. Use `hidden: true` on an Action or State to exclude it from model resolution and sampling. Enforce runtime authority independently. Keep caller services out of business arguments and shared Node storage. Let the macros collect nodeFunctions and nodeStates. Do not hand-write per-Action definition factories or duplicate catalogs. Annotated root methods may delegate business execution to ordinary services; State readers use the uniform snapshot projection. The app entry chooses scheduling and State bindings. Use one owner per business lifetime; caller-local caches require caller-local bindings rather than shared mutable singleton state. Do not retain obsolete static adapters as compatibility APIs.

### App migration and shared API changes

All Apps follow the System instance declaration pattern while keeping their own business implementation and service ownership. Preserve stable capability addresses, effects, resource claims, cancellation and media behavior during migration. All model-facing app Actions use instance Node declarations. Private native attachment adapters remain ordinary implementation boundaries and are excluded from model discovery.

Before adding or extending a macro attribute, shared protocol member or common method, describe the concrete app requirement, why the current API cannot express it, and the proposed API change. Obtain explicit developer confirmation before making that extension. Continue independent app-local work where possible. Prefer existing interfaces and app-private implementation; do not expand the common API speculatively.

### Writing workflow instructions

Use the owning Node's Resources directory. Atomic documentation stays in one bilingual <Node>.xcstrings catalog selected by @Node.doc. A child uses its own unique table, such as @Node(path: "Editor.Files", doc: "Editor.Files"). Keep existing App-relative member keys; do not merge child explanations into the parent's table. Folder layout is a convention, and both @Node and guide headers declare identity explicitly.

A guide is optional. State-only observations or a simple atomic operation often need only their Node/Action/State descriptions. Do not create a file that merely lists members or repeats parameters. Shipped guides have explicit .en.md and .zh-Hans.md suffixes and matching scope headers. Keep translations equivalent; canonical paths, argument names, IDs and business literals must not be translated. Keep source-language engineering documentation English and Chinese text in localized product resources.

Write a concise task-oriented user manual for the model:

1. Start with the user's goal and the prerequisites that actually affect the next operation, such as opening Camera, selecting a workspace or establishing a connection.
2. Start each independent workflow with a top-level Markdown heading. Mark each Action reference with `[[canonical.path]]`. Give concrete argument examples in parentheses when they help. Whole sections are filtered by available functions and the display names come from the current projection. Keep optional capabilities in separate sections.
3. Describe which earlier result or user input supplies each dependent argument. Keep call serialization, wait syntax, lexical scope and invalid XML examples in the Shell guide. Literal file content and key notation remain business data.
4. Explain which States or receipts distinguish readiness, acceptance, completion and failure. Screenshots/preview/audio come through State media, not text encoding. Do not repeat field schemas or parameter tables.
5. Include task-specific recovery and cleanup where needed: reread stale references, refresh changed snapshots, handle missing items, save before closing, or stop an explicitly started control. Never invent IDs, claim unsupported functionality or imply that unload undoes business effects.
6. Prefer short task headings, a few useful steps and one concrete example per workflow. Avoid a compulsory template with empty sections, repeated load boilerplate or generic warnings. Keep cross-App guidance limited to the actual handoff.

The source-index regressions check Node-owned catalogs, language pairs, canonical Action references, illustrative argument names and matching bilingual scenario dependencies. These are static contract checks, not proof that a model will follow the guide. Cover exact-language selection, English fallback, child mounting and absence of the Instructions section in Actions reflection tests.

### Multimodal States

Use the [uniform State protocol](Support/Contracts/README.md#multimodal-state-interface). Keep images/audio as raw Data in app-owned snapshots and pair them with facts, stable media IDs, MIME types and optional descriptions. Do not put media bytes or Base64 into Instructions, JSON facts or Markdown. Ordinary State properties use Encodable values; a property returning MultimodalContextSnapshot must specify its State schema. For asynchronous reads use a no-argument instance @State method returning MultimodalContextSnapshot. Use computed State for shared media. Declare an immutable `StateField<Value>` with `scope: .shared` or `scope: .owner` for managed values. Use a required `ActionStateContext` parameter for writes to the same Node. Keep identity, values and credentials out of Inject and model arguments. Never select an owner in a handler. @Node collects both forms; use the same injected service as Actions.

```swift
@State(name: "screenshot", type: .optional(.image))
func screenshot() async throws -> MultimodalContextSnapshot {
    try await browser.currentScreenshot()
}
```

The injected browser in this example returns its stored observation. State readers must not initiate capture. Hand off the snapshot prompt from `ActionCapabilityDirectory.snapshot(_:)`: complete text through `markdown` and raw described media through `media`. Consumers do not need Action/State internals. Preserve granular readers and projections for optional inspection. Do not add a serialized State envelope or Base64 exporter. Agent/provider request construction is outside this module.

### Paired Action handlers

Register separate methods directly: `@Action(name: "wait", start: Self.startWait, end: Self.endWait)`. The macro derives accepted tag forms and builds the internal adapter. Supply pause and resume together when supported. Each callback takes one unlabeled FunctionInput argument; callbacks are async throws. Each method validates only the arguments it uses before effects. The shared parameter inventory describes all phases; unused extra arguments may be ignored. For instance Actions, use Self.method references; nodeFunctions binds them to the owning instance. The scheduler matches closing tags against the innermost opening of the same path and channel.

Keep scoped business values in private class properties, protected by an actor or mutex. Key them by ActionTagRuntime.current.owner, which is shared by the matching start and end. Resolve the current value through owner followed by reversed ancestors, filtering to keys owned by this class. Delete the inner key on end; subsequent reads resolve the outer value. Bound the map and reject overflow. Different sessions and channels must never share a single global current value. The owner must release retained values on failed opening and cancellation as well as normal end, and restore external UI effects when required. Pause/resume callbacks receive the original invocation and lexical context. The root wait Action needs no business value stack: its class owns timed opening validation, while the scheduler owns descendant joining.

### What the model sees

| Projection | Authoring contract |
| --- | --- |
| Node | In the named string catalog, supply `Notes.summary` in English and Simplified Chinese. The parent lists this summary beside the loadable path. Optional `Notes.doc` adds detail after loading. |
| Actions | Use `read.doc`, `read.parameters.id.doc` and `read.returns.doc` for optional prose. Parameter types, requiredness, return type, tag form and bound execution controls come from code. |
| States | Use `titles.doc` and nested `fields.<name>.doc` entries for explanatory text. Rendering returns a bound reader; the request owner can call sampled(view:) to include live values and typed media. |
| Instructions | Optionally provide Resources/Instructions.en.md and Resources/Instructions.zh-Hans.md, both starting with `<!-- path: Notes -->`. Omit guides when atomic documentation suffices. |
| Children | The installed tree lists the direct child paths and their localized summaries. Only loaded children expose their own members and guides. |

When adding, renaming, moving or removing a member, update the [App capability tree](Tree/README.md#app-capability-tree) or [System root tree](Tree/README.md#root-capability-tree). Derive each address from the owning Node and local member. Check the Node’s annotations, bound definitions, State readers and additional native adapters. Mark unannotated native adapters as host functions. Keep runtime availability conditional on host bindings.

Check discovery from the parent, exact and overlapping selections, sibling isolation, instance identity and request-language fallback. Check that absent installation services prune unavailable members. An absent caller dependency preserves the installed declaration and fails only the dependent invocation. Native-only handlers stay outside the model directory while remaining addressable through the execution catalog.

Markdown reflection renders an explicit `ActionCapabilitySelection` through the directory. Visible Nodes use recursive Markdown headings. An unexpanded Node shows its documentation, expansion status and available recursive Action/State counts. Counts follow host binding, never live State sampling; count each bound State reader once; start/end handlers and State fields do not add capabilities. Action attributes use one shared XML signature with optional markers, accepted values and documented constraints with canonical paths. All Actions support ordinary calls; paired calls are additional start/end behavior. Sampled States retain documented field meanings and hints for missing keys. Empty return values and controls are omitted. ActionTreePrompt.Options independently selects descriptions, invocation syntax, parameter details, returns, controls, State schemas, access labels, fields, values and instructions. Use sampled(view:options:) to include current State values and preserve typed attachments.

Use synchronous `directory.markdown(_:)` for directory metadata and await `directory.snapshot(_:).markdown` for current State text values. Call sampled(view:) when the request also needs image or audio attachments. State field names and explanations have independent stateFields and stateFieldDescriptions options. Fields and Parameters use nested Markdown lists.

## Sole public State ownership

Every model-facing State belongs to System or an App Node. Foundation capabilities expose native values or usage statistics, never another State tree. Bind existing owners without activating services during reads. Business observations belong to feature Apps; operational diagnostics belong to Diagnostics. Keep private Agent variables outside this surface.

Managed fields automatically publish changed commits. For an observable computed App State, attach the owner's ActionStateChanges source to the generated BoundAppState with observing(_:). Publish after committing the data read by that State. Share the same source across bindings only when they change together. Keep notification sources out of State readers and prompt metadata. [Observation contract](Support/Contracts/README.md#observing-installed-state)

Declare GlobalState as a shared StateField on System. Use the invocation context in set and unset. Only these ordinary Actions write the map. All roles and sessions share it. Use the common State renderer and preserve the canonical name and map schema.
