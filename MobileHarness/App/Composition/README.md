# Application composition

AppComposition constructs scoped services and installs their lifecycle graph. Its factories bind existing module capabilities to the host interfaces used by the application root.

## Ownership and files

`ApplicationLanguageSettings` keeps the application preference and resolved locale outside replaceable service roots. `ServiceFactories` binds a thread-safe snapshot reader to Agent requests and provides the corresponding Apple recognition locale to the ModelKit root.

This directory constructs and connects public module interfaces, installs static lifecycle services and composes UI presentation. It contains no business request consumer, per-frame forwarding, function registration, role policy or domain schema conversion.

| File | Responsibility |
| --- | --- |
| ApplicationContainer | FactoryKit instance cache for seven roots, root capability aliases and the failure channel; compiled as AppStorage. |
| ServiceFactories | Scoped backend selection, deferred repositories, module roots and thin public capability adapters. |
| ApplicationActionAssembly | Supplies Actions dependencies and adapts public cognitive/execution ports. |
| ActionServiceAdapters | Narrow camera/device/voice/detection and resource-run adapters; no business service registry. |
| ModuleRegistration | Public lifecycle bindings and explicit startup/rollback/stop graph. |
| MemoryPressureRelay | Owns the single subscription to the PlatformKit memory-warning listener and calls ModelContainer.handleMemoryPressure once per delivered warning; compiled as AppStorage so it is testable. |
| AppComposition | Services lifetime, bootstrap, retry and scope replacement. |
| ApplicationPresentation | UI application/session interfaces, existing role state/control and navigation/preparation callbacks. |

Foundation aliases refer to the same owning roots. Services retains ActionsContainer, GatewayContainer and AgentContainer independently. ActionsBusinessAssembly is an Actions-owned helper retained/cleaned by ActionsContainer, not another lifecycle root. Domain/module/action declarations remain extensible library values.

## Wiring and order

```mermaid
flowchart LR
    subgraph Foundation["FOUNDATIONS READY"]
        S["storage"] --> M["model"]
        P["platform"]
        U["ui"]
    end
    S --> B["executionBindings"]
    M --> B
    P --> B
    U --> B
    B ==> X["actions"] ==> G["gateway"] ==> A["agents"] --> H["homePreparation"]
    M --> R["memoryPressure"]
    P --> R
    classDef host fill:#eaf2ff,stroke:#5078b8,color:#203b64
    classDef action fill:#ffecef,stroke:#b86178,color:#6b2b3d
    classDef gateway fill:#fff2d9,stroke:#bf842c,color:#694511
    classDef agent fill:#f0eaff,stroke:#8261b5,color:#463065
    class B,H host
    class X action
    class G gateway
    class A agent
    style Foundation fill:#f5f9f8,stroke:#8ca89f
```

Diagnostics precedes foundations. Thin arrows are readiness dependencies and thick arrows emphasize the business-root readiness chain. This graph describes lifecycle, not imports. After foundations start, executionBindings connects the cognitive request to Actions-owned service assembly, validates catalog coverage, configures the Actions engine and supplies it alongside the Gateway transport ports to Agents. Configuration does not open business admission or devices.

Stop reverses dependencies and retains ports through Agent, Gateway and Actions cleanup. Binding rollback also stops a cold/configured Actions root if startup never reached its own node; an already stopped root is not stopped again. Every root owns and joins its own tasks; App does not inspect another module's worker registry.

## Foreground, replacement and errors

Initial startup requires an active Scene. Once running, model/platform/UI/Actions/Gateway/Agents declare background continuity: scene loss keeps voice, inference and accepted business work alive while UI detaches local surfaces and Actions/Agents stop camera, tracking and foreground device work. Actions resumes scene admission separately from its owned artifact preview restoration. Window recovery diagnostics belong to Actions rather than the root preparation state. Full invalidation remains reserved for startup rollback, replacement and root shutdown. A successfully rolled-back startup interrupted by system inactivity waits for active before replacing its scope. One replacement task coalesces events; cleanup failure retains the old scope/error and prevents duplicate native owners.

Background URLSession completion can use the same model/storage scope before foreground startup. Replacement joins those roots even if they never reached the graph's started set. No camera/audio/UI inference is started by background restoration.

ApplicationContainer projects each module's structured Failure, including ActionsFailure and GatewayFailure, into the existing diagnostic channel while preserving original errors. ModuleRegistration normalizes only pure cancellation after recording evidence; mixed cleanup errors remain failures. App supplies bootstrap failure before roles can present diagnostics. App binds the main Actions Shell scheduler to [RuntimeLog](../../UI/Components/RuntimeLog/README.md) with a newest-one snapshot buffer and joins that consumer when execution bindings stop.

