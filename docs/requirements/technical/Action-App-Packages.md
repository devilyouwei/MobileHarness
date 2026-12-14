# Source-built Action apps

## Package boundary

Move the business owners into MobileHarness/Actions/Tree. Each app declares its stable identifier, purpose, module factories and callable metadata in a compiled Swift entry. Keep existing public paths, execution budgets, resource arbitration, optional host bindings and instance owners. System owns the tree root and its session state. UI remains the independent scene SDK. Actions/Tree/UI binds the agent-callable presentation operations.

## Discovery and assembly

Prefer Tree/<App>/<Module>/<Action>.swift for authored code. Developers may group several declarations in one file or move files within the Actions target. Recursively discover typed app entry files and bundles at build time. Bind each workflow to the explicit path in its Markdown header. Emit a deterministic Swift index of typed entries and app or module workflow instructions. Compile failures must expose missing entries. Compose each entry against the same injected service owners used by the execution root. Read localized metadata from app-owned Resources string catalogs. Package documentation explains how to contribute a new app without editing a central app list.

## Integration and verification

Update the Actions module guide, app READMEs, package configuration, Xcode source references, repository checks and bundle verification together. Check catalog identity, path preservation, scoped instructions and optional bindings before integrated builds. Keep existing role grants and Skill bindings active during this source migration. The subsequent Agent stage introduces authorized hierarchical loading, startup residency and state mounting before retiring Skill configuration. Coordinated model, device and full regression validation follows that stage.

Modules that publish state bind readers to the same instance as their executable functions. CapabilityCatalog collects and validates the bound paths for the host. UI contributes existing scene readers and Album contributes the current singleton window selection and playback status. Reading the Album projection performs no presentation, media lookup or playback. The Agent mount and authorization stage will consume these bindings.

The Xcode navigator represents Apps with a source folder reference. SwiftPM owns compilation and resource selection. New files inside an app appear without per-file Xcode project edits. The boundary check verifies the folder reference's placement and rejects duplicate source references or native target membership.

Declare the combined localization bundle as a build-plugin output and each source catalog as an input. Dynamic resource lists in Package.swift can remain cached after a new app appears. Verify an incremental build with an added app and a new module guide without touching the manifest.

## Runtime capability tree

Use one recursive node contract for the logical root, apps and modules. The empty path identifies the System root internally. Its children use root-relative paths. Build the tree from the host's bound functions and state readers, with summaries, optional required child names and workflow text supplied by the app. During Actions configuration, validate the configured startup paths against the assembled directory. The business host selects UI.Window. Each role/session mounts System and the authorized part of those startup paths before its first projection. Additional role startup selections use the same path lookup. A role-scoped mount trims unauthorized leaves before discovery. Loading a path opens its ancestors and required descendants. An unloaded child exposes only its directory entry. A required child stays mounted while its parent is mounted. Unloading changes visibility only.

The first production consumer is the existing Web screenshot and UI screenshot context path. Each app binds its own reader to its service instance and declares the compatibility context name. Composition passes the tree through FunctionContracts to AgentRuntime. Keep the camera dialog reset and Skill authorization in place during this stage. Keep execution locks in the Shell. App bundles own static resources including nested assets, separately from runtime capture data. Move UI state and inspection implementation and Album window state beside their feature code. Actions, Apps, Web, Agents and the overall architecture READMEs describe these interfaces.

The camera preview owner can supply the same bound-reader contract with a session reset callback. Include that path in the migration so AgentRuntime can register the three existing media sources atomically and remove all three source-specific adapters. The camera maintenance port continues to own suspension.

### System root commands

Merge the Shell business package into System. The logical root owns five peer commands set, unset, wait, load and unload. Declare System with @Node(path: "", doc: "System"). Root commands and States have bare canonical names such as wait and GlobalState, with empty domain and module fields. System remains the display heading and resource catalog name, not an address prefix. Use summary/doc keys for root Node prose and an empty workflow header path. Update identifier parsing, macro validation, localization, Markdown aliases, resource checks and contract fixtures together. Update macro expansion, path parsing, reflection, localization and the existing caller mappings together. A scheduled wait retains its ordinary tag phases, queue and cancellation behavior. Load and unload operate on the caller's authorized mount and return its updated directory. The Assistant executes these two changes locally on its own session. Keep the existing Skill workflow grants active through this migration. The shared execution scheduler stays in Support/Shell. Update root discovery, translations, caller bindings and coverage together.

The root app's source owner is MobileHarness/Actions/Tree, alongside Composition and Support. Build the root directly from SystemActionApp and discover child entries recursively beneath Tree. System owns the root workflow, five control commands and GlobalState. Directory paths are relative to the root, for example Settings.Bluetooth and Album. A child package cannot inject commands into its parent. The indexer, resource pipeline, Xcode navigator and source boundary checks must agree on this layout.

### Root and native-page cleanup

Limit System to the role/session directory, global string state and the five root commands set, unset, load, unload and wait. Move connection operations to Bluetooth and route arm-specific feedback, presets and manual motor input through NexArm. Keep existing hardware admission and fencing. Typed settings events can submit manual operations locally. Model delegation to ApplicationControl accepts only connection operations. Arm operations require the NexArm action grant. Remove model-facing resource and provider management and native page controls, including grants, screenshots, gestures and delegated requests. Native settings UI still needs its internal inventory, credential and transfer services. Bind these privately for local settings events, outside the discovery tree. Retain diagnostics used by native screens with their feature owners. Home window capture and gesture validation must continue to check scene and navigation generation. Update the System, Apps, UI, Agent and repository checks to verify these boundaries.

### Capability tree and reflected prompt

