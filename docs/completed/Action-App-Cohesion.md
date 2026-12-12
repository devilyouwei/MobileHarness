# Action App ownership and composition

## Status and decision

M1–M3 closed on 2026-12-13 after the operator confirmed the final P5.5 device checks.

Design baseline recorded on 2026-12-11, including Editor, Vim and Web. The inventory below describes that baseline. Follow the [delivery checklist](../../MobileHarness/Actions/TODO.md#action-app-ownership-and-ui-integration) and [verification record](../validation/Action-App-Cohesion.md) for implementation evidence.

The Album window service owns its shared browser. Move the browser into Album with its rendering and lifecycle logic. Keep UIAlbumContainer as the typed media and manual paging SDK. Swift clients constructing an AlbumBrowser import Actions.

Keep the existing Actions target. Each built-in App should own its feature protocols, imports, service construction, Node bindings, resources and cleanup under `MobileHarness/Actions/Tree/<App>/`. Composition should connect independently owned services and control their lifetime. A change to a private service constructor should end at the App boundary.

The acceptance criterion is the production diff. After migration, adding a self-contained App using available inputs must require **zero handwritten Swift changes outside its Tree directory**. A new dependency between Apps, a new host capability, or a new package product has a wider scope. Each such change must identify the consumer and the specific integration point. Tests, documentation, project membership and packaging are tracked separately.

## Implemented interfaces

| Owner | Interface and integration impact |
| --- | --- |
| App discovery | A new self-contained App implements `SelfContainedActionApp.modules()` and returns its own instance type. The generated index supplies both the metadata and the factory metatype. New private dependencies, new Actions and nested Nodes stay in the App. |
| Connected Apps | Owner-local binding functions receive the services used by their App. Composition passes exports between named owners and orders dependent cleanup. A genuine new cross-App port still needs one explicit connection. |
| Lifetime | An App instance may implement `ActionAppLifetimeProviding` to attach a worker and shutdown callback to the same instance that handles Actions. The host enforces its worker and cleanup bounds, cancels retained workers and joins them during shutdown. |
| Pages and windows | `SettingsPages` and `HistoryPages` install startup routes. `AppSurfaceProviding` contributes runtime surfaces. Each installation binds a page and its optional menu entry, or a content kind with its renderer and lifecycle. A live route or window prevents retirement of the entire App scope. |
| Compatibility | The public binding-based BehaviorAssembly entries remain available. The defining module of App-specific views and AlbumBrowser changes to Actions. Feature UI clients use the owning App or its injected factory. Stable route IDs and existing Action addresses continue to work. FunctionContracts still owns the public shared draft and stream contracts. |
| Build boundaries | Tree factories and surfaces compile in Actions. Explicitly selected public contract sources compile in FunctionContracts. App-local Swift imports select visible symbols. New package products, app entitlements or platform permissions still require explicit target or host changes. |

### Final integration checks

The compiled App metatype supplies its Tool result policy with a completion-only default. Binding must discover this metadata through the generated index. Connected Apps attach window installation to their local binding, while a self-contained App can supply surfaces directly on its module. The production host collects both contribution sources, rejects duplicate owners and rolls back failed installation. The navigation State reader receives a main-actor snapshot closure limited to approved facts. Camera constructs its native album handler from the media store and vision export ports. Web constructs its browser and workspace renderer from the host UI, storage and Editor source reader. Verify the existing Tool policy matrix, private navigation State tests and production simulator composition after these changes.

## Where changes spread today

The [architecture](../../MobileHarness/README.md) distinguishes a source owner from a compiled target. The [Tree](../../MobileHarness/Actions/Tree/README.md) already owns annotated declarations, child Nodes and localized resources. Three separate mechanisms determine what reaches a caller.

| Mechanism | Current implementation | Consequence |
| --- | --- | --- |
| Discovery | [ActionAppIndexPlugin](../../Macros/ActionAppIndexPlugin/ActionAppIndexPlugin.swift) invokes the [generator](../../scripts/resources/index-action-apps.py). It sorts entry type names from `*ActionApp.swift`, excludes System and emits `CompiledAppIndex.apps` plus guide data. | A new entry can already be discovered without editing a registration list. Index order carries no dependency information. |
| Construction | [ActionsBusinessAssembly](../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) constructs services, connects callbacks, registers windows, supplies scene and shutdown work and exports [host bindings](../../MobileHarness/Actions/Composition/ActionsBusinessBindings.swift). | The root knows private construction details as well as genuine relationships between Apps. |
| Binding | [BehaviorAssembly](../../MobileHarness/Actions/Composition/BehaviorAssembly.swift) forwards individual parameters to [CapabilityModules.builtIn](../../MobileHarness/Actions/Composition/CapabilityModules.swift), which builds `ActionAppHost` and invokes each indexed factory. | The same new service can change two signatures, two forwarding sites and the host layout before its App reads it. |

For example, [VimActionApp](../../MobileHarness/Actions/Tree/Vim/VimActionApp.swift) only wraps `host.vim` when present. The root creates `VimWindowDirectory`, `VimService` and `VimPresentation`, registers and starts presentation, exports the insertion stream, then stops presentation and shuts down the service. Changing how Vim presents a window reaches the root even when the workspace and Writer interfaces stay identical. Conversely, adding an annotated method to an existing owner with sufficient inputs already works locally.

## Tree directory convention

The working tree has 15 Apps with 194 Swift files, 10 child Nodes and one System root with two additional Swift files. Five Apps have child Nodes. The other ten keep all Swift sources at their App root. All 26 Nodes own a Resources directory. A directory count alone hides the difference between Settings (4 root files and 22 under children) and Camera (25 root files).

### Choosing a location

1. **Identify the public owner.** Keep System at `Tree/SystemActions.swift`, `Tree/SystemActionApp.swift` and `Tree/Resources/`. Each App owns exactly one `Tree/<App>/<App>ActionApp.swift`. Its filename stem must match the indexed Swift type. Reserve the `ActionApp.swift` suffix for indexed entries and the existing System exception. The plugin scans recursively.
2. **Keep the public surface together.** The entry owns the root `@Node`, annotated instance methods and State readers, child definitions and aggregation of bound members. Delegate work to ordinary services. Keep a small factory alongside the entry. Extract `<App>Assembly.swift` when construction coordinates multiple services, native registration or shutdown. Place a small port beside its owner, grouping related App-wide ports in `<App>Capabilities.swift` when helpful. Import each library in the files that consume it. Avoid an App-wide imports file or a second dependency container.
3. **Use a child directory for an independently loadable capability.** Its path follows the declared Node, for example `Settings/Provider/` for `Settings.Provider`. Keep the child declaration, exclusive services, ports, commands, readings and resources there. The parent injects shared instances. A child never creates a second App entry. Use a descriptive type name such as `SettingsProvider` and retain existing valid names such as `ArtifactFiles`.
4. **Group private implementation by responsibility.** Start flat. Introduce a private directory when a cohesive group has its own algorithm, state, lifetime or adapter boundary that can be explained independently. Use names such as `Capture/`, `Engine/` or `Presentation/`. These directories add no Node, catalog, Channel, startup policy or load step. A service shared by several children belongs at their nearest common owner. Keep a single writer for mutable state. Avoid mandatory layers, empty folders and catch-all `Common/`, `Utils/` or per-App copies of Actions Support.
5. **Preserve Node resources.** Keep one globally unique `Resources/<full Node path>.xcstrings` per Node, with `System.xcstrings` for the root. Optional workflow guides come in matching `Instructions.en.md` and `Instructions.zh-Hans.md` pairs with the declared scope header. Keep private implementation groups free of Node resources. The [resource tests](../../scripts/checks/test_action_app_index.py) check the declaration directory and resource location against the path even though runtime identity comes from the declaration.
6. **Document the ownership boundary.** Each App README describes inputs, exports, shared instance ownership, child bindings, failure and cleanup. Link distinct technical designs to their own README. Document simple leaves in the immediate parent with a relative link. Keep names unique across the Actions target, including file basenames. Prefer `VimSession.swift` to a repeated `Session.swift`. Keep `*Commands.swift` for grouped operations and `*Readings.swift` for observation and reflected values.

### Example layouts

Expression illustrates a flat App. Vim illustrates a proposed combination of an existing child and private implementation groups. The example lists representative files. Small Apps can keep construction in the entry.

```text
Tree/
  Expression/
    README.md
    ExpressionActionApp.swift
    ExpressionCapabilities.swift
    ExpressionPresentation.swift
    EyeExpression.swift
    Resources/
      Expression.xcstrings
      Instructions.en.md
      Instructions.zh-Hans.md
  Vim/
    README.md
    VimActionApp.swift
    VimAssembly.swift
    VimService.swift
    VimSession.swift
    Resources/
      Vim.xcstrings
      Instructions.en.md
      Instructions.zh-Hans.md
    Files/                         public Vim.Files
      README.md
      VimFiles.swift
      VimFileSearch.swift
      VimFileTree.swift
      Resources/
        Vim.Files.xcstrings
        Instructions.en.md
        Instructions.zh-Hans.md
    Engine/                        private editing algorithms
      VimMachine.swift
      VimKeys.swift
      VimEditing.swift
      VimExCommands.swift
    Presentation/                  private window integration
      VimPresentation.swift
      VimSurfaceModel.swift
      VimWindow.swift
```

### Inventory and proposed changes by App

Counts include Swift sources only. The first number counts files directly at the App root. The second counts all Swift files in its subtree, including the root. Child names describe current public paths. Other directory names in the proposal describe private implementation groups.

| App | Root / total | Current children | Proposed ownership |
| --- | ---: | --- | --- |
| Album | 5 / 5 | None | Keep catalog readings, library commands and window operations flat. Bind the media port locally. Trace the native `Camera.performAlbum` route before considering a change of owner for `PhotoAlbumService`. |
| Avatar | 12 / 12 | None | Keep caption, gaze, feedback and indicator commands at the root. Group conversation presentation, its controller, spectrum and tone adapters in `Presentation/` where they share presentation lifetime. |
| Camera | 25 / 25 | None | Keep the coordinator, runtime ports and assembly at the root. Group photo and video workflows and sessions under `Capture/`, preview and pose projection under `Preview/`, and persistence, output and native album handling under `Media/`. Keep one coordinator for capture admission and resource handoff. |
| Device | 9 / 9 | None | Keep the native projection and topic readings flat. A new observation belongs alongside the existing power, clock or network readings. |
| Diagnostics | 7 / 7 | None | Keep `DiagnosticsSources` and read-only projections flat. Bind supplied observations without starting their producers. |
| Editor | 8 / 11 | Files | Keep `ArtifactService` and its assembly at the root. Group workspace storage, catalog, export and recovery under `Workspace/`, window integration under `Presentation/`. Keep the parser and file edits in Files. |
| Expression | 4 / 4 | None | Retain the flat layout above. Use it as the small-App factory pilot. |
| History | 11 / 11 | None | Group query, full reads, read requests and adapters under `Reading/`. Keep mutation ownership, presentation binding and shared ports at the root. |
| NexArm | 28 / 28 | None | Keep the control service and shared arbitration at the root. Group connection state, Bluetooth recovery and workflow under `Connection/`, planning and motor execution under `Motion/`, and tracking session and policy under `Tracking/`. Keep Settings.Bluetooth as the public settings owner. |
| Settings | 4 / 26 | Bluetooth, Models, Provider | Preserve the three child directories. Construct each child's private adapters there. The parent binds shared settings observations and coordinates cross-child workflows. |
| Speech | 16 / 18 | Detection, Playback | Move `SpeechPlayback.swift` and playback-specific ports into Playback. Move the `AudioDetection*` group and `SpeechDetectionOperation.swift` into Detection. Keep the shared voice coordinator, execution endpoint and listening policy at the root. Preserve the root's native diagnostic route. |
| Task | 3 / 3 | None | Keep the entry, journal and transition logic flat with a single foreground task lifetime. |
| UI | 5 / 10 | Island, Navigation, Toast | Preserve all three children. Keep common window execution and presentation interaction at the root. Child-specific adapters stay with the corresponding child. |
| Vim | 17 / 20 | Files | Use the layout above. Move machine extensions, text, pattern, navigation, layout and insertion algorithms into Engine. Keep session ownership and draft commits with the service. Files retains file search and tree operations. |
| Web | 5 / 5 | None | Keep the browser and workspace renderer flat initially. Separate renderer construction from browser construction in local assembly. Introduce a private rendering group only if rendering acquires multiple independent implementation files. |

### Directory migration checks

Start with Speech, where existing child directories already cover the proposed moves. Use Vim to validate private grouping alongside a public child. Then address Camera and NexArm separately. Apply the remaining changes only where the stated ownership boundary holds. New authored directories require the repository approval described in [section 3](../../AGENTS.md#3-obtain-approval-before-adding-directories-or-modules). This proposal creates none.

- Compare the indexed App type list, declared Node paths, resource tables, guide scopes, installed members and Channel paths before and after a move. In particular, `Vim.Files` must still load and `Vim.Engine` must never appear. Verify the same result for partial bindings and native-only handlers.
- Check Xcode source membership, SwiftPM inputs, relative README links and script references with every move. The boundary checker reads specific paths including `Speech/VoiceSessionCoordinator.swift`, `Camera/CameraExecutionEndpoint.swift` and `NexArm/NexArmActionController.swift`. Update affected checks in the same change and retain their assertions.
- Verify that a private implementation file cannot accidentally become a second indexed App. Cover duplicate entry stems and misplaced Node resources. A directory move must preserve actor ownership, service identity, cancellation and teardown. Extracting logic from a large service requires separate behavior tests.

## App-owned interfaces on the UI SDK

An App may offer a native page, a collaborative Home window, both, or neither. The surface determines who may interact with it. The [existing interaction rule](../../MobileHarness/README.md#two-ui-interaction-paths) determines who handles an operation. These are independent decisions. A page can issue business commands, and a window can handle a purely local gesture.

| Surface | Local presentation | Business interaction | Agent access |
| --- | --- | --- | --- |
| Navigation page, pushed detail or page sheet | The user controls routes, focus, forms, sheets and dismissal. The host owns stack identity and transition receipts. | Typed requests go to the responsible perception Agent. Authorized operations use the same domain service as other callers. | Allow approved contextual facts through `UI.Navigation.current`. Exclude page controls, screenshots, draft fields and route changes from Agent input. A business update may refresh committed data without overwriting a draft. |
| Home window | The host owns bounds, focus, z-order, visibility and transitions. The App owns content, selection and explicit collaboration state per instance. | Human commands and authorized Action or Tool calls converge on the same owner for the same target. | Expose selected semantic commands and State. Allow GUI input only on explicitly registered, current window controls. Preserve human-only confirmation where required. |
| System surface | Home, the navigation stack, window chrome, global notices and Island hosts remain available to the system. | Apps submit scoped presentation requests. The host arbitrates and reports actual delivery. | A notification cannot grant control of the underlying page. |

Follow the [manual navigation requirement](../requirements/Manual-Navigation-and-Agent-Interaction.md). Navigation currently covers Home windows. Keep the user's route intact when an Agent requests a window behind a page. Report unavailable input or deferred display accurately, offer a spoken result when appropriate, and require a fresh visible surface before GUI input. A headless domain command may proceed if its own preconditions permit. Page-specific alerts belong to the page. A collaborative prompt belongs to its window and must expire when its target closes.

### Where to decouple the current implementation

| Current dependency | Proposed change |
| --- | --- |
| [UIContainer](../../MobileHarness/UI/UIContainer.swift) creates feature containers and preinstalls Album. [ApplicationRootView](../../MobileHarness/UI/Root/ApplicationRootView.swift) switches over Settings, Album and records routes and selects Camera and Web content. | Keep system composition, reusable rendering and scene policy in UI. Move feature layouts, form behavior, local copy, view models and business adapters to the owning App incrementally. Preserve system-owned Home and onboarding policy. A feature page can embed a reusable SDK view. |
| [NavigationState](../../MobileHarness/UI/Root/NavigationState.swift) supports `appPage:App.Page` and page factories. Built-in routes and menu links still have dedicated code. | Pair the page factory with a user-visible entry supplied to a permitted host location, such as a settings section. Use stable IDs, localized labels and deterministic ordering. Registration alone grants no navigation authority. Preserve existing route IDs, back gestures, accessibility, overlay state and appearance confirmation while migrating. |
| [WindowState.register](../../MobileHarness/UI/Components/Window/WindowState.swift) reserves camera, web and artifact kinds. [Editor](../../MobileHarness/Actions/Tree/Editor/Presentation/EditorPresentation.swift) and [Vim](../../MobileHarness/Actions/Tree/Vim/Presentation/VimPresentation.swift) already register renderers. [Business assembly](../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) separately enumerates several lifecycle handlers. | Have each App assemble its renderer, kind, instance policy and optional per-instance lifecycle together. Install them through separate UI and [execution](../../MobileHarness/Actions/Tree/UI/WindowExecutionService.swift) ports in one rollback scope. Migrate reserved kinds individually with their native readiness rules. Retire each root branch and reservation together. |
| [UIActionApp](../../MobileHarness/Actions/Tree/UI/UIActionApp.swift) provides window operations, snapshots and component input. [Navigation observation](../../MobileHarness/Actions/Tree/UI/Navigation/UINavigationObservation.swift) reaches the full UIContainer. | Keep `Tree/UI` as the generic Action adapter. Inject narrow window operations, approved navigation facts and surface access. Keep content-specific commands with the App. Restrict read-only observers to snapshots so they cannot push routes. |
| [ApplicationControl](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationSettingsRequests.swift) resolves a human window request to `windowID` and invokes `UI.window`. | Preserve this convergence for managed window operations. Map feature buttons and Agent commands to the same validated operation where semantics match. Keep local gestures responsive and retain policy in the responsible role. |

### Dependency direction and installation

The UI target stays independent. Actions already imports UI. App-specific SwiftUI views can live under `Tree/<App>/` and consume public UI components. Keep platform-specific views behind the existing iOS compilation conditions. The [UI SDK](../../MobileHarness/UI/README.md) owns generic request transport, renderer and page signatures, native presentation facts, accessibility and rendering receipts. Keep model schemas, Shell types and business lifecycle protocols outside UI. Views receive immutable projections and typed intent closures. Domain services must remain usable without constructing a view.

Use an App's existing `Presentation/` group for small surfaces. For an App with substantial independent interfaces, use `Presentation/Pages/` for routes and sheets and `Presentation/Windows/` for collaborative content and control bindings. Child-specific views live beside the child. Shared components graduate to UI only when their API can be expressed without feature policy. Keep interface strings separate from model-facing Node documentation. Verify resource packaging and locale switching before moving UI strings out of the UI bundle.

The host supplies restricted installation ports at composition time. An App contributes only the surfaces it owns. Validate duplicate destinations, menu entries, renderer kinds and lifecycle bindings before exposure. On the main actor, register factories and lifecycle handlers before making menus or commands available. Record undo operations after each successful registration. Roll back on failure. During retirement, stop new admissions, settle outstanding requests, drain windows and page references, then unregister. Refuse ordinary removal while an instance or route remains live. Scene hiding and Agent unload preserve business lifetime.

For a new feature using existing policy, host slots and SDK capabilities, the production diff should stay inside its App. New permissions or a new role workflow may also require Agents or App wiring. Keep Agents, Gateway and App imports out of Actions. A view must never manufacture an Agent identity. When an Agent invokes a registered control, preserve its originating authority through dispatch. A synthetic tap must never become proof of human consent. Reject unsupported controls when authority cannot be preserved.

### Shared state and concurrent control

| State | Single writer | Readers and identity |
| --- | --- | --- |
| Committed business data | App service or existing repository transaction owner | Views and Action State project the same committed revision by domain ID. |
| Collaborative session | App session owner | Human and Agent address the same session by an authorized window-to-session binding. Several windows may share a document while keeping separate selections. |
| Window presentation | [WindowState](../../MobileHarness/UI/Components/Window/README.md) | Both paths observe the same `window_N`, mode, frame and presentation revision. UUIDs stay internal. |
| Private interaction | Individual page or window view model | Preserve unsubmitted edits, keyboard focus, credentials and private selection locally. Publish only fields needed for the collaborative task. |
| Caller context | Each Agent | Keep loaded Nodes, selected context, grants and caller-local editing identity scoped to the caller. Sharing a window never merges Agent sessions. |

Use the existing typed intent path for touch and the installed Action or Tool path for Agent calls. Both carry the authenticated source and resolve the same target before the effect. Share validation, admission, cancellation and result semantics. Preserve distinct permissions and per-source scheduling. Local rendering should observe the committed model directly. Model State remains a bounded projection of it.

For example, a user selects photo B after an Agent inspected photo A. A command targeting the inspected selection must verify the selection revision or explicit asset ID before applying its effect. Reject a stale target and return enough information to refresh. Never silently apply the operation to B. Revalidate after suspension before commit. A window revision protects presentation, while an asset or draft revision protects business data. Keep the existing [capture checks](../../MobileHarness/Actions/Tree/UI/PresentationInteraction.swift) for scene, navigation, window and snapshot freshness. Closing and reopening the same content invalidates old controls and pending confirmations.

Define conflict policy per operation. Coalesce transient observations where appropriate. Serialize conflicting writes through the owner with a bounded admission policy and visible rejection. Reuse the installed execution limits. Distinguish accepted work, committed business results and confirmed presentation. Avoid duplicate dispatch through both a semantic command and its equivalent button. Preserve separate cleanup and primary failures.

### Migration pilot and acceptance

1. Start with [Album](../../MobileHarness/UI/Album/README.md). It already has a Settings page and a Home browser. Share media identity and committed library changes. Keep the page's selection and scroll position private. Share window selection and zoom between touch and Agent. Trace the native Camera album route before changing media ownership.
2. Verify that one App can install and retire a page, menu entry and collaborative window without feature branches in UIContainer, ApplicationRootView or central lifecycle lists. Use Editor and Vim as registration references. Migrate Web next and Camera after validating preview geometry, visibility, recording handoff and native completion. History owns the native record layouts under its Presentation directory. App supplies the Assistant, Writer and artifact query ports from their domain owners. Keep the existing typed UI record values and paging helpers usable by those ports.
3. Exercise both input paths against one window, two windows on one document, stale snapshots, concurrent edits, hidden Home, close during an operation, registration failure and scope replacement. Verify the same committed result, one effect per accepted command, independent page drafts and explicit stale or busy failures. Verify that Agent input cannot navigate, inspect private fields or approve a human-only prompt through a generic control.
4. Update the [UI guide](../../MobileHarness/UI/AGENTS.md), [Root](../../MobileHarness/UI/Root/README.md), [UI Actions](../../MobileHarness/Actions/Tree/UI/README.md), [ApplicationControl](../../MobileHarness/Agents/ApplicationControl/README.md), feature READMEs and overall interaction diagrams as each boundary changes. Record native touch, accessibility and scene acceptance separately from Swift tests.

## Swift and build constraints

- A Swift file can import the libraries it uses. Inside one target, `internal` is module-wide, `fileprivate` is file-wide and `private` follows declaration scope and same-file extension rules. There is no directory access level. Prefer private implementation details, narrow initializers and explicit ports. Review or source checks must enforce sibling boundaries that the compiler cannot see. [Swift access control](https://docs.swift.org/latest/documentation/the-swift-programming-language/accesscontrol/)
- [Package.swift](../../Package.swift) assigns Tree and Composition to Actions. A new external product still needs package resolution and target dependency declarations. Review Xcode linkage, resource inclusion, platform availability and permissions where applicable. An App-local `import` cannot grant target linkage or restrict another file's imports. [SwiftPM Target](https://docs.swift.org/swiftpm/documentation/packagedescription/target/)
- The generated array stores heterogeneous `any CompiledActionApp.Type` values. A shared callable factory needs a uniform signature. An associated `Dependencies` type alone gives the loop no way to construct a different input for each element. Keep typed construction at the owner and erase only the assembled contribution. The Node macros already bind members on one instance. They need no knowledge of sibling services.
- A separate target per App could enforce imports and visibility. It would require extracting authoring facilities consumed from Actions, arranging access to generated declarations, importing leaf targets into an aggregator and revisiting resource bundles and tests. A leaf importing Actions while Actions imports that leaf would form a cycle. Defer target splitting until a concrete isolation or library requirement justifies that work.

## Contract placement

Classify each declaration by the lowest compilation boundary its consumers require. Record direct consumers, exported signatures, conformances and test fixtures before moving a public type.

| Consumers | Required owner | Example |
| --- | --- | --- |
| One App and its children | App directory, with the smallest usable visibility | [ExpressionPresentationCapability](../../MobileHarness/Actions/Tree/Expression/ExpressionCapabilities.swift), [ArtifactCapability](../../MobileHarness/Actions/Tree/Editor/ArtifactService.swift) and [WorkspaceRendering](../../MobileHarness/Actions/Tree/Web/WorkspaceRenderCommands.swift) already live with their features. |
| Sibling Apps within Actions | The provider publishes a narrow port alongside its implementation. The consumer receives the port at construction. | Editor owns draft consistency. Vim consumes draft access. Neither service should construct the other. |
| App or Agents consuming an Actions-owned feature | Owner-local exported interface where the consumer already imports Actions. Composition adapts it to the documented host surface. | Keep the Editor and Vim streaming outputs distinguishable in [AgentHostBindings](../../MobileHarness/Agents/AgentHostBindings.swift). |
| A lower target or a consumer restricted to neutral contracts | [FunctionContracts](../../MobileHarness/Actions/Support/Contracts/README.md), independent of Actions and all foundations except the permitted system libraries | Function input, execution engine, capability descriptors, State schemas, receipts and resource contracts. Preserve [ExecutionRuntime and CallRuntime](../../MobileHarness/Actions/Support/README.md) dependency direction. |

Editor owns [WorkspaceDraftAccess](../../MobileHarness/Actions/Tree/Editor/WorkspaceDraftAccess.swift), its snapshot and conflict value, and [ArtifactStreaming](../../MobileHarness/Actions/Tree/Editor/ArtifactStreaming.swift). Vim uses the draft port and Writer consumes the stream. Both sources compile in FunctionContracts to preserve qualified names and clients that import only that target.

## Proposed assembly flow

Use the existing index for discovery and the existing `BehaviorAssembly(capabilityModules:rootFunctions:)` initializer for catalog construction. Between them, distinguish Apps that need only common inputs from Apps whose services participate in explicit host relationships.

1. **Prepare inputs.** The composition root receives live foundation and host ports after startup. Restrict common inputs to stable, reusable capabilities such as application language. An App needing a dedicated service declares its own typed inputs. Keep SDK containers, optional feature fields and stored service lookups out of the common factory interface.
2. **Build connected owners.** Composition calls owner-local factories in dependency order, passing typed inputs directly. Each owner creates its services once and returns bound modules, any typed exports and lifecycle work. Composition wires exports to named consumers while their types are still known. A private dependency change affects only the factory. A new connection requires one explicit wiring change.
3. **Collect installed contributions.** Use one indexed pass. For connected Apps, consume the prepared contribution keyed by the indexed metatype's `ObjectIdentifier`. For self-contained Apps, invoke the indexed local factory with common inputs. Distinguish an intentionally disabled binding from missing required wiring. Reject duplicate, unconsumed or mismatched contributions before publication. This temporary table holds completed modules and lifecycle work only. Handlers cannot query it. Release it after assembly.
4. **Publish once.** Build the catalog from the resulting modules and the existing System functions. Preserve native-only bindings, bound State readers, localized guides, child requirements and canonical paths. Keep System session handling and Agent selection outside feature factories. Generate the installed tree and execution bindings from the same instances. Static metadata queries must never allocate live services.
5. **Own lifetime.** ActionsContainer retains the assembled owners and coordinates scene changes and shutdown. Run UI work on the main actor and preserve actor isolation and Sendable guarantees across callbacks. Register cleanup as each resource is acquired. Await readiness or retain and join a startup task. On failure, cancel and join started work and unwind acquired resources in reverse dependency order, recording primary and cleanup errors. Close admission and join Shell work before releasing business dependencies. Repeated stop must be safe. Hiding a page never releases a live service.

The proposed factory change addresses the inability of `modules(using:)` to construct and retain an App with private dependencies and cleanup without expanding `ActionAppHost`. A possible minimal interface is an internal factory taking common inputs and returning a throwing, actor-isolated assembly result with bound modules and lifecycle callbacks. Connected owners expose their own typed factories separately. Confirm the shared interface under the [Actions development guide](../../MobileHarness/Actions/AGENTS.md) before implementation. Preserve existing public callers during migration. Avoid runtime reflection, global registration, string-based dependency lookup and new macro attributes.

### Worked migration for Editor, Web and Vim

The existing callbacks create a construction-order problem. Editor needs a source-window reference that may come from Vim, Vim needs Editor's draft, and Web needs Editor's saved source. Constructing whole Apps in alphabetical order cannot satisfy those relationships.

| Stage | Local responsibility | Explicit connection |
| --- | --- | --- |
| Prepare | Editor prepares workspace storage and source presentation. Vim prepares its window directory. | Export a read-only source reader from Editor and a window lookup closure from Vim. Neither starts editing. |
| Bind Web | Web creates the renderer and owns its windows and scene handling. | Inject the source reader. Return close and description callbacks for workspace lifecycle events. |
| Bind Editor | Editor constructs one draft service and its Files child. | Connect deletion and description events to Web. Prefer the matching Vim window reference with Editor as fallback. |
| Bind Vim | Vim constructs its service and presentation, registers platform-specific handlers and owns startup. | Pass Editor's draft port and the prepared directory. Export the same service's insertion stream to Writer. |
| Stop | Vim joins presentation and editing before Editor releases the draft. Web remains available through dependent cleanup. | The root orders owner cleanup and reports failures. Release prepared storage and window references last. |

Keep generation conflicts, editor identity, write leases and render evidence with their existing owners. Preserve separate [Editor](../../MobileHarness/Actions/Tree/Editor/README.md), [Vim](../../MobileHarness/Actions/Tree/Vim/README.md) and [Web](../../MobileHarness/Actions/Tree/Web/README.md) addresses. This split resolves the callback dependency without a second workspace, an implicitly unwrapped service or a mutable global.

## Delivery milestones

Track phase completion in the [Actions TODO](../../MobileHarness/Actions/TODO.md#action-app-ownership-and-ui-integration). Keep each phase independently reviewable, runnable and verifiable. Record evidence and unresolved failures in [validation](../validation/README.md). Follow the existing [source-built App design](../requirements/technical/Action-App-Packages.md) for discovery and the [manual navigation requirements](../requirements/technical/Manual-Navigation-and-Actions.md) for page interaction.

| Milestone | Phase | Exit criteria |
| --- | --- | --- |
| M1 App ownership | P1 Source layout | Complete the [App inventory review](#inventory-and-proposed-changes-by-app) and [directory checks](#directory-migration-checks). Keep file moves separate from behavior and assembly changes. |
| M1 App ownership | P2 Local assembly | Exercise Expression and the [connected workspace group](#worked-migration-for-editor-web-and-vim), then migrate remaining owners. Pass the local edit, App discovery and lifecycle checks below. |
| M2 UI SDK and collaborative windows | P3 Surface registration | Install and retire a page, menu entry and window through the existing host. Demonstrate rollback after partial registration and rejection of removal while in use. |
| M2 UI SDK and collaborative windows | P4 Shared control | Pass the [Album pilot](#migration-pilot-and-acceptance) with both input paths. Show that one accepted command has one effect and that stale targets, hidden windows and private page controls are handled correctly. |
| M3 App migration and regression coverage | P5 Feature migration | Complete the batches below. Verify each replacement and remove superseded registration and execution paths in the same batch. |
| M3 App migration and regression coverage | P6 Final verification | Update development guides, templates and boundary checks. Demonstrate a self-contained App with a page, a window and an Action using existing SDK capabilities without edits to shared production code. Complete integrated checks and record native acceptance separately. |

For integrated verification, explicitly disable concurrent Swift Testing cases during the engineering phase when fixture deadlines depend on scheduler availability. Retain both existing test phases and every failure result.

Complete M1 first. P3 and P4 can be designed in parallel after P2. Use one Album pilot to verify both phases before expanding to P5. P6 consolidates the checks and documentation maintained throughout migration.

### P5 migration batches

| Batch | Owners | Verification before retirement of prior bindings |
| --- | --- | --- |
| 5.1 | Album | Complete the pilot's production cutover. Verify independent page selection, shared window selection and the native media request route. |
| 5.2 | Editor, Vim, Web | Verify multiple windows, shared drafts, render evidence, restoration and joined cleanup. |
| 5.3 | Settings, History, Diagnostics | Verify manual navigation, private forms, typed replies and ownership of record queries. |
| 5.4 | Avatar, Expression, Task | Verify feature presentation, producer identity and completion through shared system surfaces. |
| 5.5 | Camera, Speech, NexArm | Verify native resource handoff, cancellation and shutdown separately on relevant devices. |

Review Device and other observation-only capabilities during P1 and P2. Add a surface migration only where a feature actually owns a page or window.

## Migration and acceptance

1. Capture the installed catalog, State paths, native bindings, localization and lifecycle traces for representative full and partial hosts. Characterize actual absence behavior per App. Vim returns no module without its service. Editor still constructs a Node and conditionally supplies definitions. Web binds page, UI and workspace inputs independently.
2. Pilot a simple App such as Expression, then migrate the connected workspace group. Exercise production assembly and direct module injection. Migrate remaining Apps by dependency group. Remove superseded host fields, forwarding overloads and duplicate cleanup after callers migrate. Preserve supported public entry points or document and approve their replacement.
3. Update the Actions guide and Node template, [Actions README](../../MobileHarness/Actions/README.md), Tree inventory, affected App and Support READMEs, and the overall architecture where interfaces change. Reconcile [directory cleanup](../requirements/technical/Actions-Directory-Cleanup.md) with the new ownership rule. Keep shared wiring in Composition and feature construction in Tree.

| Acceptance case | Required evidence |
| --- | --- |
| Local edit | Change a private constructor and add an Action using existing dependencies. The production diff stays inside the App. The new member executes and appears once in discovery. |
| Add and remove a self-contained App | Use an index fixture with a child, State and localized guide. Verify clean and incremental builds, removal without stale entries, and no edits to Composition, Support, macros, generator or unrelated Apps. |
| Connected App | Replace a service behind its port without changing root wiring. Verify one instance across calls, State and exported streams. A genuine new port changes only its owner, consumer and explicit connection. |
| Partial and invalid hosts | Verify intended pruning, missing required inputs, duplicate paths, duplicate contributions and startup failure after window registration. No partial catalog, leaked task or fabricated completion may survive. |
| Workspace regression | Verify stale draft rejection, correct window selection, Web cleanup on deletion, Writer stream routing, scene restoration, cancellation during startup and joined shutdown with cleanup failure. |
| Boundaries and build | Run [index regressions](../../scripts/checks/test_action_app_index.py), [boundary checks](../../scripts/checks/check-modelkit-boundaries.py), [Actions tests](../../Tests/Actions/README.md), `./scripts/check.sh` and, with full Xcode, `./scripts/build-ios.sh`. Check both generated source and packaged resources. Record native UI and device evidence separately. |

Completion requires the production diff checks and migration of the affected assembly paths. The existence of local factory files alone is insufficient while private service changes still propagate through the shared host.