ForegroundPreparation runs behind the foreground and visible-home barriers. ApplicationActionAssembly resolves named ModelKit handles from the confirmed selections and forwards real preparation activity to the home projection and Agents. See [Lifecycle](../Lifecycle/README.md) and [overall flows](../../README.md).

## Native State capability binding

ServiceFactories injects the complete ApplicationStateInspection.snapshot read into AgentContainer. Native facts retain PlatformContainer ownership; Assistant projects their complete Business dictionaries. This binding adds no App sampler, JSON schema conversion or extra lifecycle node. Platform startup owns passive native observation; Agents selects per-request reads, and roots retain their existing reverse cleanup order. Neither Actions nor Gateway is an intermediary for native State reads.

## Observation and query composition

App binds complete inspection.snapshot(path:) reads and reports scene/model preparation to Agents. Skill owns exact-path selection; Assistant projects Business; App does not convert or filter domain schemas. Navigation State includes UI-owned page and album context. Specific business query Actions retain their owning services; App binds no generic environment/last-result callback from Agents into Actions.

## Internal state inspection

`ApplicationStateInspection` registers seven scoped module catalog factories, each returning exact paths and read-only reader capabilities for existing owners. Factories contain no state copies, filtering policy or service creation. Module-local data is structurally encoded/decoded only in this adapter; independent foundations do not import a shared State module.

`snapshot(path:)` resolves and reads exactly one node, without reading ancestors or siblings. `describe(path:)` derives that node's descriptor; callers with a snapshot use its stateDescriptor directly. Local snapshots contain child Reference indices only. Registration/lookup bounds catalogs to 256 nodes and encoded samples to 256 KiB. Category overlap, invalid child indices/metadata/enums, malformed paths and cancellation propagate. Owner read/encoding failure is readFailure with unknown health; a rejected configuration fences reads. The registry and State contain no global atomicity claim.

`inspectTree(path:depth:)` is explicit internal caller orchestration: read a node, follow its indices within depth 16 / 256 nodes / 256 KiB, and materialize a separate Tree. Trees preserve each owner’s health without ranking or aggregating it. Tree traversal is not an Assistant source or model tool.

App binds only exact snapshot(path:) into Agents. Assistant projects complete Business for Skill-declared paths through a unified resolver. No alias or system.health/system.diagnostics scan can reveal an undeclared descendant. The weak Agent catalog binding avoids retaining the Agent root through its injected read callback. Lifetime, execution, UI and device behavior remain owned by their existing modules.

AgentContainer prepares the role requirements. Actions builds the business services, and the Agent preparation validates Skill coverage. ModuleRegistration then configures the Actions execution engine, opens the Gateway configuration ports and supplies both to AgentContainer. Agents installs endpoint bindings during startup. The executionBindings lifecycle node owns rollback of a partially configured scope.

ModuleRegistration configures GatewayContainer for transport and injects its ports and the Actions host into AgentContainer. Agents binds the execution service and installs the result handlers on each issuing role endpoint. The Actions host owns request interpretation and execution. The Agents adapter owns interpretation and local role delivery of terminal results and execution events. AppComposition forwards home visibility to ActionsContainer separately from scene lifecycle. Actions combines visibility with scene admission. Agents stops its own roles/perception, Gateway drains transport, and Actions joins execution and native cleanup.

ServiceFactories supplies ActionsDependencies through the App callback bridge, asks ActionsContainer.makeBusiness for the root and host capabilities, and registers that same root in ApplicationContainer. AppCameraAccess/AppDeviceAccess adapt Actions-owned public protocols to Agent-owned protocols; they never retain the private assembly or concrete execution workflows. Runtime configuration calls ActionsContainer.configureBusiness(request:) after foundations start.

ApplicationPresentation requires bootstrap and delegates complete session availability to SpeechPerception.presentation. The Actions Shell owns runInCurrentContext, coordinated acquire and isSettled; the resource adapter contains only forwarding and boundary error conversion. Foreground model requirements come from Agents and preparation steps come from ModelKit. ServiceFactories maps those generic steps into the App-owned lifecycle coordinator without inspecting ModelState or selecting model providers.

ApplicationContainer caches the root window capability; AgentContainer and ApplicationPresentation receive that same WindowState. The root attaches WindowHost above persistent navigation. Navigation visibility gates home model preparation. Actions handles camera scene and window lifecycle.

ApplicationActionAssembly forwards the scoped presentation image reader from Actions to Agents as part of AgentBusinessBindings. The reader retains the capture ID and encoded bytes from the UI interaction result.

ApplicationPresentation.cameraPreview builds the photo renderer with showsPose=false. The root retains the separate Face background visual renderer, shares the same native camera injection, and uses actual native image aspect to update the camera window sizing policy. Composition creates no second capture session.

AgentContainer and ApplicationPresentation share UIContainer.island. The App mounts IslandHost and passes presentation ports into Actions.