Keep tree storage, grant pruning, exact-path mounting and prompt reflection in Actions/Support/Contracts. Composition builds module children and terminal Action and State nodes from the host's bound declarations and attaches workflow text at its exact path. System's permanent controls remain direct root members. Loading an app discovers modules, loading a module opens its direct Action and State leaves, and loading one leaf opens the ancestor chain and required children. Unload releases the selected path. Preserve surviving visible paths on reauthorization, honor startup residency and reject a failed projection before committing a session mount.

Render the same authorized view as an indented directory with workflow text, atomic descriptions, parameters and typed State metadata at their owners. Expose the resulting text and visible declarations as a FunctionContracts value. The caller may supply transport aliases, translations and a request-size limit. Verify the algorithms and reflection in the independent FunctionContractTests target, using a window fixture with no GUI or model runtime. Agent adoption and integration testing belong to the later migration. Update the Actions contracts and test READMEs.

### Node declarations and progressive discovery

Migrate from System through the app roots and their modules. A Node owns its canonical path and localized summary. Actions and States declare local names. Composition joins these definitions to the existing bound host services. A role reads four projections at a loaded node: local Actions, read-only States, exact-scope Instructions and the summaries of authorized direct Children. Keep explicit leaf mounts and startup residency working. Rendering metadata never captures media. An explicit request-time sampling entry point reads the authorized bound States once, inserts facts under their owner and returns the typed image/audio snapshots for the transport. Instance identifiers remain in business state.

Update BehaviorDefinitions, the Actions authoring macros, tree and prompt contracts, localized app catalogs, root bindings, contract fixtures and the owning READMEs. Preserve transport addresses and execution policy. Document optional parameter and return prose independently of structural metadata. Compare the complete before/after member inventory and check the localized resource packaging separately from integration.

### App documentation resources and root bindings

Store English and Simplified Chinese in manually maintained Xcode string catalogs in each app's Resources directory. The doc macro argument names the catalog. Address descriptions by the relative member path, parameter or field path and doc suffix. Swift owns structural schemas, scheduling and resource claims. Package tables for explicit request-language lookup and validate bilingual entries. SystemActions owns all five bare commands. Its executable wait joins the scheduler directly from the root app entry. Update the packaging verifier, authoring guides and contract fixtures with the migration.

### System phase handlers and session State

Expose start, end, pause and resume as separate method references on @Action. Generate the internal phase adapter and control registration; require complete start/end and pause/resume pairs. Bind instance callbacks to the same Node owner as run. The Node class owns business scope values keyed by lexical execution identity; scheduler frames supply matching identities and ancestors only. Class handlers remove the inner value on end so the next read resolves the parent, without sharing one mutable current value across channels. Keep cancellation cleanup with that owner. Update macro generation, System wait, contract adapters, authoring examples and nesting fixtures.

Register opening and closing handlers together on a callable Action. Derive the reflected paired form from that registration and dispatch using the scheduler's existing lexical frame. Each closing phase receives the matching opening's execution identity and ancestors. The owning Node class retains business values by identity until end or cancellation. Descendant calls resolve the nearest ancestor held by that owner. Closing the inner scope removes its value and restores visibility of the outer value. Keep the single-call handler and phase-specific admission validation independent. Migrate the root wait Action first and preserve optional timed openings and cancellation cleanup. Represent the mounted directory only through toMarkdown after load or unload. Remove the redundant tree State, its binding, recursive schema helper, localized resources and dedicated tests from System, Composition and Contracts. Update their READMEs and retain coverage of the root cache and Markdown tree. Keep GlobalState as the independent free-form string cache controlled by set and unset. Update the macro, contracts, System guide and scheduler fixtures together.

### Markdown projection

Render the authorized mount directly through toMarkdown. Node depth determines heading depth, capped at Markdown level six with full paths preserving deeper ancestry. Unexpanded nodes show their description and an exact load command. Expanded nodes render local Actions, States and Instructions before recursive child headings. Omit empty attributes. Independently configurable fields control descriptions, invocation syntax, parameters, return values, controls, State fields, schemas, values and instructions. Compact State rendering includes field names and prose, with sampled values and typed media retained separately. No additional mutable prompt tree is needed alongside the mount.

The mount offers asynchronous context() so request callers obtain current State values and raw media through the same tree API. Field descriptions and field names can be configured independently. Scalar States omit a Fields section. Rendering uses proper nested lists and omits whitespace-only metadata.

### Method-owned parameter validation

Reflect one parameter inventory for all Action callbacks. Each run, start and end method validates the parameters it consumes before effects; missing required inputs fail in that method. Extra arguments may be ignored. Remove validateStart and macro extraction of validation statements. Shared invocation validation checks only path identity and envelope capacity, without enforcing the combined parameter inventory on every phase. System wait accepts absent time as immediate completion and validates a supplied duration in its method. Update macro generation, ActionFunction, mount controls, System resources and the owning guides and tests.

### System implementation clarity

Keep wait as the single implementation for optional duration parsing and sleeping. Retain startWait only as the one-input lifecycle adapter and endWait as the documented scheduler join boundary. Remove startWaitWithSleep; clock-injected fixtures call wait directly for both run and start. Preserve decimal syntax, range validation, cancellation propagation, missing-time no-op and the four mount/cache commands. Update the System README and existing wait fixtures; defer compiled and integration validation as requested.

### System as the instance Node template

Convert SystemActions to instance Actions and a computed GlobalState property. Inject a session port for mount/cache operations and a sleep closure for deterministic clocks. Keep session-independent waiting available without a session; reject session-control calls when no session is bound. The SystemActionApp adapter constructs a short-lived mutex-protected owner from the caller mount, invokes the same Node methods and commits the mount only after success. Bind the State property to an immutable cache snapshot during view construction. Use generated nodeFunctions and nodeStates, remove waitFunction and the static State reader, and retain root command declarations and session isolation. Update System, Actions and Contracts guides and existing fixtures. Agents integration remains deferred.

### Actions entry-point responsibility cleanup

Keep ActionsContainer responsible for module lifecycle, prepared/active invocation ownership, cancellation and joined cleanup. Move native business creation and business state registration to Composition/ActionsBusinessAssembly.swift. Expose only internal composition hooks for retained owner, initial cleanup and business state readers; clear them after successful shutdown. Move protocol-binding grouping/overlap validation and descriptor projection to Support/Call/ActionBinding.swift, preserving errors and capacity checks. Keep module snapshot contracts at the module root in ActionsStateSnapshot.swift, including runtime-fact conversion and serialization; add its Xcode navigation reference. Capability tree storage and Markdown traversal remain in Support/Contracts/CapabilityTree/ActionCapabilityTree.swift and ActionCapabilityPrompt.swift. Update the Actions and Support READMEs. No compiled or cross-module integration checks in this stage.

### App migration and shared API approval

Use System as the declaration reference when migrating every app under Actions/Tree. Preserve each app’s business behavior, service lifetime, resource claims, cancellation, multimodal observations and public addresses. Standardize instance Actions, property States, constructor injection, private helpers and generated member collection. Existing static adapters remain migration work. If an app cannot express a concrete requirement through the existing macros, contracts or shared methods, report the requirement, limitation and proposed change to the developer and obtain confirmation before extending the shared API. Continue independent app-local work while that extension is pending. Do not add shared attributes or methods speculatively. Keep Agents adoption and compiled/integration validation deferred.

### Album and Bluetooth instance migration

Migrate Album.Library, Album.Window and Bluetooth.Connection to concrete instance Nodes. Keep services injected into each owner and collect generated functions and property States through the app entry. Merge Album window Actions with its existing selection property so the macro sees them in one class body. Remove empty declaration-only Nodes, static action namespaces and manual per-action factory closures. Preserve addresses, timeout policy, service identity, pagination, playback acknowledgments, connection validation and scoped fences. Keep structured AlbumSelection with the window State file. Update the app entries, module collectors, localized discovery checks, direct declaration fixtures and owning READMEs. Existing strict business validation remains owned by the methods.

### Artifacts workspace declaration migration

Replace the hand-built workspace declaration array with ArtifactWorkspace instance Actions generated from the same names and parameter inventory. Inject the existing ArtifactCapability and retain its invocation-based authorization, streaming, resource and completion behavior. Preserve 60-second budgets and String results. Keep the Presentation resource Node and existing business services. The module becomes a generated-member collector; the app entry publishes the concrete Workspace child. No shared API extension is required.

### History instance migration

HistoryConversation owns instance query and mutation Actions with injected optional ports that fail explicitly when unavailable. HistoryModule binds the production ports and collects generated functions. Preserve readFull as an existing private attachment-based host adapter outside the model declaration inventory, including request acceptance, completion and failure signaling. Do not publish it as a new model Action. Update direct fixtures and documentation without integrating Agents production code.

### Text context and raw multimodal State output

Actions exposes the complete tree Markdown and a separate multimodal State collection from the same sampled context. Preserve the established Markdown format for Nodes, Actions, States and Instructions. ActionCapabilityPrompt.toMarkdown() returns its assembled text; multimodalStates returns canonical State paths, descriptions and raw image/audio attachments. Media metadata includes MIME type, identity and optional descriptions. Do not add a serialized payload envelope, versioned JSON protocol or Base64 conversion. Agent/provider adapters own all model-request encoding.

Use ActionStateProjection for plain property values and MultimodalContextSnapshot properties. Instance State methods can read stored multimodal data without arguments; inject the appropriate service/context into the Node. Remove scope-based reader plumbing. App State is shared across callers and read only for mounted nodes. Sampling once supplies both outputs and avoids reading a different media version on a second call. Metadata-only mount.toMarkdown remains available without sampling. No Agent production changes are included.

### Reflected State read failures

ActionCapabilityPrompt samples each visible State independently. If its reader throws, use the existing ActionReport error description as a JSON string at the same State path, omit its media and continue sampling. Preserve request cancellation and explicit context capacity limits. Actions retain failure status and deliver the same diagnostic through their result. Cover a throwing media reader, a healthy sibling and cancellation in ActionCapabilityTreeTests. Document this contract in the Actions and FunctionContracts READMEs and the Actions authoring guide.

### Compiled host inventory and call paths

Extend ProductionCompositionAcceptance to export installed Node, Action, State and execution-only addresses from ServiceFactories. Compare these addresses with the Apps and System README trees. Exercise expanded Provider declarations through the model call parser and verify a native settings save and readback while Provider is unloaded. Keep capability implementations and UI navigation with their current owners. The simulator runner supplies an isolated application identifier for Keychain writes in the acceptance build. Record the scope in the composition test and scripts READMEs.

### Bounded role mounts

Remove obsolete Agent emission bindings and unused test imports left by the admission-callback removal. Keep Agent documentation focused on consuming complete text/media and adapting call declarations; document tree maintenance and replacement only with Actions. Preserve unrelated concurrent execution-feedback edits.

Actions owns caller-local capability sessions, load history, usage accounting, bounded replacement and context projection. Callers supply identity and startup configuration, invoke directory commands and consume a published snapshot. Agents must not implement mount storage, hit acknowledgement, model-round aging or eviction switches.