IslandState owns both local rendering and the ActivityKit summary. A system tap activates the scene with its existing navigation. The delegate forwards termination cleanup to UI.

ApplicationContainer injects IslandDeviceStatusReading into UI construction. Its closure structurally maps PlatformContainer.systemStatus() typed power/network fields into UI-owned values. It owns no polling, native sampler or presentation rule; the visible Island component controls cached-read lifetime and layout.

Web presentation is injected directly from UIContainer into ApplicationPresentation/ApplicationRootProviding. ApplicationContainer configures the separate WebWorkspaces filesystem location. ActionsBusinessAssembly owns browser, deterministic artifact storage/presentation and screenshot services; Writer owns model editing; App adds no editing logic or worker.

ApplicationPresentation injects WriterRecordsControlling from Writer and WriterArtifactsControlling from Actions. Writer supplies task, message and image reads. Actions owns file preview and export.

Settings uses independent assistantHistory/writerHistory routes to injected My Assistant/My Writer record destinations. Writer request summaries are projected by WriterContainer; App does not parse SQL, model calls or progress policy.

Scene changes update Writer preview visibility. On return, Actions restores eligible snapshots. Explicit root suspension, replacement and shutdown use the full cleanup graph.

AppComposition injects a WriterContinuedProcessing adapter. System callbacks carry the execution segment ID. Replacement joins the old Writer before binding a new root.

ActionsDependencies receives a lazy WorkspaceRepository getter from the existing Storage database, alongside media/device getters. It is resolved after foundation readiness and creates no parallel database or JSON catalog.

ApplicationActionAssembly connects playback registration and change callbacks between AgentVoiceHost and ActionsVoiceHost. Assistant receives actual playback facts. The spectrum travels through a dedicated UI port.

Composition passes the root Storage cache to Actions and adapts scoped previewSnapshot/resetPreviewSelection through neutral host ports. It does not prepare images or own selections. Agents registers actions.camera.preview against the same Camera owner used by UI capture.

Assistant history details use the History read interface and recorded business snapshots.

Actions supplies the saved Decision configuration. ApplicationActionAssembly passes configuration, classification status and queue projections to their consumers. Agents interprets the input and ModelKit runs inference.

Assistant publishes Decision feedback with its role's UI.Island grant.

ApplicationActionAssembly connects the Actions screenshot readers to Agents. Runtime state resolves scoped images from their respective owners.

ApplicationActionAssembly receives the existing selected-language reader from ServiceFactories and passes its current value into ActionActivityItem projection for each execution snapshot. The language preference remains App-owned; projection does not rewrite canonical identities, business return values or producer diagnostic evidence.

ApplicationActionAssembly forwards the Actions-owned speech-detection preference reader to AgentBusinessBindings unchanged. Agents snapshots the returned window count and probability when creating its VAD session; App neither stores nor interprets those settings.

ApplicationActionAssembly collects configured Assistant, Writer, Decision, speech and enabled vision resources, then deduplicates by resolved ID. Zipformer, Smart Turn and DeepFilterNet3 use this preparation path when selected. A cloud handle prepares the client configuration. ForegroundPreparation reports the actual local resource name when loading starts. ServiceFactories forwards the name to ApplicationControl for the expanded Island and keeps the independent home loading expression. Checking and all terminal states clear the loading fact.

Settings owners report affected roles and incoming model IDs before persisting. App closes home preparation, cancels dependent work through AgentContainer, and unloads affected resources through ModelKit. The home worker reads the committed settings before preparing a new generation. Active role admissions reopen after readiness. Effective locale changes enter the same barrier, coalesce to the newest locale, and cover recognition, synthesis and language-sensitive agent prompts. See [model lifecycle](../../ModelKit/README.md#managed-model-resources).

The voice host registers each playback execution with its session, input and optional cache ID. Audible lifecycle feedback uses the execution ID. Actions owns native playback controls and confirmation.

ModelContainer constructs its artifact storage and download services. Its lifecycle depends on diagnostics. Download preferences are read through the settings store.

ServiceFactories.make accepts a storage root and defaults to Application Support. AppComposition reuses the factory and language preferences across replacement. Stop joins an active replacement before closing the current root.

Composition injects module-owned external listener ports without introducing a shared foundation dependency: PlatformKit supplies media/native state, UI supplies requests/presentation facts, and ModelKit supplies artifact revisions. The responsible role or execution service owns the consumer task and cancellation/join. Gateway is the internal Request/Reply and event transport root. Endpoint owners supply handler catalogs and own execution.

ModelKit separately warms an installed Zipformer. The capture owner reads the saved interruption preference when a capture starts.

Speech settings supply model IDs per capability and an optional synthesis voice. Composition fences changes through the speech maintenance port. Recognition, synthesis, VAD, enhancement and keyword models expose their own preparation operations.