Keep eight dynamic selections by default, with startup selections resident. Accepted Action calls reference already loaded dynamic selections, analogous to memory page hits. Count each logical admission once; rejection and duplicate submission add no hits. Explicit repeated load also refreshes a selection. Advance the bounded recent-frequency window on Actions context publication, with recency and path tie-breaking. Metadata inspection and State sampling do not count. Never invoke an extra business Action to measure usage or load an unloaded node implicitly. Direct Tools remain independent. Explicit unload clears the corresponding history; stale admissions cannot credit a reloaded selection or reopened session.

ActionCapabilitySessions owns caller/session directory state, hit attribution and projection. ActionCapabilityMount owns load history, aging and replacement. The Actions Shell captures an eligible reference before scheduling and commits it after acceptance through the admission ticket. This only updates bookkeeping; it never executes an extra Action. Directory command execution and receipts remain in Actions. Agents interfaces remain unchanged.

Affected files: ActionsContainer, ActionCapabilityTree, ActionCapabilitySessions, ScheduledAction, ActionExecutionCoordinator, their owning READMEs and Actions AGENTS/TODO, plus existing tree/session and execution tests. Cover actual call retention without extra handler invocations, duplicate/rejected calls, stale credits, unloaded and resident nodes, load-frequency pressure replacement, isolated sessions and immutable snapshots. Run repository checks and simulator builds. Keep the TODO open until developer acceptance. Record results in [Actions mount ownership validation](../../validation/Actions-Mount-Ownership.md).

One slot corresponds to one distinct explicit dynamic load path. Parent and child selections each occupy a slot. Automatic eviction releases one selection and preserves independently selected descendants and their navigation ancestors. By default explicit unload and automatic eviction release the same exact load selection through ActionCapabilityMount. Preserve independent descendants and inherited members in both the prompt and callable catalog. Cover both release paths in the mount tests and document the command in the System resources. Verify both operations from identical loaded state against sampled Markdown and the callable catalog in ActionCapabilityTreeTests. Align the Actions TODO, mount documentation and validation record with these semantics.

The System unload command accepts an optional Boolean recursive flag, defaulting to false. Pass it through PromptContext to the Channel-bound PromptTree. A recursive request releases dynamic selections at the requested path and its descendants in one visibility rebuild. Preserve startup residency, required content and sibling branches. Verify omitted, false, true and invalid values through the System command.

Implement the opt-in Actions configuration pressureTieBreak (recency by default, promptBytes for evaluation). The renderer records the UTF-8 lengths of sampled State value and media-reference lines. The session accepts these measurements from its current publication only. Store integer counts; at load pressure, project the incoming selection and each tied candidate removal through the normal localized metadata renderer and add the latest visible State byte counts. Unsampled States contribute their metadata. Keep eviction accounting and configuration within Actions. Cover parent-child overlap, heat precedence and replay metrics in ActionCapabilityTreeTests. Replay identical calls, directory operations and sampled State values under both policies. At capacity, consider a size tie-breaker only among the least frequently used selections. Estimate the UTF-8 Markdown bytes actually released after preserving other selections and navigation. Prefer the largest saving, then the existing recency and path order. Compare mean published bytes and the number of evicted paths loaded again within eight publications. Recommend enabling the tie-breaker only if mean bytes decrease without more such reloads. The default policy and eight-slot capacity remain in force during this acceptance.

### Querying a mounted prompt

Expose a value snapshot from ActionCapabilityMount and from the managed role/session service. Sample visible States once in the selected language. Query the complete Markdown, visible subtrees in directory order, or the remaining directory after releasing specified dynamic loads. Collapse overlapping requests. A visible collapsed branch yields its discovery hint. Unknown or hidden subtree addresses fail; queries never change the mount. Explicit unload releases one named selection by default. Preserve the existing full context and attachment interfaces. Both bounded and unbounded mounts retain the explicit selections needed to project a release.

Use the same renderer for UTF-8 measurement and text with identical layout and byte limits. The public snapshot measures its frozen samples; the pressure policy calls the same projected-size operation with its latest known State line sizes and the incoming selection included. Keep implementation, snapshot isolation and caller ownership in Actions. Exercise query ordering, hidden and resident paths, parent/child overlap, frozen samples, exact byte counts, capacity selection and managed session snapshots in the existing contract tests. Update the Actions READMEs and validation record.

### Agent-facing context boundary

Publish ActionsContext as the final immutable result, exposing only complete Markdown and a flat ordered media collection. Text and multimodal protocols carry no Action declarations, State readers, schemas, tree view or sampling tables. Each media item carries an opaque reference, preassembled descriptive text and typed original image/audio bytes. Preserve all lower-level reflection and per-field interfaces, including actions, states, samples, multimodalStates, schemas and individual readers, for optional inspection and future callers. Agent integration can consume the complete context or the structured publication described under Protocol context ownership. State readers have no session identity binding; context() takes no session/scope argument. Preserve shared readers on mount restoration. Build both outputs from one sampled view. Qualify media references by owner path, modality and position and include matching references in Markdown, preventing same-ID collisions across States. Snapshot reads are sequential observations, not a cross-service atomic transaction. Agent/provider code owns message assembly, encoding and model limits. No Agent code changes. Update contract tests and owning guides; defer compilation and integration checks.

### Removal of superseded Actions interfaces

Complete the Actions cleanup after the nine app entries use instance Nodes. Keep the existing tree, lifecycle, scheduling and resource algorithms. Remove the unused ActionCatalog macro, explicit Action owner overrides, static annotated adapters and manually declared macro tag forms. A Node supplies the address; registering start/end derives paired support. Remove the paired-only form because every Action has a required ordinary run method. Synchronize the authoring declaration with BehaviorDefinitions and migrate Actions test fixtures to instance owners. Retain generated metadata factories used by low-level registration and tests.

Use canonical tree paths in all Markdown invocation examples. Remove prompt alias substitution and the former ActionDeclaration JSON/alias and provider-tool schema exporters; callers use ActionsContext for prompts and granular declarations/schemas for inspection. Keep the two text/raw-media context protocols and all individual State readers. Do not modify Agents; its old callers and fixtures require their later protocol migration.

Fix Composition/ActionsBusinessAssembly's stale previewSnapshot(scope:) invocation to the shared no-argument reader. Remove unused localization wrappers/errors and the ResourceCoordinator shutdown compatibility wrapper; lifecycle callers must observe the existing throwing closeLifecycle contract. Remove the NexArmMotorCompletion, NexArmSegmentTracker and BluetoothRecoveryError SDK-name compatibility aliases; use their existing PlatformKit definitions directly. Keep operational firmware capability negotiation, execution ownership, lease scopes and current native settings business semantics. These are active functionality rather than the retired Action registration/state model.

Update the Actions, Support/Contracts, Support/Shell and macro READMEs and Actions test documentation. Limit Swift test changes to Tests/Actions. Record syntax, resource and source checks separately from compiled verification. The requested sequence defers compilation, Swift test execution, cross-module integration, real-model and physical-device acceptance.

### Deferred Agent alignment

The later Agent migration must replace AgentConfigurations.actionObject/nativeSchema calls with the complete context boundary, update CapabilityRegistry's paired-only check to the required-run contract, and replace static annotated Agent test fixtures with instance Nodes. No compatibility shims are retained in Actions for these consumers. Full compilation and integration remain deferred until that migration is authorized.

Source-only verification and its deferred acceptance boundaries are recorded in [Actions tree protocol cleanup validation](../../validation/Actions-Tree-Protocol-Cleanup.md).

### App ownership split and platform State exposure

The UI app must own generic GUI control rather than every feature with visible output. Keep Window, Toast, Presentation capture and Island in UI. Move native history presentation into the existing History/Presentation directory, Bluetooth status presentation into Bluetooth, and camera pose/overlay output into Camera/Perception. Separate app-local resources and Node addresses with each owner. Preserve native-only page/settings discovery exclusions.

App directory split, with Expression independent from Avatar:

| App | Responsibility | Source organization |
| --- | --- | --- |
| Expression | Independent expression lifecycle and request/loading indicators | ExpressionActionApp.swift, Support/ and Resources/ |
| Avatar | Conversational captions, gaze, voice indicators and user feedback | AvatarActionApp.swift, Conversation/, Gaze/, Feedback/, Support/ and Resources/ |
| Settings | Native provider credentials/configuration, model/resource management, preferences and related result presentation | SettingsActionApp.swift, Provider/, Models/, Presentation/, Diagnostics/ and Resources/ |
| Device | Read-only facts of the local host, without robot commands | DeviceActionApp.swift, Clock/, Locale/, Power/, Network/, Permissions/, Audio/, Accessibility/ and Resources/ |

The existing Apps directories cannot express these independent owners without continuing UI's business aggregation. They remain peers of Camera, Bluetooth, History and other apps, depend on foundation public ports and share no mutable app state through UIActionApp. Settings' service factories remain private native bindings; moving them does not grant model control over settings pages.

Device reuses PlatformKit.PlatformStateReading.snapshot and its existing observation lifetime. The current native sources are time, power, thermal, network, permissions, audio, locale and accessibility. The old platform.system.* model projections are configured in BasicInteraction, outside the new Actions tree. Device exposes the same facts through typed instance @State members and localized field schemas. Power includes battery/low-power and thermal facts. Locale distinguishes the host locale/preferred language from the selected application language supplied by composition. Unknown native observations remain null/unknown; reads never request permission, start network probes or enable hardware.

Proposed canonical members include Device.Clock.current, Device.Locale.current, Device.Power.battery, Device.Power.thermal, Device.Network.current, Device.Permissions.current, Device.Audio.current and Device.Accessibility.current. Node classes inject the existing native reader, decode typed app-local projections and expose only read-only State. No new macro or shared tree algorithm is needed. Only app factory registration and injection require common composition edits. Do not add startup selections, required modules or resident defaults in this change. Expression and Device are independently loadable apps. Agent configuration alone will select startup-loaded nodes in the later Agent task.

RuntimePresentation currently binds voice, camera, expression, feedback and Bluetooth interfaces in one class. Split those implementations into their feature owners. Keep cross-app assembly and attachment lifecycle in Composition with explicit ports; moving the monolith unchanged into another app would retain the coupling. Expression waiting belongs to the existing expression presentation port, not to Avatar caption updates. The app-owned interfaces are ExpressionPresentationCapability and AvatarPresentationCapability. This is a relocation of existing operations, not a new shared capability. Preserve finite completion, lexical expression restoration, session/generation execution checks and joined cleanup.

Paths change with ownership: for example UI.Expression becomes the independent Expression root and UI.Provider becomes Settings.Provider. Do not keep old path aliases. Migrate localized catalog keys, Node summaries, Instructions, app entries, existing Actions test fixtures and technical documentation together. Agents callers and tests remain outside this staged implementation. Compilation and cross-module integration remain deferred.

Ownership-split source checks and deferred acceptance are recorded in [Actions app ownership validation](../../validation/Actions-App-Ownership-Split.md).

### Actions as the exclusive public State owner

Remove module-owned reflexive State trees from PlatformKit, UI, ModelKit, Storage, Gateway and Agents. Delete their StateSnapshot/Reader envelopes, Business/Runtime classification, generic source registries and App's ApplicationStateInspection aggregation. Keep native operation results, lifecycle counters, model resource phases, typed hardware events and UI binding state: these are SDK mechanics, not model-context Nodes. Agent-private reasoning variables remain Agent-owned.

PlatformKit must not publish PlatformStateReading, PlatformStateSource or JSON snapshot selection. Replace those with narrowly named typed native capability reads for clock, battery, thermal pressure, locale, permissions, audio routes, accessibility and network paths. The SDK owns native observation/cleanup, not State schemas, paths, documentation or serialization. Device owns all State projection and encoding. Native polling/clock context workers used solely to maintain reflexive State are removed; current clock reads use the native clock operation. Permission checks remain passive and native network/interruption observers retain their bounded actual lifetimes.

The approved Diagnostics app owns Model, Storage, Gateway, Application and Agents Nodes with localized typed State projections. SDK usage/capacity information stays typed and contains no tree paths, prompt metadata, cross-module classification or State registry. Actions imports foundation capabilities; App injects Gateway/Agent diagnostic providers through Actions-owned DTOs and callbacks, preserving dependency direction. Providers read existing owners without creating resources. Business presentation facts move to their feature apps, including Expression, Avatar, Camera, Bluetooth, History, Album, Web, Settings and UI. Do not place arbitrary business states in Diagnostics.

App wires a single Actions State read/context boundary instead of seven independent module roots. Agents consumes only bound Actions State and complete context; remove legacy module projection adapters and public Agent container State export. Preserve Agent-private state and execution control, and never enumerate another role's private context. No state aliases, session-bound media adapters or fallback module inspectors are retained. Existing app startup configuration remains untouched; startup loading belongs to the later Agent configuration task.

Update all affected module guides/READMEs, public contracts, package source references and owning test sources. Replace obsolete reflection-registry tests with typed native capability and Actions App State coverage. Do not compile, run Swift suites or perform cross-module integration in this staged task. Validate syntax, source boundaries, resource indexing, catalog packaging and documentation paths independently.

The exclusive-State implementation and static validation are recorded in [Actions State ownership validation](../../validation/Actions-State-Ownership.md). Cross-module Swift compilation, integration and device acceptance remain deferred by the staged validation instruction.

### Capability counts for unexpanded Nodes

An unexpanded Node must display recursive Action and State counts beside its canonical load hint so the model can estimate subtree size before expansion. Count the current host-bound, authorized subtree, including the Node's direct declarations, all descendants and the root session State. Count one Action declaration once regardless of start/end/pause callbacks, and one State reader once regardless of fields or attachment count. Exclude native-only handlers, unbound capabilities and pruned execution grants.

Support/Contracts/CapabilityTree/ActionCapabilityTree.swift owns immutable subtree totals and forwards them through the mount View even when unexpanded children are not materialized. Support/Contracts/CapabilityTree/ActionCapabilityPrompt.swift appends `Actions: N, States: M.` to each unexpanded load hint. The existing composable prompt Options gains subtreeCounts, enabled by default. Counts describe available contents and do not shrink merely because a descendant is unloaded. Reflection never samples State for counting.

Update the owning Contracts README, development convention and ActionCapabilityTreeTests. Cover root/direct/recursive counts, state-only branches, grant pruning, partial deep loads, unload stability, disabled count presentation and prompt byte limits. Inventory the source-built Apps and their published child Nodes separately from runtime host availability. Existing compilation and Swift/integration-test deferral remains in effect.

The source inventory and validation evidence are recorded in [App capability counts](../../validation/Actions-App-Capability-Counts.md).

### App-root capability consolidation

Consolidate every shipped App into one root Node. Its Actions and States use App.member addresses, and loading the App exposes its complete direct inventory without an intermediate Module load. Keep the generic recursive tree/mount algorithms for future expansion and exact member selection. Preserve all 110 published Actions, 37 App States and native-only handler registration; preserve callbacks, budgets, resource claims, cleanup and shared media lifetimes. Do not retain old address aliases.

Each AppActionApp class co-locates the annotated public interface and binds existing app-private implementation services. Former module owners become ordinary business services without Node/Action/State-member annotations or duplicate metadata catalogs. Native-only commands remain excluded by the App's declaration selection. Remove obsolete aggregate Module files and forward their native attachment bindings and speech controls through the App root. Optional host bindings continue to omit unavailable members, including per-operation UI availability.

Resolve repeated State names with semantic root names: Device.clock/locale/network/permissions/audio/accessibility; Diagnostics.model/storage/gateway/application/agents; Camera.hardware/execution/presentation plus preview; Settings.settings/resources/speechCheck. UI toast commands use showToast/dismissToast/inspectToast, its toast State is toast and Island uses presentActivity/endActivity/setActivityPresentation with island State. Other non-conflicting atomic Action names remain unchanged. Source implementation classes may remain separate to preserve service ownership without creating extra public Nodes.

Move Swift implementation files into each existing App root, retain the existing Resources directory, merge string catalogs into App.xcstrings using root member keys and combine module workflows in the App Instructions. Move leaf implementation documentation into the root README and update links and compiled-source/navigation references. Adjust Actions-owned callers and unit fixtures together. Agent resource/configuration alignment remains a separate staged task; no compilation or cross-module integration is run here.

Update the owning Actions/App README and AGENTS authoring template to prefer App-root declarations with ordinary service files. Re-audit source inventory, member uniqueness, documentation keys, exact child-free root structure, native binding retention and all moved file references. Extend the existing source-index checks to guard one Node per App and no published module path. Keep generic nested-tree contract tests intact and add flat App/direct-member count and loading coverage.

The completed App-root source migration and its validation limits are recorded in [App-root consolidation evidence](../../validation/Actions-App-Root-Flattening.md).

### Hierarchical workspace and settings capabilities

Use Artifacts and Settings as the shipped hierarchical examples. Restore Album to direct root Actions and States. Artifacts owns workspace discovery/open/delete, draft start/resume/describe/rename, savepoint/restore/diff, render/preview/publish at its root (13 Actions). Artifacts.Files owns list/read/search/edit/replace/remove/move/removeTree (8 Actions). Both use the same existing workspace service and editor identity; moving declarations must preserve validation, budgets, cancellation, file references, streaming and publication fencing. Existing Artifacts exposes no public State; do not invent one for a demonstration.

Merge the standalone Bluetooth App into Settings.Bluetooth. Move its source files and scoped Instructions under Settings/Bluetooth and merge localization into Settings/Resources/Settings.xcstrings using Bluetooth-prefixed keys. The child exposes three model Actions and connection State; its settings presentation handler remains native-only. Settings retains its three direct States and all 15 native handlers. Its App entry constructs and aggregates the child over the same host ports; discovery publishes only the child's three model Actions. Remove the standalone Bluetooth App entry, catalog and old addresses. The shipped inventory becomes 13 Apps with the same 110 model Actions and 37 States. No startup load policy or compatibility aliases are introduced.

Explicit childDefinitions and existing tree assembly are sufficient. No macro or generic tree feature changes are needed. Album sources return to its root. Artifacts/Files owns file declarations and editing implementation; Settings/Bluetooth owns connection/control/presentation implementation. Update App-owned callers, dispatch registration cleanup, source inventory checks and Actions test fixtures, while leaving the separate Agent migration untouched.

System's dictionary remains the bounded caller-local global-variable store written by set/unset. Its granular State reader remains available. Markdown omits the dictionary declaration and exposes each key as a separate value-only State bullet, sorted and escaped for single-line rendering. Empty dictionaries emit no State block; State-value suppression hides these bullets. Root View counts use the key count while immutable descriptor counts count registered readers.

Update Actions authoring rules and owning READMEs, resources, guides and static source-index assertions. Replace Album-specific hierarchical regressions with real Artifacts/Settings metadata coverage and independent FunctionContracts fixtures for their parent/child discovery, exact loading, instruction isolation, count pruning and exact-selection unload. Preserve root-variable regression coverage unchanged. Compilation, Swift test execution and cross-module integration remain deferred; use syntax parsing, Python regressions, resource packaging and source indexing.

The previous Album prototype and root-variable validation are recorded historically in [hierarchical App and root-variable reflection](../../validation/Actions-Hierarchy-and-Global-Variables.md). The current implementation supersedes its App hierarchy choice.

Current implementation and validation evidence: [workspace and settings capability hierarchies](../../validation/Actions-Workspace-Settings-Hierarchies.md).

### Node-owned localized documentation and workflow guides

Each Node owns a Resources directory beside its declaration/implementation by convention. Split Artifacts.Files and Settings.Bluetooth atomic documentation into Resources/Artifacts.Files.xcstrings and Resources/Settings.Bluetooth.xcstrings under their own directories; update their @Node doc references. Keep existing canonical Node/member resource keys and localization algorithms. Root catalogs must no longer contain child documentation. The physical resource layout remains independent of runtime path discovery.

Move optional workflow guides into the owning Node's Resources as Instructions.en.md and Instructions.zh-Hans.md. Keep the explicit path header, including the empty System path; remove unsuffixed shipped guides. The source index must require an explicit language filename and reject empty guides and duplicate language/scope pairs. Guides remain optional; a Node without a workflow emits no Instructions section. Preserve exact-language selection with English fallback and parent/child mount visibility.

Teach goals, prerequisites, ordered XML operations, receipt-dependent next steps, State interpretation, completion evidence and relevant recovery/cleanup. Use short task-oriented sections inspired by the structure of [Apple's Photos user guide](https://support.apple.com/en-mide/guide/iphone/iphc259d0ac7/ios), adapted to this App's actual capabilities and XML protocol. Never copy native touch instructions or promise unsupported behavior. Do not duplicate atomic parameter catalogs, repeat loading boilerplate in every guide, invent IDs, assume results before a receipt, expose native-only handlers or encode media in text. Placeholder values must be visibly explained; dependent snippets represent separate calls after prior results. Use paired tags only for declared paired Actions and explain nesting/restoration where relevant. Language versions must express the same workflow and preserve canonical identifiers.

State-only Device, Diagnostics and Settings root may omit guides: retain necessary State interpretation and child-discovery information in their localized Node/State documentation. Other Nodes retain guides only where there is meaningful sequencing, lifecycle or cross-capability guidance. English engineering documentation and explicit Chinese localized product resources follow repository language rules.

Update owning READMEs, authoring rules, resource source-index checks and Actions-only reflection tests. Validate per-Node ownership, language pairs, XML example Action paths/required parameters/tag forms, omission of absent/blank guides, exact language/English fallback and child isolation. Preserve all business functions, States, multimodal outputs and the existing compilation/integration-test deferral. No Agent changes or new macro features are required.

Implementation evidence: [Node-owned resources and localized workflow instructions](../../validation/Actions-Node-Resources-and-Instructions.md).

### Business parity and Settings ownership

The [business parity requirements](Actions-Business-Parity.md) refine Settings child ownership, Album controls and the localized context contract.

### Cleanup within the current App layout

Keep the existing Apps, System, Composition and Support boundaries. Consolidate WebCapability with its BrowserPage adapter and remove the unused WebActions namespace. Name the Speech host detection operation after its Swift owner. Remove the unused Camera photo logger. Keep the History workflow binding used by composition in the History App, and place the direct-store fixture alongside the two SQLite tests that use it. Preserve the runtime registration paths, injected ports, model-visible members and resource bundles.

Update the affected App READMEs to link to current files and sections, remove duplicate ownership descriptions and correct obsolete member paths. Align the contracts README with State sampling and failure isolation. Verify source discovery, documentation links, Swift tests and the simulator builds. The Tree source layout is specified below.

### Actions Support ownership

Group the tree, prompt renderer and caller sessions in Support/Contracts/CapabilityTree within FunctionContracts. Keep FunctionContracts dependency-free and preserve the ExecutionRuntime and CallRuntime targets. Put the Actions authoring macros at the module root. Separate the Task, Speech and System messaging ports by capability in FunctionContracts. Keep the optional generic State value separate from the Actions context and its raw media contracts. Remove unused Tool registry compatibility members. Consolidate mount publication aging and measurement identity on the session entry. Inject scheduled admission observation into the Shell from ActionsContainer so the scheduler reports successful admission without depending on a mount registry. Keep source navigation, manifest selection, owner guides and boundary checks aligned. Verify the mount replay, admission and execution tests and simulator builds.

#### Node contracts and assembly policies

Keep the public FunctionContracts target available to existing clients. Place domain-specific sources with their owning Tree node and select them explicitly in Package.swift. Keep neutral execution, cross-app assembly envelopes and capability-tree algorithms in Support. Align Xcode navigation, architecture checks and owner READMEs with the source paths.

Move Tool result selection to the contributing Apps, model selection and speech preference projection to Settings, camera capture resource configuration to Camera and motor resource naming to NexArm. Speech owns the host input and result of voice assembly. The System guide and localized load declaration explain expansion. Remove the duplicate English load instruction from the shared Markdown renderer. Composition connects these interfaces and coordinates lifetime across Apps. Preserve published paths, receipt routing, model defaults, actor isolation and resource admission. Validate target membership, repository checks and the iOS build. See the [Support and Composition ownership audit](../../validation/Actions-Support-Composition-Audit.md).

### Capability tree source layout

Place the empty-path System declarations, its binding entry and its Resources directly in MobileHarness/Actions/Tree. Keep the fourteen business Apps and their child Nodes under that same directory. Preserve compiled identities, root commands, host bindings, localized prompts, startup mounts and Shell admission. SwiftPM, the index plugin, Xcode navigation, resource verification and boundary tests must discover the single Tree root. Document the root and child inventory together in the Tree README and update authoring paths in the Actions guide. Compare the generated index and source resources against their pre-migration contents and run the engineering checks and iOS simulator build.

Each shipped Node declaration and its catalog occupy the directory matching its declared path. Move Speech.Playback and Speech.Detection declarations and catalogs into their respective child directories. Shared voice session services and root workflow text remain Speech-owned. Test the physical ownership of every shipped Node separately from the location-independent discovery contract.

### Reflected directory format

Use one template in ActionCapabilityPrompt for every mounted declaration and every snapshot query. Show the XML signature once, mark optional attributes and retain documented meanings, accepted literals, constraints, results, controls and workflow instructions. Keep Swift input types in declaration metadata. Explain collapsed-node navigation once at System. For State, keep field guidance for missing values and retain documented fields alongside samples. Count the same UTF-8 output for subtree and eviction estimates. Update the CapabilityTree README and reflection assertions. Inspect the XML and Tool argument contracts and generated and manual readers without changing argument decoding in this formatting change.

### Typed Action arguments and execution failures

Derive scalar inputs and optionality from the Swift signature, allowing one additional injected FunctionInput. Generate the same throwing invocation adapter for model and code calls. A missing required key or malformed supplied value fails before the method runs. An omitted optional becomes nil. Keep the transport string-based and preserve the existing execution failure result and text. Use the generated adapter for Camera.takePhoto, Speech.Playback.setVolume and the synchronous caller-local System controls. Keep capability-specific ranges and limits with their owners. At generation-time rejection, identify missing required keys in the existing model feedback. Cover schema, successful and failed calls, and caller-local dispatch. Update the macro, Actions and Assistant contract guides.

### Native Tool scalar transport

Keep JSON string, integer, finite number and boolean values through provider decoding, Agent authorization, invocation evidence and Actions dispatch. XML attributes remain strings. The shared Action decoder accepts matching scalars directly and converts strings using existing rules. Require missing inputs, reject incompatible values before business effects and retain capability-owned ranges. Native tool schemas reflect the declaration. Remove the Writer-only provider integer exception and verify both transports, archival, error reporting and provider decoding.

### Protocol context ownership

FunctionContracts derives a provider-independent Tool context (canonical path, localized description and scalar argument schema) from each ActionDeclaration. The mounted View supplies scoped Instructions and a Tool query keyed by canonical Action path. An omitted path selects the entire visible view, a node selects its visible subtree, and an Action path selects one definition. Writer requests the Editor subtree and orders selected tools by canonical path for provider requests. The same frozen prompt snapshot exposes that View, sampled State values and the existing XML Markdown/media context. Agents selects authorized tools, supplies provider names and wraps the reflected parameters for the model request. Writer consumes the mounted Tool and instruction projections. Preserve native and textual scalar validation, session visibility and single-pass sampling. Cover these boundaries in the Actions contract tests and update the Actions, Agents and architecture guides.

### Mounted command results

System binds each mounted command to its success result. A successful load returns its operation and path. An unload, including a recursive unload, completes without a value. Set and unset retain their operation/key receipts. The mount service validates the candidate before publishing its result and propagates command failures. Cover the production registrations in ActionDeclarationTests.
